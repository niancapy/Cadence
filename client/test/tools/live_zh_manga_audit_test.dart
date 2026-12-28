import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_html.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../core/plugin/test_runtime.dart';

void main() {
  final env = Platform.environment;
  if (env['CADENCE_LIVE_ZH_AUDIT'] != '1') {
    test('live Chinese manga audit is opt-in', () {
      expect(env['CADENCE_LIVE_ZH_AUDIT'], isNot('1'));
    });
    return;
  }
  setUpAll(() => buildQuickJs(directory: 'live_zh_audit'));
  test('decode the first image through the plugin host', () async {
    final root = env['CADENCE_ZH_BUNDLE']!;
    final index = jsonDecode(File('$root/index.v2.json').readAsStringSync())
        as Map<String, dynamic>;
    final results = <Map<String, dynamic>>[];
    for (final entry
        in (index['plugins'] as List).cast<Map<String, dynamic>>()) {
      if (entry['mediaType'] == 'comic') results.add(await audit(root, entry));
    }
    File('$root/verification-report.json')
        .writeAsStringSync(jsonEncode(results));
  }, timeout: const Timeout(Duration(hours: 8)));
}

String failure(Object error) => switch (error) {
      PluginCallError e => e.failure.name,
      PluginImageFailure e => e.failure.name,
      _ => error.runtimeType.toString(),
    };

Future<Map<String, dynamic>> audit(
    String root, Map<String, dynamic> entry) async {
  final result = <String, dynamic>{'id': entry['id']};
  final client = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15)));
  final runtime = JsPluginRuntime(dio: client, storage: MemoryStorage());
  var step = 'load';
  try {
    final path = entry['scriptUrl'] as String;
    final script = File('$root/$path').readAsStringSync();
    final caps = (entry['capabilities'] as List).cast<String>();
    final registration = PluginManifest.fromJson({
      ...entry,
      'capabilities': caps.where((c) => c != 'lazyPages').toList(),
    },
        repoUrl:
            'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json');
    await runtime.loadPluginScript(
        caps.contains('lazyPages') ? '$script\n$_firstPageBridge' : script,
        registration: registration);
    step = 'css';
    final html = PluginHtml();
    final doc = html.parse({'html': '<main></main>'});
    final selectors = RegExp(
        r'^\s*"(?:items|link|next|listTitle|listCover|title|cover|author|desc|chapters|chapterLink|chapterName|chapterNext|partSelector|totalSelector|pages|pageNext|pageNumbers|dateSelector|locked|(?:popular|latest|search)(?:Selector|Title|Next|Link))":\s*("(?:\\.|[^"\\])*")',
        multiLine: true);
    for (final match in selectors.allMatches(script)) {
      final css = jsonDecode(match[1]!) as String;
      if (css.isNotEmpty) html.query({'doc': doc, 'css': css});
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
    if (book == null) return result;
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
      page = (await runtime.getChapterPages(book.mediaId, chapter)).first;
    }
    step = 'image';
    final bytes = await pluginImageBytes(page.url, page.headers,
        requestMethod: page.requestMethod, requestBody: page.requestBody);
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
    runtime.dispose();
    client.close(force: true);
    resetPluginImageClient();
  }
  return result;
}

// The Wave 1 host exposes only getChapterPages. Keep both calls in the same QuickJS context.
const _firstPageBridge = r'''
;(() => {
  const manifest = globalThis.manifest;
  manifest.capabilities = manifest.capabilities.filter(c => c !== 'lazyPages');
  const list = globalThis.getChapterPages;
  let token;
  globalThis.getChapterPages = async (comic, chapter) => {
    if (token === undefined) {
      const result = await list(comic, chapter);
      token = result.pages[0].pageToken;
      return result;
    }
    const page = await globalThis.resolvePageUrl(comic, chapter, token);
    return {pages: [{...page, index: 0}]};
  };
})();
''';
