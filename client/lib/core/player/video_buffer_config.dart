import 'package:flutter/foundation.dart';

enum VideoBufferProfile {
  low,
  standard,
  high;

  String get label => switch (this) {
        VideoBufferProfile.low => '省流',
        VideoBufferProfile.standard => '均衡',
        VideoBufferProfile.high => '流畅',
      };

  String get storageValue => name;

  static VideoBufferProfile fromStorageValue(Object? raw) => switch (raw) {
        'low' => VideoBufferProfile.low,
        'high' => VideoBufferProfile.high,
        _ => VideoBufferProfile.standard,
      };
}

class VideoBufferConfig {
  final int forwardMiB;
  final int backMiB;
  final int cacheSeconds;
  final int readaheadSeconds;
  final int hysteresisSeconds;

  const VideoBufferConfig._(this.forwardMiB, this.backMiB, this.cacheSeconds,
      this.readaheadSeconds, this.hysteresisSeconds);

  factory VideoBufferConfig(
      VideoBufferProfile profile, TargetPlatform platform) {
    final mobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    return switch ((mobile, profile)) {
      (true, VideoBufferProfile.low) =>
        const VideoBufferConfig._(16, 8, 15, 8, 10),
      (true, VideoBufferProfile.standard) =>
        const VideoBufferConfig._(32, 16, 30, 15, 20),
      (true, VideoBufferProfile.high) =>
        const VideoBufferConfig._(64, 24, 60, 30, 40),
      (false, VideoBufferProfile.low) =>
        const VideoBufferConfig._(24, 12, 20, 10, 13),
      (false, VideoBufferProfile.standard) =>
        const VideoBufferConfig._(64, 32, 45, 20, 30),
      (false, VideoBufferProfile.high) =>
        const VideoBufferConfig._(128, 48, 90, 40, 60),
    };
  }

  int get bufferSize => forwardMiB << 20;

  Map<String, String> properties({required bool suspended}) => {
        'cache-on-disk': 'no',
        'cache': 'yes',
        'demuxer-donate-buffer': 'yes',
        'force-seekable': 'yes',
        'network-timeout': '15',
        'stream-lavf-o':
            'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,reconnect_on_network_error=1',
        'demuxer-max-bytes': bufferSize.toString(),
        'demuxer-max-back-bytes': (backMiB << 20).toString(),
        'cache-secs': suspended ? '0' : cacheSeconds.toString(),
        'demuxer-readahead-secs': suspended ? '0' : readaheadSeconds.toString(),
        'demuxer-hysteresis-secs': hysteresisSeconds.toString(),
      };
}
