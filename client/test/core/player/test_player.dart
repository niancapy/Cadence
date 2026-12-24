import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:media_kit/media_kit.dart';

const episode = SharedMediaDescriptor(
  pluginId: 'demo',
  repoUrl: 'https://example.org/index.json',
  mediaId: 'series',
  lineIndex: 1,
  epId: 'ep1',
  title: '示例',
  episodeTitle: '第一集',
);

const source = PlayStreamSource(
  url: 'file:///videos/episode.mp4',
  format: 'mp4',
  headers: {'Referer': 'https://example.org/', 'X-Custom': 'One Two'},
);

class TestPlayer extends PlatformPlayer {
  TestPlayer() : super(configuration: const PlayerConfiguration());

  final opened = <Media>[];
  int stops = 0;
  bool hasDuration = true;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add(playable as Media);
    state = PlayerState(
      playing: play,
      volume: state.volume,
      duration: hasDuration ? const Duration(hours: 1) : Duration.zero,
    );
    playingController.add(play);
  }

  @override
  Future<void> stop() async {
    stops++;
    state = PlayerState(volume: state.volume, rate: state.rate);
    playingController.add(false);
  }

  @override
  Future<void> seek(Duration duration) async {
    state = state.copyWith(position: duration);
  }

  @override
  Future<void> setVolume(double volume) async {
    state = state.copyWith(volume: volume);
  }

  @override
  Future<void> setRate(double rate) async {
    state = state.copyWith(rate: rate);
  }

  @override
  Future<void> play() async {
    state = state.copyWith(playing: true);
    playingController.add(true);
  }

  @override
  Future<void> pause() async {
    state = state.copyWith(playing: false);
    playingController.add(false);
  }
}
