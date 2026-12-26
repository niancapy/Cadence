import 'dart:convert';

import 'package:cadence_client/core/plugin/default_extension_repos.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/extension_repos_sheet.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_runtime.dart';

const _fullUrl = DefaultExtensionRepos.fullCatalogUrl;
const _videoUrl = DefaultExtensionRepos.videoOnlyUrl;
const _sharedRepoName = 'Cadence Keiyoushi Converted Repo';

String _sha256Text(String text) => sha256.convert(utf8.encode(text)).toString();

Map<String, dynamic> _v2Entry({
  required String id,
  required String name,
  String mediaType = 'video',
  String lang = 'zh',
  bool nsfw = false,
  String version = '1.0.0',
  String? sha,
}) =>
    {
      'schemaVersion': 2,
      'id': id,
      'name': name,
      'version': version,
      'mediaType': mediaType,
      'lang': lang,
      'nsfw': nsfw,
      'capabilities': mediaType == 'comic'
          ? ['popular', 'latest', 'search', 'detail', 'pages']
          : ['popular', 'latest', 'search', 'detail', 'streams'],
      'scriptUrl': './plugins/$id.js',
      'sha256': sha ?? _sha256Text('// placeholder $id'),
    };

List<Map<String, dynamic>> _build33VideoEntries() => [
      for (var i = 0; i < 33; i++)
        _v2Entry(
          id: 'vod.src.${i.toString().padLeft(2, '0')}',
          name: '官方影视源 ${i.toString().padLeft(2, '0')}',
          mediaType: 'video',
          lang: 'zh',
        ),
    ];

Map<String, dynamic> _buildOfficialFullIndexPayload({
  String repoName = _sharedRepoName,
}) =>
    {
      'schemaVersion': 2,
      'repo': {
        'id': 'cadence-keiyoushi',
        'name': repoName,
        'shortName': 'CADENCE',
        'website': 'https://github.com/niancapy/cadence-extensions',
        'updatedAt': '2026-12-26T00:00:00Z',
      },
      'plugins': [
        _v2Entry(
          id: 'kei.zh.comic_01',
          name: '官方漫画源 01',
          mediaType: 'comic',
          lang: 'zh-Hans',
        ),
        _v2Entry(
          id: 'kei.zh.comic_02',
          name: '官方漫画源 02',
          mediaType: 'comic',
          lang: 'zh-Hant',
        ),
        _v2Entry(
          id: 'kei.nsfw.comic_secret',
          name: '官方成人隐藏漫源',
          mediaType: 'comic',
          lang: 'zh-Hans',
          nsfw: true,
        ),
        _v2Entry(
          id: 'vod.nsfw.video_secret',
          name: '官方成人隐藏影源',
          mediaType: 'video',
          lang: 'zh',
          nsfw: true,
        ),
        ..._build33VideoEntries(),
      ],
    };

Map<String, dynamic> _buildOfficialVideoIndexPayload({
  String repoName = _sharedRepoName,
}) =>
    {
      'schemaVersion': 2,
      'repo': {
        // Mirrors tools/vod-converter --merge-into which copies `repo` verbatim.
        'id': 'cadence-keiyoushi',
        'name': repoName,
        'shortName': 'CADENCE',
        'website': 'https://github.com/niancapy/cadence-extensions',
        'updatedAt': '2026-12-26T00:00:00Z',
      },
      'plugins': [
        _v2Entry(
          id: 'vod.nsfw.video_secret',
          name: '官方成人隐藏影源',
          mediaType: 'video',
          lang: 'zh',
          nsfw: true,
        ),
        ..._build33VideoEntries(),
      ],
    };

Dio _createMockOfficialDio({
  required List<String> requestedUrls,
  Set<String> failingUrls = const {},
  String fullRepoName = _sharedRepoName,
  String videoRepoName = _sharedRepoName,
}) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final url = options.uri.toString();
        requestedUrls.add(url);
        if (failingUrls.contains(url)) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
              error: 'Simulated offline failure for $url',
            ),
          );
          return;
        }
        if (url == _fullUrl) {
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode(
                _buildOfficialFullIndexPayload(repoName: fullRepoName),
              ),
            ),
          );
          return;
        }
        if (url == _videoUrl) {
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode(
                _buildOfficialVideoIndexPayload(repoName: videoRepoName),
              ),
            ),
          );
          return;
        }
        handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            error: 'Unexpected download URL: $url',
          ),
        );
      },
    ),
  );
  return dio;
}

PluginHubController _createWiredHub({
  required PluginRepositoryService repoService,
  List<PluginManifest>? simulatedInstalled,
}) {
  return PluginHubController(
    repositoryService: repoService,
    onListCatalogPlugins: repoService.listCatalogPlugins,
    onListInstalledPlugins: simulatedInstalled != null
        ? () async => List.of(simulatedInstalled)
        : repoService.listInstalledPlugins,
    onListRepoMetadata: repoService.listRepositoryMetadata,
    onInstallPlugin: simulatedInstalled != null
        ? (p) async {
            simulatedInstalled
              ..removeWhere((e) => e.repoUrl == p.repoUrl && e.id == p.id)
              ..add(p);
            return p;
          }
        : (p) => repoService.installPlugin(repoUrl: p.repoUrl, pluginId: p.id),
    onUninstallPlugin: simulatedInstalled != null
        ? (p) async {
            simulatedInstalled
                .removeWhere((e) => e.repoUrl == p.repoUrl && e.id == p.id);
          }
        : (p) =>
            repoService.uninstallPlugin(repoUrl: p.repoUrl, pluginId: p.id),
    onUnsubscribeRepo: simulatedInstalled != null
        ? (url) async {
            simulatedInstalled.removeWhere((e) => e.repoUrl == url);
            await repoService.unsubscribe(url);
          }
        : null,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DefaultExtensionRepos constants, display name & subtitle disambiguation',
      () {
    test('freezes exact official HTTPS URLs and storage key', () {
      expect(
        DefaultExtensionRepos.fullCatalogUrl,
        'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/index.v2.json',
      );
      expect(
        DefaultExtensionRepos.videoOnlyUrl,
        'https://raw.githubusercontent.com/niancapy/cadence-extensions/main/video-index.v2.json',
      );
      expect(
        DefaultExtensionRepos.urls,
        [_fullUrl, _videoUrl],
      );
      expect(
        DefaultExtensionRepos.seededUrlsStorageKey,
        'cadence_seeded_default_repos_v1',
      );
    });

    test(
        'disambiguates official pair with identical repo.name and is idempotent',
        () {
      const fullMeta = RepoMetadata(
        repoUrl: _fullUrl,
        schemaVersion: 2,
        name: _sharedRepoName,
      );
      const videoMeta = RepoMetadata(
        repoUrl: _videoUrl,
        schemaVersion: 2,
        name: _sharedRepoName,
      );
      const all = [fullMeta, videoMeta];

      final fullName = DefaultExtensionRepos.resolveDisplayName(fullMeta, all);
      final videoName =
          DefaultExtensionRepos.resolveDisplayName(videoMeta, all);

      expect(fullName, '$_sharedRepoName（全量）');
      expect(videoName, '$_sharedRepoName（纯视频）');
      expect(fullName, isNot(videoName));

      // Idempotency: resolving already-disambiguated metadata produces identical names.
      final resolvedAll = [
        fullMeta.copyWith(name: fullName),
        videoMeta.copyWith(name: videoName),
      ];
      expect(
        DefaultExtensionRepos.resolveDisplayName(resolvedAll[0], resolvedAll),
        fullName,
      );
      expect(
        DefaultExtensionRepos.resolveDisplayName(resolvedAll[1], resolvedAll),
        videoName,
      );
    });

    test('uses clear Chinese fallback names when official repo.name is empty',
        () {
      const fullMeta = RepoMetadata(repoUrl: _fullUrl, schemaVersion: 2);
      const videoMeta = RepoMetadata(repoUrl: _videoUrl, schemaVersion: 2);
      const all = [fullMeta, videoMeta];

      expect(
        DefaultExtensionRepos.resolveDisplayName(fullMeta, all),
        'Cadence 官方扩展仓（全量）',
      );
      expect(
        DefaultExtensionRepos.resolveDisplayName(videoMeta, all),
        'Cadence 官方影视仓（纯视频）',
      );
      expect(
        DefaultExtensionRepos.resolveDisplayName(fullMeta, [fullMeta]),
        'Cadence 官方扩展仓（全量）',
      );
      expect(
        DefaultExtensionRepos.resolveDisplayName(videoMeta, [videoMeta]),
        'Cadence 官方影视仓（纯视频）',
      );
    });

    test('disambiguates arbitrary colliding repos by filename, host, or path',
        () {
      // 1. Same name, different filenames on same host
      const a1 = RepoMetadata(
        repoUrl: 'https://mirror.example.com/repo/index.v2.json',
        schemaVersion: 2,
        name: '社区镜像',
      );
      const a2 = RepoMetadata(
        repoUrl: 'https://mirror.example.com/repo/video-index.v2.json',
        schemaVersion: 2,
        name: '社区镜像',
      );
      expect(
        DefaultExtensionRepos.resolveDisplayName(a1, [a1, a2]),
        '社区镜像（index.v2.json）',
      );
      expect(
        DefaultExtensionRepos.resolveDisplayName(a2, [a1, a2]),
        '社区镜像（video-index.v2.json）',
      );

      // 2. Same name, same filename, different hosts
      const b1 = RepoMetadata(
        repoUrl: 'https://alpha.example.com/index.v2.json',
        schemaVersion: 2,
        name: '共享仓',
      );
      const b2 = RepoMetadata(
        repoUrl: 'https://beta.example.com/index.v2.json',
        schemaVersion: 2,
        name: '共享仓',
      );
      expect(
        DefaultExtensionRepos.resolveDisplayName(b1, [b1, b2]),
        '共享仓（alpha.example.com）',
      );
      expect(
        DefaultExtensionRepos.resolveDisplayName(b2, [b1, b2]),
        '共享仓（beta.example.com）',
      );

      // 3. Same name, same host, same filename, different parent directories
      const c1 = RepoMetadata(
        repoUrl: 'https://raw.githubusercontent.com/org-a/repo/main/index.v2.json',
        schemaVersion: 2,
        name: '分支仓',
      );
      const c2 = RepoMetadata(
        repoUrl: 'https://raw.githubusercontent.com/org-b/repo/main/index.v2.json',
        schemaVersion: 2,
        name: '分支仓',
      );
      final c1Name = DefaultExtensionRepos.resolveDisplayName(c1, [c1, c2]);
      final c2Name = DefaultExtensionRepos.resolveDisplayName(c2, [c1, c2]);
      expect(c1Name, contains('org-a'));
      expect(c2Name, contains('org-b'));
      expect(c1Name, isNot(c2Name));
    });

    test('formatRepoSubtitle distinguishes same-host repos and keeps single-host minimal',
        () {
      // Single repo on host -> host only
      expect(
        DefaultExtensionRepos.formatRepoSubtitle(
          'https://repo-a.cadence.test/index.v2.json',
          [
            'https://repo-a.cadence.test/index.v2.json',
            'https://repo-b.cadence.test/index.v2.json',
          ],
        ),
        'repo-a.cadence.test',
      );

      // Official pair sharing raw.githubusercontent.com
      expect(
        DefaultExtensionRepos.formatRepoSubtitle(_fullUrl, [_fullUrl, _videoUrl]),
        'raw.githubusercontent.com/…/index.v2.json',
      );
      expect(
        DefaultExtensionRepos.formatRepoSubtitle(_videoUrl, [_fullUrl, _videoUrl]),
        'raw.githubusercontent.com/…/video-index.v2.json',
      );

      // Same host + same filename in different orgs widens path until unique
      const u1 =
          'https://raw.githubusercontent.com/alice/ext/main/index.v2.json';
      const u2 =
          'https://raw.githubusercontent.com/bob/ext/main/index.v2.json';
      final sub1 = DefaultExtensionRepos.formatRepoSubtitle(u1, [u1, u2]);
      final sub2 = DefaultExtensionRepos.formatRepoSubtitle(u2, [u1, u2]);
      expect(sub1, contains('alice'));
      expect(sub2, contains('bob'));
      expect(sub1, isNot(sub2));
    });
  });

  group('DefaultExtensionRepoSeeder offline lifecycle & invariants', () {
    test('P2-1 disposing during the first index leaves the next URL unseeded',
        () async {
      var disposed = false;
      final requests = <String>[];
      final report = await const DefaultExtensionRepoSeeder().seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: const [],
        isStorageCorrupted: false,
        isCancelled: () => disposed,
        subscribeRepository: (url) async {
          requests.add(url);
          disposed = true;
        },
      );
      expect(requests, [_fullUrl]);
      expect(report.failedUrls, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(DefaultExtensionRepos.seededUrlsStorageKey),
          [_fullUrl]);
    });

    test(
        'first launch seeds both official HTTPS repos with exactly 2 index GETs, 0 script downloads, and NSFW hidden by default',
        () async {
      final requestedUrls = <String>[];
      final dio = _createMockOfficialDio(requestedUrls: requestedUrls);
      final storage = MemoryStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = _createWiredHub(repoService: repoService);
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      await hub.loadSavedRepositories();
      expect(hub.repositories, isEmpty);
      // Offline guarantee: loadSavedRepositories alone performs 0 network requests.
      expect(requestedUrls, isEmpty);

      const seeder = DefaultExtensionRepoSeeder();
      final report = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub.hasCorruptedReposStorage,
        subscribeRepository: hub.subscribeRepository,
      );

      expect(report.skippedBecauseCorrupted, isFalse);
      expect(report.hasFailures, isFalse);
      expect(report.subscribedUrls, [_fullUrl, _videoUrl]);
      expect(report.skippedAlreadySeededUrls, isEmpty);
      expect(report.adoptedExistingUrls, isEmpty);

      // Strictly 2 index GETs, 0 script downloads, 0 QuickJS executions.
      expect(requestedUrls, [_fullUrl, _videoUrl]);
      expect(hub.repositories.map((r) => r.repoUrl).toSet(), {
        _fullUrl,
        _videoUrl,
      });

      // NSFW is strictly hidden by default and excluded from visible counts:
      // full repo: 2 safe comics + 33 safe videos = 35 visible (2 NSFW hidden)
      // video repo: 33 safe videos = 33 visible (1 NSFW hidden)
      expect(hub.showNsfw, isFalse);
      expect(hub.metadataForRepo(_fullUrl).pluginCount, 35);
      expect(hub.metadataForRepo(_videoUrl).pluginCount, 33);
      expect(
        hub.catalogPlugins.where(hub.isVisible).any((p) => p.nsfw),
        isFalse,
      );

      // Enabling NSFW exposes hidden entries; disabling hides them again immediately.
      hub.showNsfw = true;
      expect(hub.metadataForRepo(_fullUrl).pluginCount, 37);
      expect(hub.metadataForRepo(_videoUrl).pluginCount, 34);
      hub.showNsfw = false;
      expect(hub.metadataForRepo(_fullUrl).pluginCount, 35);
      expect(hub.metadataForRepo(_videoUrl).pluginCount, 33);

      // Seeded markers persisted per URL.
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList(DefaultExtensionRepos.seededUrlsStorageKey),
        unorderedEquals([_fullUrl, _videoUrl]),
      );
    });

    test(
        'respects manual deletion across cold restarts (deleting one or both official repos never bounces back)',
        () async {
      final requestedUrls = <String>[];
      final storage = MemoryStorage();
      final dio1 = _createMockOfficialDio(requestedUrls: requestedUrls);
      final repoService1 = PluginRepositoryService(dio: dio1, storage: storage);
      final hub1 = _createWiredHub(repoService: repoService1);
      addTearDown(() {
        hub1.dispose();
        repoService1.dispose();
        dio1.close(force: true);
      });

      const seeder = DefaultExtensionRepoSeeder();
      await hub1.loadSavedRepositories();
      await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub1.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub1.hasCorruptedReposStorage,
        subscribeRepository: hub1.subscribeRepository,
      );
      expect(hub1.repositories, hasLength(2));

      // User deletes the video-only repo.
      await hub1.removeRepository(_videoUrl);
      expect(hub1.repositories.map((r) => r.repoUrl), [_fullUrl]);

      // Simulate cold restart #1 (fresh service + fresh hub, persisted storage & prefs).
      requestedUrls.clear();
      final dio2 = _createMockOfficialDio(requestedUrls: requestedUrls);
      final repoService2 = PluginRepositoryService(dio: dio2, storage: storage);
      final hub2 = _createWiredHub(repoService: repoService2);
      addTearDown(() {
        hub2.dispose();
        repoService2.dispose();
        dio2.close(force: true);
      });

      await hub2.loadSavedRepositories();
      final restart1 = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub2.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub2.hasCorruptedReposStorage,
        subscribeRepository: hub2.subscribeRepository,
      );

      expect(requestedUrls, isEmpty);
      expect(restart1.subscribedUrls, isEmpty);
      expect(restart1.skippedAlreadySeededUrls, [_fullUrl, _videoUrl]);
      expect(hub2.repositories.map((r) => r.repoUrl), [_fullUrl]);

      // User deletes the remaining full catalog repo too (all built-in repos deleted).
      await hub2.removeRepository(_fullUrl);
      expect(hub2.repositories, isEmpty);

      // Simulate cold restart #2 -> neither repo returns, 0 network requests.
      final dio3 = _createMockOfficialDio(requestedUrls: requestedUrls);
      final repoService3 = PluginRepositoryService(dio: dio3, storage: storage);
      final hub3 = _createWiredHub(repoService: repoService3);
      addTearDown(() {
        hub3.dispose();
        repoService3.dispose();
        dio3.close(force: true);
      });

      await hub3.loadSavedRepositories();
      final restart2 = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub3.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub3.hasCorruptedReposStorage,
        subscribeRepository: hub3.subscribeRepository,
      );

      expect(requestedUrls, isEmpty);
      expect(restart2.subscribedUrls, isEmpty);
      expect(restart2.skippedAlreadySeededUrls, [_fullUrl, _videoUrl]);
      expect(hub3.repositories, isEmpty);
    });

    test(
        'existing user upgrade backfills missing video repo losslessly without disturbing installed, disabled, or pinned plugins',
        () async {
      final requestedUrls = <String>[];
      final storage = MemoryStorage();
      final simulatedInstalled = <PluginManifest>[];
      final dio = _createMockOfficialDio(requestedUrls: requestedUrls);
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = _createWiredHub(
        repoService: repoService,
        simulatedInstalled: simulatedInstalled,
      );
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      // Pre-upgrade state: user manually subscribed fullCatalogUrl before v0.3.1,
      // installed & pinned vod.src.00, installed & disabled vod.src.01,
      // and has no seededUrlsStorageKey marker yet.
      await hub.loadSavedRepositories();
      await hub.subscribeRepository(_fullUrl);
      final v00 = hub.catalogPlugins
          .firstWhere((p) => p.repoUrl == _fullUrl && p.id == 'vod.src.00');
      final v01 = hub.catalogPlugins
          .firstWhere((p) => p.repoUrl == _fullUrl && p.id == 'vod.src.01');
      await hub.installPlugin(v00);
      await hub.togglePluginPin(v00);
      await hub.installPlugin(v01);
      await hub.setPluginEnabled(v01, false);
      expect(hub.isPluginPinned(v00), isTrue);
      expect(hub.isPluginEnabled(v01), isFalse);

      // Upgrade launch: seedIfNeeded adopts fullUrl without re-fetching it and backfills videoUrl.
      requestedUrls.clear();
      const seeder = DefaultExtensionRepoSeeder();
      final report = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub.hasCorruptedReposStorage,
        subscribeRepository: hub.subscribeRepository,
      );

      expect(report.adoptedExistingUrls, [_fullUrl]);
      expect(report.subscribedUrls, [_videoUrl]);
      expect(report.hasFailures, isFalse);
      // Only 1 index GET for the missing video-only repo!
      expect(requestedUrls, [_videoUrl]);

      // All pre-existing user state is 100% preserved.
      expect(hub.repositories.map((r) => r.repoUrl).toSet(), {
        _fullUrl,
        _videoUrl,
      });
      expect(hub.isPluginInstalled(v00), isTrue);
      expect(hub.isPluginPinned(v00), isTrue);
      expect(hub.isPluginInstalled(v01), isTrue);
      expect(hub.isPluginEnabled(v01), isFalse);

      // Removing the adopted fullUrl later will NOT bounce back on next launch.
      await hub.removeRepository(_fullUrl);
      requestedUrls.clear();
      final afterDelete = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub.hasCorruptedReposStorage,
        subscribeRepository: hub.subscribeRepository,
      );
      expect(requestedUrls, isEmpty);
      expect(afterDelete.subscribedUrls, isEmpty);
      expect(hub.repositories.map((r) => r.repoUrl), [_videoUrl]);
    });

    test(
        'self-heals after offline or partial-failure first launch and never marks failed URLs seeded',
        () async {
      final requestedUrls = <String>[];
      final storage = MemoryStorage();
      const seeder = DefaultExtensionRepoSeeder();

      // Launch 1: completely offline -> both fail, neither marked seeded.
      final offlineDio = _createMockOfficialDio(
        requestedUrls: requestedUrls,
        failingUrls: {_fullUrl, _videoUrl},
      );
      final service1 = PluginRepositoryService(dio: offlineDio, storage: storage);
      final hub1 = _createWiredHub(repoService: service1);
      addTearDown(() {
        hub1.dispose();
        service1.dispose();
        offlineDio.close(force: true);
      });
      await hub1.loadSavedRepositories();
      final r1 = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub1.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub1.hasCorruptedReposStorage,
        subscribeRepository: hub1.subscribeRepository,
      );
      expect(r1.hasFailures, isTrue);
      expect(r1.subscribedUrls, isEmpty);
      expect(r1.failedUrls.keys.toSet(), {_fullUrl, _videoUrl});
      final prefsAfterOffline = await SharedPreferences.getInstance();
      expect(
        prefsAfterOffline
            .getStringList(DefaultExtensionRepos.seededUrlsStorageKey),
        isNull,
      );

      // Launch 2: partial network (full succeeds, video-only still offline).
      requestedUrls.clear();
      final partialDio = _createMockOfficialDio(
        requestedUrls: requestedUrls,
        failingUrls: {_videoUrl},
      );
      final service2 = PluginRepositoryService(dio: partialDio, storage: storage);
      final hub2 = _createWiredHub(repoService: service2);
      addTearDown(() {
        hub2.dispose();
        service2.dispose();
        partialDio.close(force: true);
      });
      await hub2.loadSavedRepositories();
      final r2 = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub2.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub2.hasCorruptedReposStorage,
        subscribeRepository: hub2.subscribeRepository,
      );
      expect(r2.subscribedUrls, [_fullUrl]);
      expect(r2.failedUrls.keys, [_videoUrl]);
      expect(
        prefsAfterOffline
            .getStringList(DefaultExtensionRepos.seededUrlsStorageKey),
        [_fullUrl],
      );

      // Launch 3: online -> skips already seeded fullUrl and auto-backfills videoUrl.
      requestedUrls.clear();
      final onlineDio = _createMockOfficialDio(requestedUrls: requestedUrls);
      final service3 = PluginRepositoryService(dio: onlineDio, storage: storage);
      final hub3 = _createWiredHub(repoService: service3);
      addTearDown(() {
        hub3.dispose();
        service3.dispose();
        onlineDio.close(force: true);
      });
      await hub3.loadSavedRepositories();
      final r3 = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub3.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub3.hasCorruptedReposStorage,
        subscribeRepository: hub3.subscribeRepository,
      );
      expect(r3.hasFailures, isFalse);
      expect(r3.skippedAlreadySeededUrls, [_fullUrl]);
      expect(r3.subscribedUrls, [_videoUrl]);
      expect(requestedUrls, [_videoUrl]);
      expect(hub3.repositories.map((r) => r.repoUrl).toSet(), {
        _fullUrl,
        _videoUrl,
      });
    });

    test(
        'skips completely with zero writes when repository storage is corrupted, and enforces strict HTTPS validation',
        () async {
      const corruptedRaw = '{not valid json';
      SharedPreferences.setMockInitialValues({
        'cadence_subscribed_plugin_repos_v1': corruptedRaw,
      });
      final requestedUrls = <String>[];
      final dio = _createMockOfficialDio(requestedUrls: requestedUrls);
      final service =
          PluginRepositoryService(dio: dio, storage: MemoryStorage());
      final hub = _createWiredHub(repoService: service);
      addTearDown(() {
        hub.dispose();
        service.dispose();
        dio.close(force: true);
      });

      await hub.loadSavedRepositories();
      expect(hub.hasCorruptedReposStorage, isTrue);

      const seeder = DefaultExtensionRepoSeeder();
      var subscribeCalls = 0;
      final report = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub.hasCorruptedReposStorage,
        subscribeRepository: (url) async {
          subscribeCalls++;
          await hub.subscribeRepository(url);
        },
      );

      expect(report.skippedBecauseCorrupted, isTrue);
      expect(subscribeCalls, 0);
      expect(requestedUrls, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cadence_subscribed_plugin_repos_v1'), corruptedRaw);
      expect(
        prefs.getStringList(DefaultExtensionRepos.seededUrlsStorageKey),
        isNull,
      );

      // Strict HTTPS validation rejects HTTP and fragment URLs before invoking subscribeRepository.
      SharedPreferences.setMockInitialValues({});
      var badUrlCalls = 0;
      final badReport = await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: const [],
        isStorageCorrupted: false,
        subscribeRepository: (_) async => badUrlCalls++,
        defaultUrls: const [
          'http://insecure.example.com/index.v2.json',
          'https://example.com/index.v2.json#frag',
          'not-a-url',
        ],
      );
      expect(badUrlCalls, 0);
      expect(badReport.subscribedUrls, isEmpty);
      expect(badReport.failedUrls, hasLength(3));
      final cleanPrefs = await SharedPreferences.getInstance();
      expect(
        cleanPrefs.getStringList(DefaultExtensionRepos.seededUrlsStorageKey),
        isNull,
      );
    });
  });

  group(
      'Dual official repos coexistence (33 shared video IDs) & ExtensionReposPanel UI',
      () {
    test(
        'isolates install, enable/disable, pin, and uninstall across both official repos sharing 33 identical video plugin IDs',
        () async {
      final requestedUrls = <String>[];
      final simulatedInstalled = <PluginManifest>[];
      final dio = _createMockOfficialDio(requestedUrls: requestedUrls);
      final repoService =
          PluginRepositoryService(dio: dio, storage: MemoryStorage());
      final hub = _createWiredHub(
        repoService: repoService,
        simulatedInstalled: simulatedInstalled,
      );
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      await hub.loadSavedRepositories();
      const seeder = DefaultExtensionRepoSeeder();
      await seeder.seedIfNeeded(
        prefsProvider: SharedPreferences.getInstance,
        existingRepoUrls: hub.repositories.map((r) => r.repoUrl),
        isStorageCorrupted: hub.hasCorruptedReposStorage,
        subscribeRepository: hub.subscribeRepository,
      );

      final fullVideos = hub.catalogPlugins
          .where((p) =>
              p.repoUrl == _fullUrl && p.mediaType == 'video' && !p.nsfw)
          .toList();
      final onlyVideos = hub.catalogPlugins
          .where((p) =>
              p.repoUrl == _videoUrl && p.mediaType == 'video' && !p.nsfw)
          .toList();
      expect(fullVideos, hasLength(33));
      expect(onlyVideos, hasLength(33));

      final fullSrc0 = fullVideos.firstWhere((p) => p.id == 'vod.src.00');
      final videoSrc0 = onlyVideos.firstWhere((p) => p.id == 'vod.src.00');

      // Install in both repos; pin & disable only in fullUrl -> videoUrl stays unaffected.
      await hub.installPlugin(fullSrc0);
      await hub.installPlugin(videoSrc0);
      await hub.togglePluginPin(fullSrc0);
      await hub.setPluginEnabled(fullSrc0, false);

      expect(hub.isPluginInstalled(fullSrc0), isTrue);
      expect(hub.isPluginInstalled(videoSrc0), isTrue);
      expect(hub.isPluginPinned(fullSrc0), isTrue);
      expect(hub.isPluginPinned(videoSrc0), isFalse);
      expect(hub.isPluginEnabled(fullSrc0), isFalse);
      expect(hub.isPluginEnabled(videoSrc0), isTrue);

      // Uninstalling from fullUrl leaves videoUrl installed and enabled.
      await hub.uninstallPlugin(fullSrc0);
      expect(hub.isPluginInstalled(fullSrc0), isFalse);
      expect(hub.isPluginInstalled(videoSrc0), isTrue);
      expect(hub.isPluginEnabled(videoSrc0), isTrue);
    });

    testWidgets(
        'ExtensionReposPanel renders disambiguated titles, subtitles, refresh/delete dialogs with 0 overflow across viewports',
        (tester) async {
      final requestedUrls = <String>[];
      final dio = _createMockOfficialDio(requestedUrls: requestedUrls);
      final storage = MemoryStorage();
      final repoService = PluginRepositoryService(dio: dio, storage: storage);
      final hub = _createWiredHub(repoService: repoService);
      addTearDown(() {
        hub.dispose();
        repoService.dispose();
        dio.close(force: true);
      });

      const seeder = DefaultExtensionRepoSeeder();
      await tester.runAsync(() async {
        await hub.loadSavedRepositories();
        await seeder.seedIfNeeded(
          prefsProvider: SharedPreferences.getInstance,
          existingRepoUrls: hub.repositories.map((r) => r.repoUrl),
          isStorageCorrupted: hub.hasCorruptedReposStorage,
          subscribeRepository: hub.subscribeRepository,
        );
      });

      for (final size in const [
        Size(390, 844),
        Size(844, 390),
        Size(1280, 800),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildCadenceLightTheme(SessionMode.solo),
            home: Scaffold(
              body: ExtensionReposPanel(
                pluginHub: hub,
                onClose: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('extension_repo_title_$_videoUrl')),
          120,
          scrollable: scrollable,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('extension_repo_title_$_videoUrl')),
              )
              .data,
          '$_sharedRepoName（纯视频）',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey('extension_repo_subtitle_$_videoUrl'),
                ),
              )
              .data,
          'raw.githubusercontent.com/…/video-index.v2.json',
        );

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('extension_repo_title_$_fullUrl')),
          120,
          scrollable: scrollable,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('extension_repo_title_$_fullUrl')),
              )
              .data,
          '$_sharedRepoName（全量）',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('extension_repo_subtitle_$_fullUrl')),
              )
              .data,
          'raw.githubusercontent.com/…/index.v2.json',
        );
      }
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Single refresh feedback uses disambiguated display name.
      await tester.tap(
        find.byKey(const ValueKey('extension_repo_refresh_$_videoUrl')),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('已刷新「$_sharedRepoName（纯视频）」（33 个可见扩展）'),
        findsOneWidget,
      );

      // Delete confirmation dialog uses disambiguated display name and prevents bounce-back.
      await tester.tap(
        find.byKey(const ValueKey('extension_repo_delete_$_videoUrl')),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('确认删除「$_sharedRepoName（纯视频）」'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('extension_repo_delete_confirm_btn')),
      );
      await tester.pumpAndSettle();

      expect(hub.repositories.map((r) => r.repoUrl), [_fullUrl]);

      // Cold restart seeding must not re-add the deleted video-only repo.
      requestedUrls.clear();
      final postDeleteReport = await tester.runAsync(
        () => seeder.seedIfNeeded(
          prefsProvider: SharedPreferences.getInstance,
          existingRepoUrls: hub.repositories.map((r) => r.repoUrl),
          isStorageCorrupted: hub.hasCorruptedReposStorage,
          subscribeRepository: hub.subscribeRepository,
        ),
      );
      expect(postDeleteReport!.subscribedUrls, isEmpty);
      expect(requestedUrls, isEmpty);
      expect(hub.repositories.map((r) => r.repoUrl), [_fullUrl]);
    });
  });
}
