import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugin/plugin_models.dart';
import '../protocol/ws_models.dart';

typedef ResolveStreamCallback = Future<PlayStreamSource> Function(
  SharedMediaDescriptor descriptor,
);

/// Local-First playback foundation (`SessionMode.solo` works 100% standalone without any server).
/// Exposes user-driven event hooks so `SyncSessionController` can optionally attach/detach at runtime
/// without ever recreating the underlying `media_kit` `Player`!
class LocalPlayerController extends ChangeNotifier {
  final Player player;
  final ResolveStreamCallback resolveStream;

  static const Duration _guardCooldown = Duration(milliseconds: 350);
  static const String _localHistoryKey = 'cadence_solo_last_media';

  SharedMediaDescriptor? currentMedia;
  double baseSpeed = 1.0;

  bool _isRemoteCommand = false;
  DateTime _remoteGuardUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Optional callback wired when a sync session (`DUO_PRIVATE` or `PARTY_ROOM`) is attached.
  void Function(bool isPlaying)? onUserPlayPause;
  void Function(int positionMs)? onUserSeek;
  void Function(double speed)? onUserSpeedChange;

  StreamSubscription? _playingSub;
  Timer? _historySaveTimer;

  LocalPlayerController({
    required this.player,
    required this.resolveStream,
  }) {
    _playingSub = player.stream.playing.listen((playing) {
      if (inRemoteGuard) return;
      onUserPlayPause?.call(playing);
      _persistLocalProgress();
    });

    // Periodically save local watch progress every 8s for offline solo resume
    _historySaveTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _persistLocalProgress(),
    );
  }

  bool get inRemoteGuard =>
      _isRemoteCommand || DateTime.now().isBefore(_remoteGuardUntil);

  int get currentPositionMs => player.state.position.inMilliseconds;
  bool get isPlaying => player.state.playing;

  /// Executes an operation driven by remote WebSocket signaling without firing local user callbacks.
  Future<void> runRemoteAction(Future<void> Function() action) async {
    _isRemoteCommand = true;
    _remoteGuardUntil = DateTime.now().add(_guardCooldown);
    try {
      await action();
    } finally {
      _isRemoteCommand = false;
      _remoteGuardUntil = DateTime.now().add(_guardCooldown);
    }
  }

  /// Pure standalone media open & play (used directly in Solo Mode).
  Future<void> openAndPlaySolo(SharedMediaDescriptor descriptor) async {
    currentMedia = descriptor;
    notifyListeners();

    final source = await resolveStream(descriptor);
    await runRemoteAction(() async {
      await player.open(
        Media(source.url, httpHeaders: source.headers),
        play: false,
      );
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 15), onTimeout: () => Duration.zero);
      if (descriptor.startPositionMs > 0) {
        await player.seek(Duration(milliseconds: descriptor.startPositionMs));
      }
      await player.setRate(baseSpeed);
      await player.play();
    });
    await _persistLocalProgress();
  }

  /// Prepares stream and pauses at startPositionMs (used by Sync Ready Barrier).
  Future<void> prepareForSyncBarrier(SharedMediaDescriptor descriptor) async {
    currentMedia = descriptor;
    notifyListeners();

    final source = await resolveStream(descriptor);
    await runRemoteAction(() async {
      await player.open(
        Media(source.url, httpHeaders: source.headers),
        play: false,
      );
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 15), onTimeout: () => Duration.zero);
      if (descriptor.startPositionMs > 0) {
        await player.seek(Duration(milliseconds: descriptor.startPositionMs));
      }
      await player.pause();
    });
  }

  Future<void> seekByUser(Duration target) async {
    await runRemoteAction(() => player.seek(target));
    onUserSeek?.call(target.inMilliseconds);
    await _persistLocalProgress();
  }

  Future<void> setSpeedByUser(double speed) async {
    baseSpeed = speed;
    await runRemoteAction(() => player.setRate(speed));
    onUserSpeedChange?.call(speed);
  }

  Future<SharedMediaDescriptor?> loadSavedSoloProgress() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_localHistoryKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return SharedMediaDescriptor.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _persistLocalProgress() async {
    final media = currentMedia;
    if (media == null) return;
    final pos = currentPositionMs;
    if (pos <= 0) return;
    final prefs = await SharedPreferences.getInstance();
    final updated = media.copyWith(startPositionMs: pos);
    await prefs.setString(_localHistoryKey, jsonEncode(updated.toJson()));
  }

  @override
  void dispose() {
    _historySaveTimer?.cancel();
    _playingSub?.cancel();
    super.dispose();
  }
}
