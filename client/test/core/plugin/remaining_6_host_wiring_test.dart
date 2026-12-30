import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/comic/comic_disk_image_cache.dart';
import 'package:cadence_client/core/comic/comic_image_preloader.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_archive_service.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'extension_spec_v2_runtime_test.dart' show manifest, source;
import 'test_runtime.dart';

final zip = base64Decode(
    'UEsDBBQAAAAAAJBMnl1nuo7rAwAAAAMAAAAFAAAAei5wbmd4eXpQSwMEFAAAAAAAkEyeXcJBJDUDAAAAAwAAAAUAAABBLnBuZ2FiY1BLAQIUABQAAAAAAJBMnl1nuo7rAwAAAAMAAAAFAAAAAAAAAAAAAACAAQAAAAB6LnBuZ1BLAQIUABQAAAAAAJBMnl3CQSQ1AwAAAAMAAAAFAAAAAAAAAAAAAACAASYAAABBLnBuZ1BLBQYAAAAAAgACAGYAAABMAAAAAAA=');
const repo = 'https://demo.test/index.json';

class _Repository extends PluginRepositoryService {
  _Repository(this.adult,
      {required super.storage, required super.archiveService});
  final PluginManifest adult;
  @override
  Future<List<PluginManifest>> listCatalogPlugins() async => [adult];
  @override
  Future<List<PluginManifest>> listInstalledPlugins() async => [adult];
}

class _Storage extends MemoryStorage {
  final removed = <String>[];
  final failRemoval = <String>{};
  @override
  Future<void> remove(String key) {
    removed.add(key);
    if (failRemoval.contains(key)) return Future.error(StateError('remove failed'));
    return super.remove(key);
  }
}

void main() {
  setUpAll(() => buildQuickJs(directory: 'remaining_host'));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('QuickJS binary protobuf and Range ZIP listing round trip', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}';
    final payload = [10, 3, 255, 128, 0];
    final methods = <String>[];
    server.listen((request) async {
      methods.add(request.method);
      if (request.uri.path == '/zip') {
        expect(request.headers.value('x-test'), 'yes');
        final range = request.headers.value('range')!;
        final parts = range.substring(6).split('-');
        final start = parts.first.isEmpty ? 0 : int.parse(parts.first);
        final end = parts.first.isEmpty
            ? zip.length - 1
            : int.parse(parts.last).clamp(start, zip.length - 1);
        if (methods.length == 3) expect(range, 'bytes=-65558');
        request.response
          ..statusCode = 206
          ..headers.set('content-range', 'bytes $start-$end/${zip.length}')
          ..add(zip.sublist(start, end + 1));
      } else {
        if (request.method == 'POST') {
          expect(await request.expand((v) => v).toList(), payload);
        }
        request.response
          ..headers.set('x-test', 'ok')
          ..add(payload);
      }
      await request.response.close();
    });
    final runtime =
        JsPluginRuntime(storage: MemoryStorage(), allowLoopbackForTest: true);
    addTearDown(runtime.dispose);
    final plugin = await runtime.loadPluginScript("""
    globalThis.manifest=${jsonEncode(manifest)};
    $source
    globalThis.getChapterPages=async()=>{
      const first=await cadence.http.getBytes('$url/bin',{method:'POST',responseType:'text'});
      const second=await cadence.http.postBytes('$url/bin',first.body,{method:'GET',bodyEncoding:'base64'});
      for(const r of [first,second]) if(r.body!='${base64Encode(payload)}'||r.bodyEncoding!='base64'||r.byteLength!=5||r.status!=200||r.headers['x-test']!='ok'||!r.url) throw Error('binary');
      const url='$url/zip';
      const entries=await cadence.archive.listZipEntries({url,headers:{'X-Test':'yes'}});
      return {pages:entries.map((archiveEntry,index)=>({url,index,archiveEntry}))};
    };
    """);
    final pages = await runtime.getChapterPages('book', 'chapter');
    expect(methods, ['GET', 'POST', 'GET']);
    expect(pages.map((p) => comicPageSource(p).archiveEntry!.name),
        ['A.png', 'z.png']);
    final page = pages.first;
    expect(
        await runtime.archives.extract(
            plugin, Uri.parse(page.url), page.archiveEntry!,
            headers: {'X-Test': 'yes'}),
        utf8.encode('abc'));
    expect(methods.length, 4);
  });

  test('archive timeout covers pending DNS and invalid entries fail parsing',
      () async {
    final lookup = Completer<List<InternetAddress>>();
    final runtime = JsPluginRuntime(
        storage: MemoryStorage(), hostLookup: (_) => lookup.future);
    addTearDown(() {
      lookup.complete([InternetAddress.loopbackIPv4]);
      runtime.dispose();
    });
    await runtime.loadPluginScript("""
      globalThis.manifest=${jsonEncode(manifest)};
      $source
      globalThis.getChapterPages=async(book,id)=>{
        const url='https://cdn.example.com/a.zip';
        if(id==='invalid')return {pages:[{index:0,url,archiveEntry:{name:'../a.png'}}]};
        await cadence.archive.listZipEntries({url,timeoutMs:50});
      };
    """);
    await expectLater(
        runtime
            .getChapterPages('book', 'timeout')
            .timeout(const Duration(seconds: 2)),
        throwsA(isA<PluginCallError>()
            .having((e) => e.failure.name, 'failure', 'timeout')));
    await expectLater(
        runtime.getChapterPages('book', 'invalid'), throwsFormatException);
  });

  test('100 archive pages only extract the window and cancel on exit',
      () async {
    ComicPageSource page(int n) => ComicPageSource(
        index: n,
        url: 'https://demo.test/a.zip',
        archiveEntry: PluginArchiveEntry.fromJson({
          'name': '$n.png',
          'offset': n * 40,
          'compressedSize': 3,
          'uncompressedSize': 3,
          'method': 0,
          'crc32': 0,
          'lfhAllowance': 35
        }));
    final pages = List.generate(100, page);
    expect(
        comicImageKey(null, null, pages.first),
        isNot(comicImageKey(
            null,
            null,
            ComicPageSource(
                index: 0,
                url: pages.first.url,
                archiveEntry: pages[1].archiveEntry))));
    final calls = <String, CancelToken>{};
    final pending = Completer<Uint8List>();
    final loader = ComicImagePreloader(
        repoUrl: repo,
        pluginId: 'demo',
        extractArchivePage: (repo, id, uri, entry, headers, token) async {
          calls[entry.name] = token;
          if (entry.name == '4.png' || entry.offset >= 200) {
            return pending.future;
          }
          return base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
        });
    addTearDown(() {
      loader.dispose();
      pending.complete(Uint8List(0));
    });
    final ready = Completer<void>();
    loader.addListener(() {
      if (!ready.isCompleted &&
          pages.take(4).every((p) => loader.image(p) != null)) {
        ready.complete();
      }
    });
    loader.show(pages, [0]);
    await ready.future.timeout(const Duration(seconds: 5));
    expect(calls.keys,
        unorderedEquals(['0.png', '1.png', '2.png', '3.png', '4.png']));
    loader.show(pages, [70]);
    expect(calls['4.png']!.isCancelled, isTrue);
  });

  test('default secret bridge and concurrent revocation isolate adult state',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('cadence/secret_box');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
              'seal' => 'YWJj',
              'unseal' => 'secret-value',
              _ => fail('unexpected method')
            });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final adult = PluginManifest(
        id: 'adult',
        name: 'Demo',
        type: 'comic',
        version: '1',
        repoUrl: repo,
        nsfw: true,
        preferences: [
          PluginPreferenceSpec.fromJson(
              {'key': 'token', 'type': 'secret', 'label': 'Token'})
        ]);
    final storage = _Storage();
    final probes = <String>[];
    final archive = PluginArchiveService(
        rangeFetcher: (
            {required uri,
            required rangeHeader,
            required headers,
            required maxBytes,
            required timeout}) async {
          probes.add(uri.path);
          return ArchiveRangeResult(
              statusCode: 200, bytes: zip, totalLength: zip.length);
        },
        streamFetcher: (
                {required uri,
                required headers,
                required maxBytes,
                required timeout,
                required onChunk}) =>
            throw StateError('unexpected stream'));
    final service =
        _Repository(adult, storage: storage, archiveService: archive);
    addTearDown(service.dispose);
    await service.setShowNsfw(true);
    await service.settingsStore.write(adult, 'token', 'secret-value');
    expect(storage.values.values.join(), isNot(contains('secret-value')));
    expect(await service.settingsStore.read(adult, 'token'), 'secret-value');
    final uri = Uri.parse('https://demo.test/');
    await service.cookieJar
        .saveFromResponseHeaders(repo, adult.id, uri, ['sid=1']);
    expect(await service.cookieJar.buildCookieHeader(repo, adult.id, uri),
        'sid=1');
    String key(String id) => jsonEncode([repo, id, 'token']);
    Future<void> probe(String id) async {
      await archive.listRemoteEntries(
          repoUrl: repo, pluginId: id, uri: uri.resolve(id));
    }

    for (final id in ['adult', 'adult.safe']) {
      await storage.setString(key(id), 'session');
      await probe(id);
    }
    final before = storage.values.keys.toSet()..remove(key('adult.safe'));
    await Future.wait([service.setShowNsfw(false), service.setShowNsfw(false)]);
    expect(storage.removed, unorderedEquals(before));
    expect(storage.values, {key('adult.safe'): 'session'});
    await probe('adult.safe');
    await probe('adult');
    expect(probes, ['/adult', '/adult.safe', '/adult']);
    await service.setShowNsfw(true);
    await storage.setString(key('adult'), 'session');
    storage.failRemoval.add(key('adult'));
    Future<void>? reentrant;
    service.addListener(() {
      if (!service.showNsfw) reentrant ??= service.setShowNsfw(false);
    });
    await Future.wait([
      expectLater(service.setShowNsfw(false), throwsStateError),
      expectLater(reentrant!, throwsStateError),
      expectLater(service.setShowNsfw(false), throwsStateError),
    ]);
    expect(storage.removed.where((k) => k == key('adult')), hasLength(2));
    await probe('adult');
    expect(probes, ['/adult', '/adult.safe', '/adult', '/adult']);
  });
}
