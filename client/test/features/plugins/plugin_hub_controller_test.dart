import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/widgets/solo_hero_section.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Built-in demo catalog stream resolution (Red Line 3 & distinct URLs)',
      () {
    test(
        'resolves every built-in episode and backup line to distinct non-Akamai HTTPS streams with strictly logical ep_ids',
        () async {
      final hub = PluginHubController();
      addTearDown(hub.dispose);

      expect(LocalCatalogItem.builtInCatalog.length, 3);
      expect(
        LocalCatalogItem.builtInCatalog.map((item) => item.descriptor.mediaId),
        ['bbb_demo', 'sintel_demo', 'tos_demo'],
      );

      final resolvedUrls = <String, String>{};

      for (final item in LocalCatalogItem.builtInCatalog) {
        for (int lineIdx = 0; lineIdx < item.lines.length; lineIdx++) {
          final line = item.lines[lineIdx];
          for (final ep in line.episodes) {
            // Red Line 3: logical ep_id must NEVER embed URLs or file paths
            expect(ep.epId.contains('://'), isFalse, reason: ep.epId);
            expect(ep.epId.startsWith('http'), isFalse, reason: ep.epId);
            expect(ep.epId.endsWith('.m3u8'), isFalse, reason: ep.epId);
            expect(ep.epId.endsWith('.mp4'), isFalse, reason: ep.epId);

            final descriptor = SharedMediaDescriptor(
              pluginId: PluginHubController.builtInDemoManifest.id,
              repoUrl: '',
              mediaId: item.descriptor.mediaId,
              lineIndex: lineIdx,
              epId: ep.epId,
              title: item.descriptor.title,
              episodeTitle: ep.title,
            );
            expect(descriptor.hasLogicalIds, isTrue, reason: ep.epId);

            final source = await hub.resolveStream(descriptor);
            final uri = Uri.tryParse(source.url);
            expect(uri, isNotNull, reason: '${ep.epId} -> ${source.url}');
            expect(uri!.scheme, 'https', reason: '${ep.epId} -> ${source.url}');
            expect(uri.host, isNotEmpty, reason: '${ep.epId} -> ${source.url}');
            expect(
              uri.host,
              isNot('bitdash-a.akamaihd.net'),
              reason: 'Dead HTTP 403 Akamai Sintel URL must not be used',
            );
            expect(
              resolvedUrls.containsValue(source.url),
              isFalse,
              reason:
                  'Duplicate URL detected for ${ep.epId}: ${source.url} already used by '
                  '${resolvedUrls.entries.where((e) => e.value == source.url).map((e) => e.key).join(', ')}',
            );
            resolvedUrls[ep.epId] = source.url;
          }
        }
      }

      // Legacy backward-compatible aliases must also resolve cleanly without Akamai 403
      for (final alias in const [
        (mediaId: 'bbb_demo', epId: 'bbb_demo_ep1'),
        (mediaId: 'sintel_demo', epId: 'sintel_demo_ep1'),
      ]) {
        final source = await hub.resolveStream(
          SharedMediaDescriptor(
            pluginId: PluginHubController.builtInDemoManifest.id,
            repoUrl: '',
            mediaId: alias.mediaId,
            lineIndex: 0,
            epId: alias.epId,
            title: alias.mediaId,
          ),
        );
        final uri = Uri.parse(source.url);
        expect(uri.scheme, 'https');
        expect(uri.host, isNot('bitdash-a.akamaihd.net'));
        expect(
          resolvedUrls.containsValue(source.url),
          isFalse,
          reason: 'Alias ${alias.epId} should map to a distinct stream URL',
        );
        resolvedUrls[alias.epId] = source.url;
      }

      // Expected total distinct streams across all 3 titles, lines, and aliases
      expect(resolvedUrls.length, 11);
      expect(resolvedUrls.values.toSet().length, 11);
    });

    test('linesForMedia returns empty list for unknown mediaId instead of falling back to BBB',
        () {
      expect(LocalCatalogItem.linesForMedia('unknown_media_id'), isEmpty);
      expect(LocalCatalogItem.linesForMedia('bbb_demo').length, 2);
      expect(LocalCatalogItem.linesForMedia('sintel_demo').length, 1);
      expect(LocalCatalogItem.linesForMedia('tos_demo').length, 2);
    });
  });

  group('PluginHubController toggles, local import, updates & partial search', () {
    const validLocalScript = '''
globalThis.manifest = { id: 'custom_local', name: '本地自定义源', version: '1.0.0', type: 'video' };
async function search(keyword) { return []; }
async function getDetail(mediaId) { return { title: '', cover: '', desc: '', lines: [] }; }
async function getPlayUrl(epId) { return { url: 'https://example.test/a.m3u8', format: 'hls' }; }
''';

    test('persists plugin enable/disable state and invokes optional toggle bridge',
        () async {
      final toggled = <(String, bool)>[];
      final hub = PluginHubController(
        onPluginToggle: (plugin, enabled) async {
          toggled.add((plugin.id, enabled));
        },
      );
      addTearDown(hub.dispose);

      expect(hub.isPluginEnabled(PluginHubController.builtInDemoManifest), isTrue);
      await hub.setPluginEnabled(PluginHubController.builtInDemoManifest, false);
      expect(hub.isPluginEnabled(PluginHubController.builtInDemoManifest), isFalse);
      expect(hub.enabledPlugins, isEmpty);
      expect(toggled, [('mock_vod_demo', false)]);

      final result = await hub.searchEnabled('Sintel');
      expect(result.searchedSourceCount, 0);
      expect(result.hits, isEmpty);

      // Rehydrates disabled state in a fresh controller instance
      final restored = PluginHubController();
      addTearDown(restored.dispose);
      await restored.loadSavedRepositories();
      expect(
        restored.isPluginEnabled(PluginHubController.builtInDemoManifest),
        isFalse,
      );
    });

    test('validates and persists locally imported JS plugin drafts', () async {
      final hub = PluginHubController();
      addTearDown(hub.dispose);

      expect(
        hub.validateLocalPluginDraft(name: '', id: 'a1', code: validLocalScript).isValid,
        isFalse,
      );
      expect(
        hub.validateLocalPluginDraft(name: '测试源', id: 'bad id!', code: validLocalScript).isValid,
        isFalse,
      );
      expect(
        hub.validateLocalPluginDraft(name: '测试源', id: 'local_1', code: '   ').isValid,
        isFalse,
      );
      expect(
        hub.validateLocalPluginDraft(
          name: '测试源',
          id: 'local_1',
          code: 'function search() { return [; } function getDetail(){} function getPlayUrl(){}',
        ).isValid,
        isFalse,
      );
      expect(
        hub.validateLocalPluginDraft(
          name: '测试源',
          id: 'local_1',
          code: 'function search() { return []; }',
        ).isValid,
        isFalse,
      );

      final manifest = await hub.importLocalPlugin(
        name: '本地自定义源',
        id: 'custom_local',
        code: validLocalScript,
      );
      expect(manifest.id, 'custom_local');
      expect(manifest.repoUrl, PluginHubController.localPluginRepoUrl);
      expect(hub.localPlugins.length, 1);

      final restored = PluginHubController();
      addTearDown(restored.dispose);
      await restored.loadSavedRepositories();
      expect(restored.localPlugins.length, 1);
      expect(restored.localPlugins.first.manifest.name, '本地自定义源');
    });

    test('aggregates search results across enabled sources with partial failure isolation',
        () async {
      final hub = PluginHubController(
        onSearchPlugin: (plugin, keyword) async {
          if (plugin.id == 'broken_local') {
            throw StateError('源站超时');
          }
          return LocalCatalogItem.searchBuiltIn(keyword);
        },
      );
      addTearDown(hub.dispose);

      await hub.importLocalPlugin(
        name: '异常测试源',
        id: 'broken_local',
        code: validLocalScript,
      );

      final partial = await hub.searchEnabled('Sintel');
      expect(partial.searchedSourceCount, 2);
      expect(partial.hits.length, 1);
      expect(partial.hits.first.item.mediaId, 'sintel_demo');
      expect(partial.failures.length, 1);
      expect(partial.failures.first.plugin.id, 'broken_local');
      expect(partial.hasPartialFailure, isTrue);
      expect(partial.allFailed, isFalse);

      // Disabling the failing plugin removes the failure cleanly
      await hub.setPluginEnabled(hub.localPlugins.first.manifest, false);
      final clean = await hub.searchEnabled('Sintel');
      expect(clean.searchedSourceCount, 1);
      expect(clean.hits.length, 1);
      expect(clean.failures, isEmpty);
      expect(clean.hasPartialFailure, isFalse);
    });

    test('checkForUpdates & applyAvailableUpdates support core bridge callbacks',
        () async {
      var applied = false;
      final hub = PluginHubController(
        onCheckUpdates: (_) async => const PluginUpdateCheckResult(
          updates: [
            PluginUpdateItem(
              repoUrl: 'https://plugins.cadence.test/index.json',
              current: PluginManifest(
                id: 'vod_a',
                name: '测试影视源',
                version: '1.0.0',
                type: 'video',
                repoUrl: 'https://plugins.cadence.test/index.json',
              ),
              latest: PluginManifest(
                id: 'vod_a',
                name: '测试影视源',
                version: '1.2.0',
                type: 'video',
                repoUrl: 'https://plugins.cadence.test/index.json',
              ),
            ),
          ],
        ),
        onApplyUpdates: (_) async {
          applied = true;
        },
      );
      addTearDown(hub.dispose);

      final check = await hub.checkForUpdates();
      expect(check.hasUpdates, isTrue);
      expect(hub.hasAvailableUpdates, isTrue);

      final count = await hub.applyAvailableUpdates();
      expect(count, 1);
      expect(applied, isTrue);
      expect(hub.hasAvailableUpdates, isFalse);
    });
  });
}
