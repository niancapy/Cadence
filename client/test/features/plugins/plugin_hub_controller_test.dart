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
}
