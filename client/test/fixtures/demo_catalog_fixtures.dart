import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/home/widgets/solo_hero_section.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter_test/flutter_test.dart';

const demoVideo = PluginManifest(
  id: 'mock_vod_demo',
  name: '公开测试流演示源',
  version: '1.0.0',
  type: 'video',
  repoUrl: PluginManifest.localRepoUrl,
);

final legacyDemoVideo = SharedMediaDescriptor.fromJson({
  ...demoCatalog.first.descriptor.toJson(),
  'repo_url': '',
});

Future<void> searchSintel(WidgetTester tester) async {
  await tester.enterText(
      find.byKey(const ValueKey('room_media_switcher_search_input')), 'Sintel');
  await tester
      .tap(find.byKey(const ValueKey('room_media_switcher_search_btn')));
  await tester.pumpAndSettle();
}

const demoVideoScript = r'''
globalThis.manifest = { id: 'mock_vod_demo', name: '公开测试流演示源', version: '1.0.0', type: 'video' };
globalThis.search = async () => [];
globalThis.getDetail = async () => ({});
globalThis.getPlayUrl = async () => ({url: 'https://stream.test/fixture.m3u8', format: 'hls'});
''';

Future<PluginManifest> installDemoVideo(PluginHubController hub) =>
    hub.importLocalPlugin(
        id: demoVideo.id, name: demoVideo.name, code: demoVideoScript);

Future<PluginHubController> demoVideoHub() async {
  final hub = PluginHubController(
    onSearchPlugin: (_, query) async => searchDemo(query),
    onGetDetail: (_, id) async => demoDetail(id)!,
    onResolveStream: (media) async => demoStreams[media.epId]!,
  );
  addTearDown(hub.dispose);
  await installDemoVideo(hub);
  return hub;
}

const List<LocalCatalogItem> demoCatalog = [
  LocalCatalogItem(
    descriptor: SharedMediaDescriptor(
      pluginId: 'mock_vod_demo',
      repoUrl: PluginManifest.localRepoUrl,
      mediaId: 'bbb_demo',
      lineIndex: 0,
      epId: 'bbb_hls_1080p',
      title: 'Big Buck Bunny 开源测试片',
      episodeTitle: '第01集 · 1080P 正片',
    ),
    sourceLabel: '内置片库',
    subtitle: 'Blender 开源动画短片，描绘清晨草地上温柔大兔与顽皮松鼠之间的轻松日常。',
    year: '2008',
    tags: ['动画', '治愈', '1080P'],
    duration: Duration(minutes: 9, seconds: 56),
    updatedAtMs: 1766188800000,
    lines: [
      PlayLine(
        name: '超清线路',
        episodes: [
          EpisodeItem(epId: 'bbb_hls_1080p', title: '第01集 · 1080P 正片'),
          EpisodeItem(epId: 'bbb_hls_720p', title: '第02集 · 导演剪辑版'),
          EpisodeItem(epId: 'bbb_hls_bonus', title: '第03集 · 制作花絮'),
        ],
      ),
      PlayLine(
        name: '流畅备用',
        episodes: [
          EpisodeItem(epId: 'bbb_backup_720p', title: '第01集 · 720P 流畅'),
          EpisodeItem(epId: 'bbb_backup_480p', title: '第02集 · 480P 省流'),
        ],
      ),
    ],
  ),
  LocalCatalogItem(
    descriptor: SharedMediaDescriptor(
      pluginId: 'mock_vod_demo',
      repoUrl: PluginManifest.localRepoUrl,
      mediaId: 'sintel_demo',
      lineIndex: 0,
      epId: 'sintel_ep01',
      title: 'Sintel 寻龙奇旅',
      episodeTitle: '第01集 · 剧场版',
    ),
    sourceLabel: '内置片库',
    subtitle: '奇幻冒险动画短片，少女踏上跨越风雪与荒原的旅途，寻找失散的小幼龙。',
    year: '2010',
    tags: ['奇幻', '冒险', '剧场版'],
    duration: Duration(minutes: 14, seconds: 48),
    updatedAtMs: 1766016000000,
    lines: [
      PlayLine(
        name: '原画线路',
        episodes: [
          EpisodeItem(epId: 'sintel_ep01', title: '第01集 · 剧场版'),
          EpisodeItem(epId: 'sintel_ep02', title: '第02集 · 概念原画集'),
        ],
      ),
    ],
  ),
  LocalCatalogItem(
    descriptor: SharedMediaDescriptor(
      pluginId: 'mock_vod_demo',
      repoUrl: PluginManifest.localRepoUrl,
      mediaId: 'tos_demo',
      lineIndex: 0,
      epId: 'tos_ep01',
      title: 'Tears of Steel 钢铁之泪',
      episodeTitle: '第01集 · 科幻样片',
    ),
    sourceLabel: '内置片库',
    subtitle: '实拍科幻特效短片，在近未来阿姆斯特丹展开关于记忆重塑与救赎的实验。',
    year: '2012',
    tags: ['科幻', '实拍', '特效'],
    duration: Duration(minutes: 12, seconds: 14),
    updatedAtMs: 1765756800000,
    lines: [
      PlayLine(
        name: '原画线路',
        episodes: [
          EpisodeItem(epId: 'tos_ep01', title: '第01集 · 科幻样片'),
        ],
      ),
      PlayLine(
        name: '备用线路',
        episodes: [
          EpisodeItem(epId: 'tos_backup_720p', title: '第01集 · 720P 备用'),
        ],
      ),
    ],
  ),
];

// Every built-in episode & play-line resolves to a distinct, HTTP 200 verified
// open-source test stream while keeping ep_id strictly logical (Red Line 3).
const Map<String, PlayStreamSource> demoStreams = {
  'bbb_hls_1080p': PlayStreamSource(
    url:
        'https://test-streams.mux.dev/x36xhzz/url_8/193039199_mp4_h264_aac_fhd_7.m3u8',
    format: 'hls',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'bbb_hls_720p': PlayStreamSource(
    url:
        'https://test-streams.mux.dev/x36xhzz/url_0/193039199_mp4_h264_aac_hd_7.m3u8',
    format: 'hls',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'bbb_hls_bonus': PlayStreamSource(
    url: 'https://media.w3.org/2010/05/bunny/trailer.mp4',
    format: 'mp4',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'bbb_backup_720p': PlayStreamSource(
    url: 'https://media.w3.org/2010/05/bunny/movie.mp4',
    format: 'mp4',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'bbb_backup_480p': PlayStreamSource(
    url:
        'https://test-streams.mux.dev/x36xhzz/url_6/193039199_mp4_h264_aac_hq_7.m3u8',
    format: 'hls',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'bbb_demo_ep1': PlayStreamSource(
    url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
    format: 'hls',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'sintel_ep01': PlayStreamSource(
    url: 'https://media.w3.org/2010/05/sintel/trailer_hd.mp4',
    format: 'mp4',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'sintel_ep02': PlayStreamSource(
    url: 'https://media.w3.org/2010/05/sintel/trailer.mp4',
    format: 'mp4',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'sintel_demo_ep1': PlayStreamSource(
    url: 'https://media.w3.org/2010/05/sintel/trailer.webm',
    format: 'webm',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'tos_ep01': PlayStreamSource(
    url:
        'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8',
    format: 'hls',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
  'tos_backup_720p': PlayStreamSource(
    url:
        'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.mp4/.m3u8',
    format: 'hls',
    headers: {'User-Agent': 'Cadence/0.3'},
  ),
};

List<PlayLine> demoLines(String mediaId) {
  for (final item in demoCatalog) {
    if (item.descriptor.mediaId == mediaId) return item.lines;
  }
  return const [];
}

List<MediaSearchItem> searchDemo(String keyword) {
  final q = keyword.trim().toLowerCase();
  return demoCatalog
      .where((item) {
        if (q.isEmpty) return true;
        return item.descriptor.title.toLowerCase().contains(q) ||
            item.descriptor.episodeTitle.toLowerCase().contains(q) ||
            item.subtitle.toLowerCase().contains(q) ||
            item.sourceLabel.toLowerCase().contains(q);
      })
      .map(
        (item) => MediaSearchItem(
          mediaId: item.descriptor.mediaId,
          title: item.descriptor.title,
          cover: '',
          remark: item.descriptor.episodeTitle,
        ),
      )
      .toList();
}

MediaDetail? demoDetail(String mediaId) {
  for (final item in demoCatalog) {
    if (item.descriptor.mediaId == mediaId) {
      return MediaDetail(
        title: item.descriptor.title,
        cover: '',
        desc: item.subtitle,
        lines: item.lines,
        year: item.year,
        tags: item.tags,
      );
    }
  }
  return null;
}
