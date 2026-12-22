import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../player/local_player_controller.dart';
import '../protocol/ws_models.dart';
import 'clock_sync.dart';
import 'ws_client.dart';

/// Pluggable Synchronization Overlay Controller.
/// - In `SessionMode.solo`: completely dormant (no WebSocket, pure local playback).
/// - Can hot-attach to `SessionMode.duoPrivate` or `SessionMode.partyRoom` at any time
///   (even mid-episode!) and hot-detach back to `SessionMode.solo` without stopping the video.
class SyncSessionController extends ChangeNotifier {
  final LocalPlayerController localPlayer;

  static const int _deadzoneMs = 300;
  static const int _hardSeekThresholdMs = 2000;

  SessionMode mode = SessionMode.solo;
  SpaceCredentials? activeCredentials;

  String spaceName = '';
  bool isRoomLocked = false;
  String controlMode = 'CO_CONTROL'; // CO_CONTROL | HOST_ONLY
  String hostDeviceId = '';
  String timekeeperId = '';
  List<RoomMemberPresence> members = const [];

  BarrierProgress? barrierProgress;
  bool isWaitingRoomReady = false;
  bool isDetached = false;
  String? latestNotice;
  bool _promoteLocalMediaOnSnapshot = false;
  bool _isSoftCatchingUp = false;
  int _latestSeq = 0;

  ClockSync? _clockSync;
  WsClient? _wsClient;
  StreamSubscription? _wsSub;
  Timer? _tickTimer;
  Timer? _scheduledPlayTimer;
  Timer? _noticeClearTimer;

  final _bubbleCtrl = StreamController<FloatingBubbleItem>.broadcast();
  Stream<FloatingBubbleItem> get incomingBubbles => _bubbleCtrl.stream;

  bool get isSolo => mode == SessionMode.solo;
  bool get isDuoPrivate => mode == SessionMode.duoPrivate;
  bool get isPartyRoom => mode == SessionMode.partyRoom;
  String get myDeviceId => activeCredentials?.deviceId ?? 'local';
  String get myNickname => activeCredentials?.nickname ?? '我';
  bool get isHost => !isSolo && myDeviceId == hostDeviceId;
  bool get canControlRoom => isSolo || controlMode == 'CO_CONTROL' || isHost;

  /// Returns the partner's presence in `DUO_PRIVATE` mode, if bound.
  RoomMemberPresence? get duoPartner {
    if (!isDuoPrivate) return null;
    for (final m in members) {
      if (m.deviceId != myDeviceId) return m;
    }
    return null;
  }

  SyncSessionController({required this.localPlayer}) {
    _wireLocalPlayerHooks();
  }

  void _wireLocalPlayerHooks() {
    localPlayer.onUserPlayPause = (playing) {
      if (isSolo || isWaitingRoomReady) return;
      if (!canControlRoom) {
        if (!playing && !isDetached) {
          isDetached = true;
          _wsClient?.send('PEER_STATUS', {'state': 'DETACHED'});
          notifyListeners();
        }
        return;
      }
      _broadcastPlayState(playing ? 'PLAY' : 'PAUSE', isPlaying: playing);
    };

    localPlayer.onUserSeek = (posMs) {
      if (isSolo || isWaitingRoomReady) return;
      if (!canControlRoom) {
        isDetached = true;
        _wsClient?.send('PEER_STATUS', {'state': 'DETACHED'});
        notifyListeners();
        return;
      }
      _broadcastPlayState('SEEK', positionMs: posMs, isPlaying: localPlayer.isPlaying);
    };

    localPlayer.onUserSpeedChange = (speed) {
      if (isSolo || !canControlRoom) return;
      _isSoftCatchingUp = false;
      _broadcastPlayState('SPEED', isPlaying: localPlayer.isPlaying);
    };
  }

  /// Hot-attaches a sync session (`DUO_PRIVATE` or `PARTY_ROOM`).
  /// If [promoteCurrentPlayback] is true and a video is already playing locally in Solo Mode,
  /// the room immediately syncs to the user's current episode & millisecond timestamp!
  void attachSpace(
    SpaceCredentials creds, {
    bool promoteCurrentPlayback = false,
  }) {
    _teardownWsOnly();

    activeCredentials = creds;
    mode = creds.mode;
    spaceName = creds.spaceName;
    isDetached = false;
    isWaitingRoomReady = false;
    _promoteLocalMediaOnSnapshot =
        promoteCurrentPlayback && localPlayer.currentMedia != null;

    final clock = ClockSync();
    final wsUrl = AppConfig.toWebSocketUrl(
      httpBaseUrl: creds.serverBaseUrl,
      spaceId: creds.spaceId,
      deviceId: creds.deviceId,
      token: creds.token,
    );
    final client = WsClient(
      wsUrl: wsUrl,
      spaceId: creds.spaceId,
      deviceId: creds.deviceId,
      clockSync: clock,
    );

    _clockSync = clock;
    _wsClient = client;
    _wsSub = client.messages.listen(_onWsMessage);
    client.connect();

    _tickTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => _sendProgressTick(),
    );
    notifyListeners();
  }

  /// Gracefully leaves the room and falls back to Solo Mode WITHOUT interrupting local video playback!
  void detachToSoloMode() {
    if (isSolo) return;
    _teardownWsOnly();
    mode = SessionMode.solo;
    activeCredentials = null;
    members = const [];
    barrierProgress = null;
    isWaitingRoomReady = false;
    isDetached = false;
    _setNotice('已退出同步房间，继续单人本地播放');
    notifyListeners();
  }

  /// Unified entry to load an episode in whichever mode is active (Solo, Duo, or Party).
  Future<void> loadMedia(SharedMediaDescriptor descriptor) async {
    if (isSolo) {
      await localPlayer.openAndPlaySolo(descriptor);
      return;
    }
    if (!canControlRoom) {
      _setNotice('当前为房主控场模式，仅房主可换片切集');
      return;
    }
    isDetached = false;
    _wsClient?.send('LOAD_MEDIA', descriptor.toJson(), seq: ++_latestSeq);
  }

  void toggleControlMode() {
    if (!isHost || isSolo) return;
    final next = controlMode == 'CO_CONTROL' ? 'HOST_ONLY' : 'CO_CONTROL';
    _wsClient?.send('ROOM_MODE', {'control_mode': next});
  }

  void toggleRoomLock() {
    if (!isHost || !isPartyRoom) return;
    _wsClient?.send('ROOM_LOCK', {'is_locked': !isRoomLocked});
  }

  void forceStartBarrier() {
    _wsClient?.send('FORCE_START', {});
  }

  void resyncToRoom() {
    if (isSolo) return;
    isDetached = false;
    notifyListeners();
    _wsClient?.send('RESYNC_ME', {});
  }

  void sendChatBubble(String text, {String kind = 'TEXT'}) {
    if (isSolo || text.trim().isEmpty) return;
    _wsClient?.send('CHAT_BUBBLE', {'kind': kind, 'content': text.trim()});
  }

  /// Intimate 1-tap nudge designed for Private Duo Spaces (`DUO_PRIVATE`).
  void sendDuoPoke() {
    if (isSolo) return;
    _wsClient?.send('CHAT_BUBBLE', {
      'kind': 'POKE',
      'content': '戳了戳你 ✨',
    });
    _setNotice('已轻轻戳了戳对方 ✨');
  }

  void notifyAppLifecycle({required bool inBackground}) {
    if (isSolo) return;
    if (isDetached && !inBackground) return;
    _wsClient?.send('PEER_STATUS', {
      'state': inBackground ? 'BACKGROUND' : 'ONLINE',
    });
  }

  void _broadcastPlayState(String action, {int? positionMs, required bool isPlaying}) {
    _wsClient?.send(
      'PLAY_STATE',
      {
        'action': action,
        'position_ms': positionMs ?? localPlayer.currentPositionMs,
        'is_playing': isPlaying,
        'speed': localPlayer.baseSpeed,
      },
      seq: ++_latestSeq,
    );
  }

  void _sendProgressTick() {
    final clock = _clockSync;
    if (isSolo || clock == null) return;
    if (!localPlayer.isPlaying || isWaitingRoomReady || isDetached) return;
    _wsClient?.send('PROGRESS_TICK', {
      'position_ms': localPlayer.currentPositionMs,
      'is_playing': true,
      'speed': localPlayer.baseSpeed,
      'client_est_server_ts': clock.estimatedServerNowMs,
    });
  }

  void _setNotice(String msg) {
    latestNotice = msg;
    notifyListeners();
    _noticeClearTimer?.cancel();
    _noticeClearTimer = Timer(const Duration(seconds: 3), () {
      latestNotice = null;
      notifyListeners();
    });
  }

  Future<void> _onWsMessage(WsEnvelope env) async {
    if (env.seq > 0 && env.seq < _latestSeq && env.type == 'PLAY_STATE') {
      return;
    }
    if (env.seq > _latestSeq) {
      _latestSeq = env.seq;
    }

    switch (env.type) {
      case 'ROOM_SNAPSHOT':
        await _handleRoomSnapshot(env.payload);
        break;
      case 'ROSTER_UPDATE':
        _updateRoster(env.payload);
        break;
      case 'ROOM_LOCK':
        isRoomLocked = env.payload['is_locked'] as bool? ?? isRoomLocked;
        _setNotice(isRoomLocked ? '房间已上锁，禁止新成员加入' : '房间已解锁');
        break;
      case 'ROOM_MODE':
        controlMode = env.payload['control_mode'] as String? ?? controlMode;
        hostDeviceId = env.payload['host_device_id'] as String? ?? hostDeviceId;
        timekeeperId = env.payload['timekeeper_id'] as String? ?? timekeeperId;
        _setNotice(controlMode == 'HOST_ONLY' ? '已切换为房主控场' : '已切换为自由协同');
        break;
      case 'LOAD_MEDIA':
        final desc = SharedMediaDescriptor.fromJson(env.payload);
        await _prepareAndReportReady(desc);
        break;
      case 'BARRIER_STATUS':
        barrierProgress = BarrierProgress.fromJson(env.payload);
        notifyListeners();
        break;
      case 'PLAY_AT':
        _handlePlayAt(env.payload);
        break;
      case 'PLAY_STATE':
        if (!isDetached) await _handleRemotePlayState(env.payload);
        break;
      case 'SYNC_TICK':
        if (!isDetached) await _handleAuthoritativeSyncTick(env.payload);
        break;
      case 'CHAT_BUBBLE':
        final content = env.payload['content'] as String? ?? '';
        if (content.isNotEmpty) {
          _bubbleCtrl.add(FloatingBubbleItem(
            id: '${env.serverTs}_${env.senderId}',
            kind: env.payload['kind'] as String? ?? 'TEXT',
            senderNickname: env.payload['sender_nickname'] as String? ?? '伙伴',
            colorHex: env.payload['color_hex'] as String? ?? '#F472B6',
            content: content,
          ));
        }
        break;
      case 'ERROR':
        final msg = env.payload['message'] as String? ?? '';
        if (msg.isNotEmpty) _setNotice(msg);
        break;
    }
  }

  void _updateRoster(Map<String, dynamic> payload) {
    isRoomLocked = payload['is_locked'] as bool? ?? isRoomLocked;
    controlMode = payload['control_mode'] as String? ?? controlMode;
    hostDeviceId = payload['host_device_id'] as String? ?? hostDeviceId;
    timekeeperId = payload['timekeeper_id'] as String? ?? timekeeperId;
    final rawMembers = (payload['members'] as List?) ?? const [];
    members = rawMembers
        .map((e) => RoomMemberPresence.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    notifyListeners();
  }

  Future<void> _handleRoomSnapshot(Map<String, dynamic> payload) async {
    mode = SessionMode.fromSpaceKind(payload['space_kind'] as String?);
    spaceName = payload['space_name'] as String? ?? spaceName;
    _updateRoster(payload);

    // Hot-promote solo playback directly into the room!
    if (_promoteLocalMediaOnSnapshot && localPlayer.currentMedia != null) {
      _promoteLocalMediaOnSnapshot = false;
      final promoted = localPlayer.currentMedia!.copyWith(
        startPositionMs: localPlayer.currentPositionMs,
      );
      await loadMedia(promoted);
      return;
    }

    final mediaJson = payload['media'] as Map<String, dynamic>?;
    if (mediaJson != null) {
      final desc = SharedMediaDescriptor.fromJson(mediaJson);
      final posMs = (payload['position_ms'] as num?)?.toInt() ?? 0;
      final shouldPlay = payload['is_playing'] as bool? ?? false;
      localPlayer.baseSpeed = (payload['speed'] as num?)?.toDouble() ?? 1.0;

      await localPlayer.prepareForSyncBarrier(desc.copyWith(startPositionMs: posMs));
      await localPlayer.runRemoteAction(() async {
        await localPlayer.player.setRate(localPlayer.baseSpeed);
        if (shouldPlay) {
          await localPlayer.player.play();
        }
      });
      if (!shouldPlay && posMs > 0) {
        final sec = (posMs / 1000).round();
        _setNotice('已恢复上次共看进度 (${sec}s)，点击播放即可续看');
      }
    }
  }

  Future<void> _prepareAndReportReady(SharedMediaDescriptor desc) async {
    _scheduledPlayTimer?.cancel();
    isDetached = false;
    isWaitingRoomReady = true;
    barrierProgress = null;
    notifyListeners();

    // Optimization: If we are already on the exact same episode (e.g. hot-upgraded from Solo),
    // skip re-opening the stream and just pause at startPositionMs!
    if (localPlayer.currentMedia?.epId == desc.epId &&
        localPlayer.player.state.duration > Duration.zero) {
      await localPlayer.runRemoteAction(() async {
        await localPlayer.player.seek(Duration(milliseconds: desc.startPositionMs));
        await localPlayer.player.pause();
      });
    } else {
      await localPlayer.prepareForSyncBarrier(desc);
    }

    _wsClient?.send('CLIENT_READY', {
      'ep_id': desc.epId,
      'position_ms': desc.startPositionMs,
    });
  }

  void _handlePlayAt(Map<String, dynamic> payload) {
    final clock = _clockSync;
    if (clock == null) return;
    final targetServerTs = (payload['target_server_ts'] as num).toInt();
    final posMs = (payload['position_ms'] as num).toInt();
    localPlayer.baseSpeed = (payload['speed'] as num?)?.toDouble() ?? 1.0;

    final waitMs = (targetServerTs - clock.estimatedServerNowMs).clamp(0, 3000);
    _scheduledPlayTimer?.cancel();
    _scheduledPlayTimer = Timer(Duration(milliseconds: waitMs), () async {
      isWaitingRoomReady = false;
      isDetached = false;
      barrierProgress = null;
      notifyListeners();
      await localPlayer.runRemoteAction(() async {
        await localPlayer.player.seek(Duration(milliseconds: posMs));
        await localPlayer.player.setRate(localPlayer.baseSpeed);
        await localPlayer.player.play();
      });
    });
  }

  Future<void> _handleRemotePlayState(Map<String, dynamic> payload) async {
    final action = payload['action'] as String? ?? '';
    final actor = payload['actor_nickname'] as String? ?? '';
    final posMs = (payload['position_ms'] as num).toInt();
    final isPlaying = payload['is_playing'] as bool;
    final speed = (payload['speed'] as num?)?.toDouble() ?? localPlayer.baseSpeed;
    localPlayer.baseSpeed = speed;
    _isSoftCatchingUp = false;

    if (actor.isNotEmpty) {
      final label = switch (action) {
        'PAUSE' => '$actor 暂停了播放',
        'PLAY' => '$actor 继续播放',
        'SEEK' => '$actor 调整了进度',
        'SPEED' => '$actor 切换倍速至 ${speed}x',
        _ => '',
      };
      if (label.isNotEmpty) _setNotice(label);
    }

    await localPlayer.runRemoteAction(() async {
      final diff = (localPlayer.currentPositionMs - posMs).abs();
      if (diff > _deadzoneMs) {
        await localPlayer.player.seek(Duration(milliseconds: posMs));
      }
      await localPlayer.player.setRate(localPlayer.baseSpeed);
      if (isPlaying && !localPlayer.isPlaying) {
        await localPlayer.player.play();
      } else if (!isPlaying && localPlayer.isPlaying) {
        await localPlayer.player.pause();
      }
    });
  }

  Future<void> _handleAuthoritativeSyncTick(Map<String, dynamic> payload) async {
    final clock = _clockSync;
    if (clock == null || !localPlayer.isPlaying || isWaitingRoomReady || isDetached) {
      return;
    }
    final anchorPos = (payload['position_ms'] as num).toInt();
    final anchorTs = (payload['anchor_server_ts'] as num).toInt();
    final tk = payload['timekeeper_id'] as String? ?? '';
    if (tk == myDeviceId) return;

    final transitMs = (clock.estimatedServerNowMs - anchorTs).clamp(0, 2500);
    final targetPos = anchorPos + (transitMs * localPlayer.baseSpeed).round();
    final deltaMs = targetPos - localPlayer.currentPositionMs;

    if (deltaMs.abs() <= _deadzoneMs) {
      if (_isSoftCatchingUp) {
        _isSoftCatchingUp = false;
        await localPlayer.runRemoteAction(
          () => localPlayer.player.setRate(localPlayer.baseSpeed),
        );
      }
      return;
    }

    if (deltaMs.abs() > _hardSeekThresholdMs) {
      _isSoftCatchingUp = false;
      await localPlayer.runRemoteAction(() async {
        await localPlayer.player.seek(Duration(milliseconds: targetPos));
        await localPlayer.player.setRate(localPlayer.baseSpeed);
      });
      return;
    }

    _isSoftCatchingUp = true;
    final catchUpRate =
        deltaMs > 0 ? localPlayer.baseSpeed * 1.05 : localPlayer.baseSpeed * 0.95;
    await localPlayer.runRemoteAction(
      () => localPlayer.player.setRate(catchUpRate),
    );
  }

  void _teardownWsOnly() {
    _scheduledPlayTimer?.cancel();
    _tickTimer?.cancel();
    _wsSub?.cancel();
    _wsClient?.dispose();
    _wsClient = null;
    _clockSync = null;
  }

  @override
  void dispose() {
    _noticeClearTimer?.cancel();
    _teardownWsOnly();
    _bubbleCtrl.close();
    super.dispose();
  }
}
