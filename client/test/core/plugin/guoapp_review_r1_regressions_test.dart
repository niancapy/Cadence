import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/guoapp_host_bridge.dart';
import 'package:cadence_client/core/plugin/guoapp_isolate_engine.dart';
import 'package:cadence_client/core/plugin/guoapp_models.dart';
import 'package:cadence_client/core/plugin/guoapp_zip_reader.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart'
    show PluginCallError;
import 'package:cadence_client/core/plugin/plugin_http.dart' show PluginFailure;
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/widgets/extension_repos_sheet.dart';
import 'package:cadence_client/features/plugins/widgets/guoapp_import_sheet.dart';
import 'package:cadence_client/main.dart' show createPluginHub;
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/guoapp_test_fixtures.dart';
import 'test_runtime.dart';

class _RacingStorageHooks {
  void Function(String key, String value)? onBeforeSetString;
  Future<void> Function(String key, String value)? onAfterSetString;
  Future<void> Function(String key)? onBeforeGetString;
}

class _RacingStorage extends MemoryStorage {
  final _RacingStorageHooks hooks = _RacingStorageHooks();

  @override
  Future<void> setString(String key, String value) async {
    hooks.onBeforeSetString?.call(key, value);
    await super.setString(key, value);
    if (hooks.onAfterSetString != null) {
      await hooks.onAfterSetString!(key, value);
    }
  }

  @override
  Future<String?> getString(String key) async {
    if (hooks.onBeforeGetString != null) {
      await hooks.onBeforeGetString!(key);
    }
    return super.getString(key);
  }
}

class _StaticMapAdapter implements HttpClientAdapter {
  final Map<String, Uint8List> routes = <String, Uint8List>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = routes[options.uri.toString()];
    if (body == null) return ResponseBody.fromString('Not Found', 404);
    return ResponseBody.fromBytes(body, 200, headers: {
      Headers.contentTypeHeader: ['application/octet-stream'],
      Headers.contentLengthHeader: ['${body.length}'],
    });
  }

  @override
  void close({bool force = false}) {}
}

int _crc32(Uint8List bytes) {
  var crc = 0xffffffff;
  for (final b in bytes) {
    crc ^= b;
    for (var k = 0; k < 8; k++) {
      crc = (crc & 1) != 0 ? (0xedb88320 ^ (crc >>> 1)) : (crc >>> 1);
    }
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

class _RawZipSpec {
  final String name;
  final Uint8List content;
  final int lfhFlags;
  final int cdFlags;
  final int? lfhCrcOverride;
  final int? lfhCompOverride;
  final int? lfhUncompOverride;
  final bool writeDataDescriptor;
  final bool ddWithSignature;
  final int? ddCrcOverride;

  const _RawZipSpec({
    required this.name,
    required this.content,
    this.lfhFlags = 0,
    this.cdFlags = 0,
    this.lfhCrcOverride,
    this.lfhCompOverride,
    this.lfhUncompOverride,
    this.writeDataDescriptor = false,
    this.ddWithSignature = true,
    this.ddCrcOverride,
  });
}

Uint8List _buildCustomZip(List<_RawZipSpec> specs) {
  final localParts = BytesBuilder(copy: false);
  final centralParts = BytesBuilder(copy: false);

  for (final s in specs) {
    final nameBytes = Uint8List.fromList(utf8.encode(s.name));
    final raw = s.content;
    final crc = _crc32(raw);
    final comp = Uint8List.fromList(ZLibEncoder(raw: true).convert(raw));
    final localOffset = localParts.length;

    final lfh = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, s.lfhFlags, Endian.little)
      ..setUint16(8, 8, Endian.little)
      ..setUint16(10, 0, Endian.little)
      ..setUint16(12, 0, Endian.little)
      ..setUint32(14, s.lfhCrcOverride ?? crc, Endian.little)
      ..setUint32(18, s.lfhCompOverride ?? comp.length, Endian.little)
      ..setUint32(22, s.lfhUncompOverride ?? raw.length, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    localParts.add(lfh.buffer.asUint8List());
    localParts.add(nameBytes);
    localParts.add(comp);

    if (s.writeDataDescriptor) {
      if (s.ddWithSignature) {
        final dd = ByteData(16)
          ..setUint32(0, 0x08074b50, Endian.little)
          ..setUint32(4, s.ddCrcOverride ?? crc, Endian.little)
          ..setUint32(8, comp.length, Endian.little)
          ..setUint32(12, raw.length, Endian.little);
        localParts.add(dd.buffer.asUint8List());
      } else {
        final dd = ByteData(12)
          ..setUint32(0, s.ddCrcOverride ?? crc, Endian.little)
          ..setUint32(4, comp.length, Endian.little)
          ..setUint32(8, raw.length, Endian.little);
        localParts.add(dd.buffer.asUint8List());
      }
    }

    final cd = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, s.cdFlags, Endian.little)
      ..setUint16(10, 8, Endian.little)
      ..setUint16(12, 0, Endian.little)
      ..setUint16(14, 0, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, comp.length, Endian.little)
      ..setUint32(24, raw.length, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint16(34, 0, Endian.little)
      ..setUint16(36, 0, Endian.little)
      ..setUint32(38, 0, Endian.little)
      ..setUint32(42, localOffset, Endian.little);
    centralParts.add(cd.buffer.asUint8List());
    centralParts.add(nameBytes);
  }

  final cdOffset = localParts.length;
  final cdBytes = centralParts.takeBytes();
  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(4, 0, Endian.little)
    ..setUint16(6, 0, Endian.little)
    ..setUint16(8, specs.length, Endian.little)
    ..setUint16(10, specs.length, Endian.little)
    ..setUint32(12, cdBytes.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little)
    ..setUint16(20, 0, Endian.little);

  final out = BytesBuilder(copy: false)
    ..add(localParts.takeBytes())
    ..add(cdBytes)
    ..add(eocd.buffer.asUint8List());
  return out.takeBytes();
}

GuoappModuleBundle _makeAdultBundle(String id) {
  final manifest = GuoappManifest.parse(jsonEncode({
    'id': id,
    'name': '限制级竞态测试源',
    'version': '1.0.0',
    'runtime': 'js',
    'api': 1,
    'adult': true,
    'hosts': ['api.video-cdn.org'],
    'capabilities': ['search'],
  }));
  const code = '''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() { return { items: [], hasMore: false }; }
function search() { return { items: [], hasMore: false }; }
function detail(id) { return { drama: { sourceId: id, title: 'T' }, chapters: [{ id: '1', title: '1' }] }; }
function resolveMedia() { return { url: 'https://api.video-cdn.org/a.m3u8' }; }
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''';
  return GuoappModuleBundle.fromRawPair(
    manifestBytes: Uint8List.fromList(utf8.encode(jsonEncode(manifest.toJson()))),
    codeBytes: Uint8List.fromList(utf8.encode(code)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => buildQuickJs(directory: 'guoapp_review_r1_test'));

  group('P0-1: NSFW write-path TOCTOU race regressions', () {
    test(
      'closing showNsfw during _load setString(cacheKey) aborts _activate, rolls back cacheKey, and writes zero _installed record',
      () async {
        const repoUrl = 'https://repo.video-cdn.org/r1/index.json';
        final bundle = _makeAdultBundle('race_write_adult');
        final adapter = _StaticMapAdapter();
        final entry = GuoappIndexEntry(
          id: bundle.manifest.id,
          name: bundle.manifest.name,
          version: bundle.manifest.version,
          api: 1,
          adult: true,
          repo: 'demo/race',
          tag: 'v1.0.0',
          manifestSha256: bundle.manifestSha256,
          mainJsSha256: bundle.mainJsSha256,
        );
        adapter.routes[repoUrl] = Uint8List.fromList(utf8.encode(jsonEncode({
          'format': 1,
          'modules': [
            {
              'id': entry.id,
              'name': entry.name,
              'version': entry.version,
              'api': 1,
              'adult': true,
              'repo': entry.repo,
              'tag': entry.tag,
              'sha256': {
                'manifest.json': entry.manifestSha256,
                'main.js': entry.mainJsSha256,
              },
            },
          ],
        })));
        final indexUri = Uri.parse(repoUrl);
        adapter.routes[entry.resolveFileUri(indexUri, 'manifest.json').toString()] =
            Uint8List.fromList(utf8.encode(jsonEncode(bundle.manifest.toJson())));
        adapter.routes[entry.resolveFileUri(indexUri, 'main.js').toString()] =
            Uint8List.fromList(utf8.encode(bundle.code));

        final storage = _RacingStorage();
        final dio = Dio()..httpClientAdapter = adapter;
        final service = PluginRepositoryService(
          dio: dio,
          storage: storage,
          guoappHostLookup: GuoappTestFixtures.fakePublicDns,
        );
        addTearDown(() {
          service.dispose();
          dio.close(force: true);
        });

        await service.subscribe(repoUrl);
        service.showNsfw = true;

        String? writtenCacheKey;
        storage.hooks.onAfterSetString = (key, value) async {
          if (key.startsWith('plugin.script:')) {
            writtenCacheKey = key;
            // Flip showNsfw off right after cacheKey finishes writing, before _activate writes indexKey!
            service.showNsfw = false;
          }
        };

        await expectLater(
          service.installPlugin(repoUrl: repoUrl, pluginId: 'race_write_adult'),
          throwsA(isA<PluginDisabledError>()),
        );
        expect(
          await service.isPluginInstalled(repoUrl, 'race_write_adult'),
          isFalse,
        );
        expect(writtenCacheKey, isNotNull);
        final remainingCache = await storage.getString(writtenCacheKey!);
        expect(remainingCache == null || remainingCache.isEmpty, isTrue);
      },
    );

    test(
      'closing showNsfw during importLocalGuoappModule _storage.getString blocks local write',
      () async {
        final bundle = _makeAdultBundle('race_local_adult');
        final storage = _RacingStorage();
        final service = PluginRepositoryService(
          storage: storage,
          guoappHostLookup: GuoappTestFixtures.fakePublicDns,
        );
        addTearDown(service.dispose);

        service.showNsfw = true;
        storage.hooks.onBeforeGetString = (key) async {
          if (key == 'plugin.local:race_local_adult') {
            service.showNsfw = false;
          }
        };

        await expectLater(
          service.importLocalGuoappModule(bundle),
          throwsA(isA<PluginDisabledError>()),
        );
        expect(
          await service.isPluginInstalled(
            PluginManifest.localRepoUrl,
            'race_local_adult',
          ),
          isFalse,
        );
      },
    );
  });

  group('P0-2: QuickJS pure-C infinite loop actually terminates worker Isolate (< 2s)',
      () {
    test(
      'while(true){} timeout fires worker Isolate.onExit within 2s and engine recovers cleanly',
      () async {
        final bundle = GuoappTestFixtures.infiniteLoopAndRecoveryModule();
        final dio = Dio();
        final storage = MemoryStorage();
        final engine = GuoappIsolateEngine(
          dio: dio,
          storage: storage,
          registration: bundle.manifest.toPluginManifest(
            repoUrl: PluginManifest.localRepoUrl,
            mainJsSha256: bundle.mainJsSha256,
          ),
          bundle: bundle,
          hostLookup: GuoappTestFixtures.fakePublicDns,
          callTimeout: const Duration(milliseconds: 300),
        );
        addTearDown(() {
          engine.dispose();
          dio.close(force: true);
        });

        await engine.verifyExports();
        final sw = Stopwatch()..start();
        await expectLater(
          engine.searchPage('hang'),
          throwsA(
            isA<PluginCallError>()
                .having((e) => e.failure, 'failure', PluginFailure.timeout),
          ),
        );

        final exitedFuture = engine.debugLastWorkerExited;
        expect(exitedFuture, isNotNull);
        await exitedFuture!.timeout(
          const Duration(seconds: 2),
          onTimeout: () => fail(
            'Worker Isolate running while(true){} did not exit within 2s!',
          ),
        );
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(2000));
        // Verify recovery on fresh worker isolate.
        final recovered = await engine.getPopular();
        expect(recovered.items, hasLength(1));
        expect(recovered.items.single.title, '恢复后正常返回');

        // Verify CancelToken also terminates a spinning while(true){} Isolate
        // well before a long timeout!
        final cancelEngine = GuoappIsolateEngine(
          dio: dio,
          storage: storage,
          registration: bundle.manifest.toPluginManifest(
            repoUrl: PluginManifest.localRepoUrl,
            mainJsSha256: bundle.mainJsSha256,
          ),
          bundle: bundle,
          hostLookup: GuoappTestFixtures.fakePublicDns,
          callTimeout: const Duration(seconds: 30),
        );
        addTearDown(cancelEngine.dispose);
        await cancelEngine.verifyExports();
        final cancelToken = CancelToken();
        final cancelSw = Stopwatch()..start();
        final callFuture = cancelEngine.searchPage('hang', cancelToken: cancelToken);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        cancelToken.cancel('user_cancelled');
        await expectLater(callFuture, throwsA(isA<StateError>()));
        await cancelEngine.debugLastWorkerExited!.timeout(
          const Duration(seconds: 2),
          onTimeout: () => fail(
            'Worker Isolate running while(true){} did not exit on CancelToken within 2s!',
          ),
        );
        cancelSw.stop();
        expect(cancelSw.elapsedMilliseconds, lessThan(2000));
      },
    );

    test(
      'try{while(true){}}catch(e){}, for(;;), do{}while(true), recursive try/catch, and eval/Function escape cannot hang Isolate',
      () async {
        final evilBundle = GuoappTestFixtures.buildBundle(
          manifestJson: {
            'id': 'evil_loops',
            'name': '恶意死循环测试源',
            'version': '1.0.0',
            'runtime': 'js',
            'api': 1,
            'adult': false,
            'hosts': ['api.video-cdn.org'],
            'capabilities': ['search'],
          },
          code: r'''
function categories() { return [{ id: 'all', name: '全部' }]; }
function catalogPage() { return { items: [{ sourceId: 'ok', title: 'OK' }], hasMore: false }; }
function search(page, q) {
  if (q === 'try_while') {
    while (true) {
      try {
        while (true) {}
      } catch (e) {}
    }
  }
  if (q === 'for_empty') {
    for (;;);
  }
  if (q === 'do_while') {
    do {} while (true);
  }
  if (q === 'recursion') {
    function spin() {
      try { spin(); } catch (e) { spin(); }
    }
    spin();
  }
  if (q === 'eval_escape') {
    const e = (0, eval);
    e('while (true) {}');
  }
  if (q === 'func_escape') {
    const F = (function(){}).constructor;
    F('while (true) {}')();
  }
  return { items: [{ sourceId: 'ok', title: 'safe:' + q }], hasMore: false };
}
function detail(id) { return { drama: { sourceId: id, title: 'T' }, chapters: [{ id: '1', title: '1' }] }; }
function resolveMedia() { return { url: 'https://api.video-cdn.org/a.m3u8' }; }
module.exports = { categories, catalogPage, search, detail, resolveMedia };
''',
        );

        final dio = Dio();
        final storage = MemoryStorage();
        final engine = GuoappIsolateEngine(
          dio: dio,
          storage: storage,
          registration: evilBundle.manifest.toPluginManifest(
            repoUrl: PluginManifest.localRepoUrl,
            mainJsSha256: evilBundle.mainJsSha256,
          ),
          bundle: evilBundle,
          hostLookup: GuoappTestFixtures.fakePublicDns,
          callTimeout: const Duration(milliseconds: 250),
        );
        addTearDown(() {
          engine.dispose();
          dio.close(force: true);
        });

        await engine.verifyExports();

        for (final vector in ['try_while', 'for_empty', 'do_while', 'recursion']) {
          await expectLater(
            engine.searchPage(vector),
            throwsA(isA<PluginCallError>()),
            reason: 'Vector $vector must abort cleanly',
          );
          final exited = engine.debugLastWorkerExited;
          expect(exited, isNotNull);
          await exited!.timeout(
            const Duration(seconds: 2),
            onTimeout: () => fail('Vector $vector leaked worker Isolate!'),
          );
        }

        // eval & Function constructor must throw immediately without spinning!
        for (final escape in ['eval_escape', 'func_escape']) {
          await expectLater(
            engine.searchPage(escape),
            throwsA(isA<PluginCallError>()),
            reason: 'Escape $escape must be blocked',
          );
        }

        // Engine remains healthy afterwards.
        final ok = await engine.searchPage('normal');
        expect(ok.items.single.title, 'safe:normal');
      },
    );
  });

  group('P0-3 & P1-2: GuoappZipReader LFH bit-3 spoofing and non-core duplicate entries',
      () {
    final validManifest = Uint8List.fromList(utf8.encode(jsonEncode({
      'id': 'zip_sec',
      'name': 'ZIP安全测试',
      'version': '1.0.0',
      'runtime': 'js',
      'api': 1,
      'adult': false,
      'hosts': ['api.video-cdn.org'],
    })));
    final validMainJs =
        Uint8List.fromList(utf8.encode('module.exports = {};'));

    test('rejects single-sided LFH bit 3 with spoofed non-zero LFH sizes/CRC',
        () {
      final spoofed = _buildCustomZip([
        _RawZipSpec(
          name: 'manifest.json',
          content: validManifest,
          lfhFlags: 0x0008,
          cdFlags: 0x0000,
          lfhCrcOverride: 0xdeadbeef,
          lfhCompOverride: 99999,
          lfhUncompOverride: 88888,
        ),
        _RawZipSpec(name: 'main.js', content: validMainJs),
      ]);
      expect(
        () => GuoappZipReader.extractModule(spoofed),
        throwsA(isA<FormatException>()),
      );
    });

    test(
        'rejects both-sided bit 3 with non-zero LFH fields or mismatched Data Descriptor, accepts valid bit 3 ZIP',
        () {
      // Non-zero LFH fields with both-sided bit 3 -> reject.
      final nonZeroLfh = _buildCustomZip([
        _RawZipSpec(
          name: 'manifest.json',
          content: validManifest,
          lfhFlags: 0x0008,
          cdFlags: 0x0008,
          lfhCrcOverride: 0x12345678,
          lfhCompOverride: 0,
          lfhUncompOverride: 0,
          writeDataDescriptor: true,
        ),
        _RawZipSpec(name: 'main.js', content: validMainJs),
      ]);
      expect(
        () => GuoappZipReader.extractModule(nonZeroLfh),
        throwsA(isA<FormatException>()),
      );

      // Mismatched Data Descriptor -> reject.
      final badDd = _buildCustomZip([
        _RawZipSpec(
          name: 'manifest.json',
          content: validManifest,
          lfhFlags: 0x0008,
          cdFlags: 0x0008,
          lfhCrcOverride: 0,
          lfhCompOverride: 0,
          lfhUncompOverride: 0,
          writeDataDescriptor: true,
          ddCrcOverride: 0xbadc0ffe,
        ),
        _RawZipSpec(name: 'main.js', content: validMainJs),
      ]);
      expect(
        () => GuoappZipReader.extractModule(badDd),
        throwsA(isA<FormatException>()),
      );

      // Valid APPNOTE bit 3 Data Descriptor (with and without 0x08074b50 sig) -> accept!
      for (final withSig in [true, false]) {
        final validDd = _buildCustomZip([
          _RawZipSpec(
            name: 'manifest.json',
            content: validManifest,
            lfhFlags: 0x0008,
            cdFlags: 0x0008,
            lfhCrcOverride: 0,
            lfhCompOverride: 0,
            lfhUncompOverride: 0,
            writeDataDescriptor: true,
            ddWithSignature: withSig,
          ),
          _RawZipSpec(name: 'main.js', content: validMainJs),
        ]);
        final extracted = GuoappZipReader.extractModule(validDd);
        expect(extracted.manifestBytes, validManifest);
        expect(extracted.mainJsBytes, validMainJs);
      }
    });

    test('P1-2: rejects duplicate non-core entries with identical path', () {
      final dupNonCore = _buildCustomZip([
        _RawZipSpec(name: 'manifest.json', content: validManifest),
        _RawZipSpec(name: 'main.js', content: validMainJs),
        _RawZipSpec(
          name: 'README.txt',
          content: Uint8List.fromList(utf8.encode('first')),
        ),
        _RawZipSpec(
          name: 'README.txt',
          content: Uint8List.fromList(utf8.encode('second')),
        ),
      ]);
      expect(
        () => GuoappZipReader.extractModule(dupNonCore),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('P1-1: ExtensionReposPanel removes local import & showGuoappImportSheet dynamically tracks showNsfw',
      () {
    testWidgets(
      'ExtensionReposPanel never exposes local guoapp import button, and flipping showNsfw false while adult preview is open in showGuoappImportSheet immediately shows blocked banner and disables confirm',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = PluginRepositoryService(
          storage: MemoryStorage(),
          guoappHostLookup: GuoappTestFixtures.fakePublicDns,
        );
        final hub = createPluginHub(service);
        addTearDown(() {
          hub.dispose();
          service.dispose();
        });
        await hub.loadSavedRepositories();
        hub.showNsfw = true;

        final adultBundle = _makeAdultBundle('ui_live_nsfw');

        // 1. ExtensionReposPanel must NOT expose any local import UI entry.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionReposPanel(pluginHub: hub),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('extension_repos_import_guoapp_btn')),
          findsNothing,
        );
        expect(find.textContaining('导入小果'), findsNothing);
        expect(find.textContaining('导入本地'), findsNothing);

        // 2. Mount showGuoappImportSheet directly to keep verifying live showNsfw convergence.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const ValueKey('test_open_guoapp_sheet_btn'),
                    onPressed: () => showGuoappImportSheet(
                      ctx,
                      showNsfw: hub.showNsfw,
                      showNsfwListenable: hub,
                      showNsfwGetter: () => hub.showNsfw,
                      onPrepareZipUrl: hub.prepareGuoappZipFromUrl,
                      onPreparePaste: hub.prepareGuoappFromText,
                      onCommitImport: hub.importLocalGuoappModule,
                    ),
                    child: const Text('打开预览'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('test_open_guoapp_sheet_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('guoapp_mode_paste')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_manifest_input')),
          jsonEncode(adultBundle.manifest.toJson()),
        );
        await tester.enterText(
          find.byKey(const ValueKey('guoapp_main_js_input')),
          adultBundle.code,
        );
        await tester.tap(find.byKey(const ValueKey('guoapp_parse_preview_btn')));
        await tester.pumpAndSettle();

        // While showNsfw == true: confirm button is enabled and blocked banner is absent.
        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_blocked_banner')),
          findsNothing,
        );
        final beforeBtn = tester.widget<FilledButton>(
          find.byKey(const ValueKey('guoapp_import_confirm_btn')),
        );
        expect(beforeBtn.onPressed, isNotNull);

        // Flip showNsfw = false while sheet stays open -> UI must converge immediately!
        hub.showNsfw = false;
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('guoapp_preview_nsfw_blocked_banner')),
          findsOneWidget,
        );
        final afterBtn = tester.widget<FilledButton>(
          find.byKey(const ValueKey('guoapp_import_confirm_btn')),
        );
        expect(afterBtn.onPressed, isNull);
      },
    );
  });

  group('P1-3: GuoappHostBridge.validateStreamUrl rejects percent-encoded authority',
      () {
    test('rejects percent-encoded public hostname and malformed authorities',
        () async {
      final manifest = GuoappManifest.parse(jsonEncode({
        'id': 'stream_guard',
        'name': '流地址守卫',
        'version': '1.0.0',
        'runtime': 'js',
        'api': 1,
        'adult': false,
        'hosts': ['api.video-cdn.org'],
      }));
      final dio = Dio();
      final bridge = GuoappHostBridge(
        dio: dio,
        storage: MemoryStorage(),
        manifest: manifest,
        storageScope: const ['local://custom', 'stream_guard'],
        hostLookup: GuoappTestFixtures.fakePublicDns,
      );
      addTearDown(() {
        bridge.dispose();
        dio.close(force: true);
      });

      await expectLater(
        bridge.validateStreamUrl('https://%61%70%69.video-cdn.org/live.m3u8'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        bridge.validateStreamUrl('https://api.video-cdn.org%20/live.m3u8'),
        throwsA(isA<FormatException>()),
      );
      // Clean public HTTPS stream still passes.
      final ok = await bridge
          .validateStreamUrl('https://api.video-cdn.org/live.m3u8');
      expect(ok, 'https://api.video-cdn.org/live.m3u8');
    });
  });
}
