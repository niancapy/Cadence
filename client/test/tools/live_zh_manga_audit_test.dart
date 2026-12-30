import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_html.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_cookie_jar.dart';
import 'package:cadence_client/core/plugin/plugin_rate_limiter.dart';
import 'package:cadence_client/core/plugin/plugin_source_settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../core/plugin/test_runtime.dart';

void main() {
  final env = Platform.environment;
  if (env['CADENCE_LIVE_ZH_AUDIT'] != '1' &&
      env['CADENCE_ZH_OFFLINE_ONLY'] != '1') {
    test('live Chinese manga audit is opt-in', () {
      expect(env['CADENCE_LIVE_ZH_AUDIT'], isNot('1'));
    });
    return;
  }
  setUpAll(() => buildQuickJs(directory: 'live_zh_audit'));
  test('decode the first image through the plugin host', () async {
    final root = env['CADENCE_ZH_BUNDLE']!;
    final offlineOnly = env['CADENCE_ZH_OFFLINE_ONLY'] == '1';
    final liveFilterRaw = (env['CADENCE_ZH_LIVE_IDS'] ?? '').trim();
    final liveFilter = liveFilterRaw.isEmpty
        ? const <String>[]
        : liveFilterRaw
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
    final index = jsonDecode(File('$root/index.v2.json').readAsStringSync())
        as Map<String, dynamic>;
    final results = <Map<String, dynamic>>[];
    var loadFailures = 0;
    var cssFailures = 0;
    for (final entry
        in (index['plugins'] as List).cast<Map<String, dynamic>>()) {
      if (entry['mediaType'] != 'comic') continue;
      final id = entry['id'] as String;
      final runLive = !offlineOnly &&
          (liveFilter.isEmpty ||
              liveFilter.any((token) =>
                  id == token ||
                  id.endsWith('.$token') ||
                  id.contains('.$token.')));
      final row = await audit(root, entry, runLive: runLive);
      if (row['failedAt'] == 'load') loadFailures++;
      if (row['failedAt'] == 'css') cssFailures++;
      results.add(row);
    }
    File('$root/verification-report.json')
        .writeAsStringSync(jsonEncode(results));
    if (offlineOnly) {
      expect(loadFailures, 0, reason: 'Offline load failures: $loadFailures');
      expect(cssFailures, 0, reason: 'Offline CSS failures: $cssFailures');
    }
  }, timeout: const Timeout(Duration(hours: 8)));
}

String failure(Object error) => switch (error) {
      PluginCallError e => e.failure.name,
      PluginImageFailure e => e.failure.name,
      _ => error.runtimeType.toString(),
    };

Iterable<String> extractScriptSelectors(String script) sync* {
  final configSelectors = RegExp(
      r'^\s*"(?:items|link|next|listTitle|listCover|title|cover|author|desc|chapters|chapterLink|chapterName|chapterNext|partSelector|totalSelector|pages|pageNext|pageNumbers|dateSelector|locked|(?:popular|latest|search)(?:Selector|Title|Next|Link))":\s*("(?:\\.|[^"\\])*")',
      multiLine: true);
  for (final match in configSelectors.allMatches(script)) {
    final css = jsonDecode(match[1]!) as String;
    if (css.isNotEmpty) yield css;
  }
  final callSelectors = RegExp(
      r'''\.select(?:First)?\(\s*(?:"((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)')\s*\)''');
  for (final match in callSelectors.allMatches(script)) {
    final raw = match[1] ?? match[2] ?? '';
    if (raw.isNotEmpty) {
      yield raw
          .replaceAll(r'\"', '"')
          .replaceAll(r"\'", "'")
          .replaceAll(r'\\', r'\');
    }
  }
}

Future<Map<String, dynamic>> audit(
  String root,
  Map<String, dynamic> entry, {
  bool runLive = true,
}) async {
  final result = <String, dynamic>{'id': entry['id']};
  final client = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15)));
  final storage = MemoryStorage();
  final jar = PluginCookieJar(storage);
  final limiter = PluginHostRateLimiter();
  SharedPreferences.setMockInitialValues({});
  final settings = PluginSourceSettingsStore(
      await SharedPreferences.getInstance(),
      storage: storage);
  final runtime = JsPluginRuntime(
      dio: client,
      storage: storage,
      cookieJar: jar,
      rateLimiter: limiter,
      settingsStore: settings);
  var step = 'load';
    final watch = Stopwatch()..start();
    try {
      final path = entry['scriptUrl'] as String;
      final script = File('$root/$path').readAsStringSync();
      final caps = (entry['capabilities'] as List).cast<String>();
      final registration = PluginManifest.fromJson(entry,
          repoUrl:
              'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json');
      await runtime.loadPluginScript(script, registration: registration);
      step = 'css';
      final html = PluginHtml();
      final doc = html.parse({'html': '<main></main>'});
      var checkedCss = 0;
      for (final css in extractScriptSelectors(script)) {
        try {
          html.query({'doc': doc, 'css': css});
          checkedCss++;
        } catch (e) {
          result['badCss'] = css;
          rethrow;
        }
      }
      result['cssChecked'] = checkedCss;
      if (!runLive) {
        result['offline'] = 'ok';
        return result;
      }
      MediaSearchItem? book;
      for (final mode in ['popular', 'latest', 'search'].where(caps.contains)) {
        try {
          final page = await switch (mode) {
            'popular' => runtime.getPopular(),
            'latest' => runtime.getLatest(),
            _ => runtime.searchPage(book?.title ?? '海贼王'),
          };
          result[mode] = page.items.length;
          book ??= page.items.firstOrNull;
        } catch (error) {
          result[mode] = failure(error);
        }
      }
      if (book == null) {
        final summary = [
          for (final mode in ['popular', 'latest', 'search'])
            if (result.containsKey(mode)) '$mode:${result[mode]}',
        ].join(', ');
        result['failedAt'] = 'catalog';
        result['error'] = summary.isEmpty ? 'emptyCatalog' : summary;
        result['elapsedMs'] = watch.elapsedMilliseconds;
        return result;
      }
      result['stage'] = 'catalog';
      step = 'detail';
      final detail = await runtime.getComicDetail(book.mediaId);
      final chapter = detail.chapters.first.chapterId;
      result['stage'] = 'detail';
      step = 'pages';
      final pages = await runtime.getChapterPages(book.mediaId, chapter);
      var page = pages.first;
      result['stage'] = 'pages';
      if (page.isLazy) {
        step = 'resolvePageUrl';
        page = await runtime.resolvePageUrl(
            registration, book.mediaId, chapter, page.pageToken!,
            index: page.index);
      }
      step = 'image';
      final bytes = page.archiveEntry != null
          ? await runtime.archives.extract(
              registration, Uri.parse(page.url), page.archiveEntry!,
              headers: page.headers)
          : await pluginImageBytes(page.url, page.headers,
              repoUrl: registration.repoUrl,
              pluginId: registration.id,
              cookieJar: jar,
              rateLimiter: limiter,
              requestMethod: page.requestMethod,
              requestBody: page.requestBody);
      step = 'decode';
      final image = await decodeAndTransformPluginImage(bytes,
          transform: page.imageTransform);
      result['pixels'] = [image.width, image.height];
      image.dispose();
      result['stage'] = 'first_image';
    } catch (error) {
      result['failedAt'] = step;
      result['error'] = failure(error);
    } finally {
      if (runLive) result['elapsedMs'] = watch.elapsedMilliseconds;
      runtime.dispose();
      client.close(force: true);
      resetPluginImageClient();
    }
  return result;
}
