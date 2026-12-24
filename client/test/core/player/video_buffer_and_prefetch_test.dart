import 'dart:async';
import 'dart:convert';

import 'package:cadence_client/core/player/local_player_controller.dart';
import 'package:cadence_client/core/player/video_buffer_config.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugin/test_runtime.dart';
import 'test_player.dart';

class BufferPlayer extends TestPlayer {
  void bufferTo(Duration value) => bufferController.add(value);
  void buffering(bool value) => bufferingController.add(value);
  void percentage(double value) => bufferingPercentageController.add(value);
}

class _DelayedStorage extends MemoryStorage {
  final started = Completer<void>();
  final release = Completer<void>();
  final hold = Completer<void>();

  @override
  Future<String?> getString(String key) async {
    if (hold.isCompleted && !release.isCompleted && key.contains('"calls"')) {
      started.complete();
      await release.future;
    }
    return super.getString(key);
  }
}

void main() {
  const key = 'cadence_video_preferences_v1';
  final second =
      SharedMediaDescriptor.fromJson({...episode.toJson(), 'ep_id': 'ep2'});
  late BufferPlayer platform;
  late VideoPreferencesController preferences;
  late LocalPlayerController local;
  late ResolveStreamCallback resolve;
  late List<String> calls;

  void start() {
    SharedPreferences.setMockInitialValues({key: '{"seek_step_seconds":15}'});
    platform = BufferPlayer();
    calls = [];
    preferences = VideoPreferencesController();
    resolve = (media) async => PlayStreamSource(
        url: 'https://cdn.test/${media.epId}.mp4',
        format: 'mp4',
        headers: {'X-Episode': media.epId});
    local = LocalPlayerController(
      player: Player(platformPlayer: platform),
      videoPreferences: preferences,
      resolveStream: (media) {
        calls.add(media.epId);
        return resolve(media);
      },
    );
  }

  Future<void> finish() async {
    local.dispose();
    preferences.dispose();
    await local.player.dispose();
  }

  test('all six profiles bound both demuxer queues and time windows', () {
    for (final (platform, profile, forward, back, cache, read, hysteresis) in [
      (TargetPlatform.android, VideoBufferProfile.low, 16, 8, 15, 8, 10),
      (TargetPlatform.iOS, VideoBufferProfile.standard, 32, 16, 30, 15, 20),
      (TargetPlatform.android, VideoBufferProfile.high, 64, 24, 60, 30, 40),
      (TargetPlatform.windows, VideoBufferProfile.low, 24, 12, 20, 10, 13),
      (TargetPlatform.macOS, VideoBufferProfile.standard, 64, 32, 45, 20, 30),
      (TargetPlatform.linux, VideoBufferProfile.high, 128, 48, 90, 40, 60),
    ]) {
      final config = VideoBufferConfig(profile, platform);
      final values = config.properties(suspended: false);
      expect(config.bufferSize, forward * 1048576);
      expect(values['demuxer-max-bytes'], '${forward * 1048576}');
      expect(values['demuxer-max-back-bytes'], '${back * 1048576}');
      expect(values['cache-secs'], '$cache');
      expect(values['demuxer-readahead-secs'], '$read');
      expect(values['demuxer-hysteresis-secs'], '$hysteresis');
      expect(values['cache-on-disk'], 'no');
    }
  });

  test('v1 settings preserve the old step and round trip both new keys',
      () async {
    start();
    addTearDown(finish);
    await preferences.load();
    expect(preferences.value.seekStepSeconds, 15);
    expect(preferences.value.bufferProfile, VideoBufferProfile.standard);
    expect(preferences.value.preloadNextEpisode, isTrue);
    await preferences.update(preferences.value.copyWith(
        bufferProfile: VideoBufferProfile.high, preloadNextEpisode: false));
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString(key)!);
    expect(saved['buffer_profile'], 'high');
    expect(saved['preload_next_episode'], false);
    await preferences.load();
    expect(preferences.value.bufferProfile, VideoBufferProfile.high);
    expect(preferences.value.preloadNextEpisode, isFalse);
    expect(VideoBufferProfile.fromStorageValue('unknown'),
        VideoBufferProfile.standard);
  });

  testWidgets(
      'stream reports clamped progress, continuous five-second stall and original-player retry',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    await platform.seek(const Duration(milliseconds: 12345));
    await local.setTemporarySpeed(2);
    platform.bufferTo(const Duration(seconds: -1));
    platform.percentage(150);
    platform.buffering(true);
    await tester.pump();
    expect(local.bufferedPosition, Duration.zero);
    expect(local.bufferingPercentage, 100);
    expect(local.isBuffering, isTrue);
    platform.bufferTo(const Duration(seconds: 18));
    platform.percentage(47.5);
    await tester.pump(const Duration(milliseconds: 4999));
    expect(local.isStalled, isFalse);
    expect(local.bufferedPosition, const Duration(seconds: 18));
    expect(local.bufferingPercentage, 47.5);
    await tester.pump(const Duration(milliseconds: 1));
    expect(local.isStalled, isTrue);
    await local.retryCurrentStream();
    expect(local.player.platform, same(platform));
    expect(platform.opened, hasLength(2));
    expect(local.currentPositionMs, 12345);
    expect(local.isPlaying, isTrue);
    expect(platform.state.rate, 2);
    expect(local.isStalled, isFalse);
    expect(local.bufferedPosition, Duration.zero);
    expect(local.bufferingPercentage, 0);
    await finish();
  });

  testWidgets(
      'same-line 85% prefetch is single-use, deduplicated and expires at 90s',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    await platform.seek(const Duration(seconds: 3059));
    await local.prefetchNextEpisode(second);
    await platform.seek(const Duration(seconds: 3060));
    await local.prefetchNextEpisode(
        SharedMediaDescriptor.fromJson({...second.toJson(), 'line_index': 2}));
    expect(calls, ['ep1']);
    await local.prefetchNextEpisode(second);
    await local.prefetchNextEpisode(second);
    expect(calls, ['ep1', 'ep2']);
    await tester.pump(const Duration(milliseconds: 89999));
    expect(local.hasPrefetchedNextEpisode, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(local.hasPrefetchedNextEpisode, isFalse);
    await local.prefetchNextEpisode(second);
    await local.openAndPlaySolo(second);
    expect(calls, ['ep1', 'ep2', 'ep2']);
    expect(platform.opened.last.httpHeaders, {'X-Episode': 'ep2'});
    expect(local.hasPrefetchedNextEpisode, isFalse);
    final saved = (await SharedPreferences.getInstance())
        .getString('cadence_solo_last_media')!;
    expect(saved, isNot(contains('cdn.test')));
    expect(saved, isNot(contains('X-Episode')));
    await finish();
  });

  testWidgets(
      'short clips skip prefetch, last 60s qualify and toggling off cancels late work',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    platform.state = platform.state.copyWith(
        duration: const Duration(seconds: 59),
        position: const Duration(seconds: 56));
    await local.prefetchNextEpisode(second);
    expect(calls, ['ep1']);
    platform.state =
        platform.state.copyWith(duration: const Duration(seconds: 116));
    final pending = Completer<PlayStreamSource>();
    resolve = (_) => pending.future;
    final attempt = local.prefetchNextEpisode(second);
    await preferences
        .update(preferences.value.copyWith(preloadNextEpisode: false));
    await attempt;
    pending.complete(source);
    await tester.pump();
    await local.prefetchNextEpisode(second);
    expect(calls, ['ep1', 'ep2']);
    expect(local.hasPrefetchedNextEpisode, isFalse);
    await finish();
  });

  testWidgets(
      'switch, comic suspension and speculative failure discard stale results',
      (tester) async {
    start();
    await local.openAndPlaySolo(episode);
    await platform.seek(const Duration(minutes: 59));
    final pending = Completer<PlayStreamSource>();
    resolve = (_) => pending.future;
    final attempt = local.prefetchNextEpisode(second);
    resolve = (_) async => source;
    await local.openAndPlaySolo(episode);
    await attempt;
    pending.complete(source);
    await tester.pump();
    expect(local.hasPrefetchedNextEpisode, isFalse);
    await platform.seek(const Duration(minutes: 59));
    resolve = (_) async => throw StateError('failed');
    await local.prefetchNextEpisode(second);
    expect(local.hasPrefetchedNextEpisode, isFalse);
    local.clearPrefetch();
    resolve = (_) async => source;
    await local.prefetchNextEpisode(second);
    expect(local.hasPrefetchedNextEpisode, isTrue);
    await local.suspendForCrossMedia();
    expect(local.hasPrefetchedNextEpisode, isFalse);
    await finish();
  });

  setUpAll(() => buildQuickJs(directory: 'quickjs_video_buffer'));
  test('disable cancels only the QuickJS getPlayUrl HTTP request', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final started = Completer<RequestOptions>();
    final release = Completer<void>();
    dio.interceptors
        .add(InterceptorsWrapper(onRequest: (request, handler) async {
      if (request.uri.path == '/hold') {
        started.complete(request);
        await release.future;
      }
      handler.resolve(Response<String>(
          requestOptions: request, statusCode: 200, data: 'ok'));
    }));
    final repo = PluginRepositoryService(storage: MemoryStorage(), dio: dio);
    addTearDown(repo.dispose);
    start();
    addTearDown(finish);
    const origin = PluginManifest.localRepoUrl;
    await repo.importLocalPlugin(
        id: 'demo', name: 'Demo', version: '1', sourceCode: '''
      globalThis.search = async () => [];
      globalThis.getDetail = async () => ({});
      globalThis.getPlayUrl = async id => {
        if (id === 'ep2') await cadence.http.get('https://example.org/hold');
        return {url:'https://cdn.test/'+id+'.mp4',format:'mp4'};
      };
    ''');
    await local.playResolvedMedia(
        SharedMediaDescriptor.fromJson(
            {...episode.toJson(), 'repo_url': origin}),
        repository: repo);
    await platform.seek(const Duration(minutes: 59));
    final pending = local.prefetchNextEpisode(SharedMediaDescriptor.fromJson(
        {...second.toJson(), 'repo_url': origin}));
    final request = await started.future.timeout(const Duration(seconds: 5));
    await repo.setPluginEnabled('demo', false, repoUrl: origin);
    await pending;
    final cancelled = request.cancelToken?.isCancelled;
    release.complete();
    await pumpEventQueue();
    expect(local.hasPrefetchedNextEpisode, isFalse);
    expect(cancelled, isTrue);
    expect((await dio.get<String>('https://example.org/other')).data, 'ok');
  });

  test(
      'QuickJS prefetched headers survive consumption, disable and removal revoke the slot',
      () async {
    final storage = _DelayedStorage();
    final repo = PluginRepositoryService(storage: storage);
    addTearDown(repo.dispose);
    start();
    addTearDown(finish);
    const origin = PluginManifest.localRepoUrl;
    await repo.importLocalPlugin(
        id: 'demo', name: 'Demo', version: '1', sourceCode: '''
      globalThis.search = async () => [];
      globalThis.getDetail = async () => ({});
      globalThis.getPlayUrl = async id => {
        const count = Number(await cadence.storage.get('calls')) + 1;
        await cadence.storage.set('calls', String(count));
        return {url:'https://cdn.test/'+id+'.mp4',format:'mp4',headers:{'X-Call':String(count)}};
      };
    ''');
    final first = SharedMediaDescriptor.fromJson(
        {...episode.toJson(), 'repo_url': origin});
    final next = SharedMediaDescriptor.fromJson(
        {...second.toJson(), 'repo_url': origin});
    await local.playResolvedMedia(first, repository: repo);
    await platform.seek(const Duration(minutes: 59));
    await local.prefetchNextEpisode(next);
    expect(local.hasPrefetchedNextEpisode, isTrue);
    await local.playResolvedMedia(next, repository: repo, forSync: true);
    expect(platform.opened.last.httpHeaders, {'X-Call': '2'});
    expect(local.isPlaying, isFalse);
    await platform.seek(const Duration(minutes: 59));
    repo.showNsfw = true;
    await local.prefetchNextEpisode(first);
    expect(local.hasPrefetchedNextEpisode, isTrue);
    repo.showNsfw = false;
    repo.showNsfw = true;
    expect(local.hasPrefetchedNextEpisode, isTrue);
    expect(local.currentStreamAuthorized, isTrue);
    await local.prefetchNextEpisode(first);
    expect(local.hasPrefetchedNextEpisode, isTrue);
    await repo.setPluginEnabled('demo', false, repoUrl: origin);
    expect(local.hasPrefetchedNextEpisode, isFalse);
    await expectLater(local.playResolvedMedia(first, repository: repo),
        throwsA(isA<PluginDisabledError>()));
    expect(platform.opened, hasLength(2));
    await repo.setPluginEnabled('demo', true, repoUrl: origin);
    expect(platform.stops, 1);
    await local.playResolvedMedia(next, repository: repo, forSync: true);
    await platform.seek(const Duration(minutes: 59));
    storage.hold.complete();
    final pending = local.prefetchNextEpisode(first);
    await storage.started.future;
    await repo.setPluginEnabled('demo', false, repoUrl: origin);
    await pending;
    storage.release.complete();
    await pumpEventQueue();
    expect(local.hasPrefetchedNextEpisode, isFalse);
    await repo.setPluginEnabled('demo', true, repoUrl: origin);
    expect(platform.stops, 2);
    await local.playResolvedMedia(next, repository: repo, forSync: true);
    await platform.seek(const Duration(minutes: 59));
    await local.prefetchNextEpisode(first);
    expect(local.hasPrefetchedNextEpisode, isTrue);
    await repo.removeLocalPlugin('demo');
    expect(local.hasPrefetchedNextEpisode, isFalse);
    await expectLater(local.retryCurrentStream(), throwsStateError);
    expect(platform.opened, hasLength(4));
    expect(platform.stops, 3);
  });
}
