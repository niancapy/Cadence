import 'dart:async';

import 'package:flutter/foundation.dart';

import '../player/local_player_controller.dart';
import '../protocol/ws_models.dart';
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

  final WsClient Function(SpaceCredentials) createClient;
  int _generation = 0;
  bool _preparing = false;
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

  SyncSessionController({
    required this.localPlayer,
    this.createClient = WsClient.forSpace,
  }) {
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
      _broadcastPlayState('SEEK',
          positionMs: posMs, isPlaying: localPlayer.isPlaying);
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
    _promoteLocalMediaOnSnapshot =
        promoteCurrentPlayback && localPlayer.currentMedia != null;

    final client = createClient(creds);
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
    _setNotice('已退出同步房间，继续单人本地播放');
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

  void _broadcastPlayState(String action,
      {int? positionMs, required bool isPlaying}) {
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
    final clock = _wsClient?.clockSync;
    if (clock == null ||
        timekeeperId != myDeviceId ||
        localPlayer.inRemoteGuard) {
      return;
    }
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
    if (env.spaceId.isNotEmpty && env.spaceId != activeCredentials?.spaceId) {
      return;
    }
    if (env.type == 'ROOM_SNAPSHOT') {
      _resetPlaybackSync();
      _latestSeq = 0;
    }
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
        if (!_preparing && !isDetached) _handlePlayAt(env.payload);
        break;
      case 'PLAY_STATE':
        if (!_preparing && !isDetached) {
          await _handleRemotePlayState(env.payload);
        }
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
        .map((e) =>
            RoomMemberPresence.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    notifyListeners();
  }

  Future<void> _handleRoomSnapshot(Map<String, dynamic> payload) async {
    mode = SessionMode.fromSpaceKind(payload['space_kind'] as String?);
    spaceName = payload['space_name'] as String? ?? spaceName;
    _updateRoster(payload);

    // Hot-promote solo playback directly into the room!
    final promote = _promoteLocalMediaOnSnapshot;
    _promoteLocalMediaOnSnapshot = false;
    if (promote && canControlRoom && localPlayer.currentMedia != null) {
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
      localPlayer.baseSpeed = (payload['speed'] as num?)?.toDouble() ?? 1.0;
      final barrier =
          payload['is_playing'] == true || payload['is_buffering'] == true;
      await _prepareAndReportReady(
        desc.copyWith(startPositionMs: posMs),
        barrier: barrier,
      );
    }
  }

  Future<void> _prepareAndReportReady(SharedMediaDescriptor desc,
      {bool barrier = true}) async {
    final generation = ++_generation;
    _scheduledPlayTimer?.cancel();
    isDetached = false;
    _preparing = true;
    isWaitingRoomReady = true;
    barrierProgress = null;
    notifyListeners();

    try {
      await localPlayer.prepareForSyncBarrier(desc);
    } on Exception catch (error) {
      if (generation != _generation) return;
      isWaitingRoomReady = false;
      isDetached = true;
      _wsClient?.send('PEER_STATUS', {'state': 'DETACHED'});
      _setNotice(error is TimeoutException
          ? '媒体准备超时，请重试'
          : '媒体准备失败（${error.runtimeType}），请重试');
      return;
    } finally {
      if (generation == _generation) _preparing = false;
    }
    if (generation != _generation) return;
    _isSoftCatchingUp = false;
    if (!barrier) {
      isWaitingRoomReady = false;
      if (desc.startPositionMs > 0) {
        _setNotice(
            '已恢复上次共看进度 (${(desc.startPositionMs / 1000).round()}s)，点击播放即可续看');
      } else {
        notifyListeners();
      }
      return;
    }
    _wsClient?.send('CLIENT_READY', {
      'ep_id': desc.epId,
      'position_ms': desc.startPositionMs,
    });
  }

  void _handlePlayAt(Map<String, dynamic> payload) {
    final clock = _wsClient?.clockSync;
    if (clock == null) return;
    final targetServerTs = (payload['target_server_ts'] as num).toInt();
    final posMs = (payload['position_ms'] as num).toInt();
    localPlayer.baseSpeed = (payload['speed'] as num?)?.toDouble() ?? 1.0;

    final generation = _generation;
    final waitMs = (targetServerTs - clock.estimatedServerNowMs).clamp(0, 3000);
    _scheduledPlayTimer?.cancel();
    _scheduledPlayTimer = Timer(Duration(milliseconds: waitMs), () async {
      if (generation != _generation || isDetached) return;
      isWaitingRoomReady = false;
      _isSoftCatchingUp = false;
      barrierProgress = null;
      notifyListeners();
      await localPlayer.runRemoteAction(() async {
        await localPlayer.player.seek(Duration(milliseconds: posMs));
        if (generation != _generation) return;
        await localPlayer.player.setRate(localPlayer.baseSpeed);
        if (generation != _generation) return;
        await localPlayer.player.play();
      });
    });
  }

  Future<void> _handleRemotePlayState(Map<String, dynamic> payload) async {
    _scheduledPlayTimer?.cancel();
    final generation = _generation;
    final action = payload['action'] as String? ?? '';
    final actor = payload['actor_nickname'] as String? ?? '';
    final posMs = (payload['position_ms'] as num).toInt();
    final isPlaying = payload['is_playing'] as bool;
    final speed =
        (payload['speed'] as num?)?.toDouble() ?? localPlayer.baseSpeed;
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
      if (diff >= _deadzoneMs) {
        await localPlayer.player.seek(Duration(milliseconds: posMs));
      }
      if (generation != _generation) return;
      await localPlayer.player.setRate(localPlayer.baseSpeed);
      if (generation != _generation) return;
      if (isPlaying && !localPlayer.isPlaying) {
        await localPlayer.player.play();
      } else if (!isPlaying && localPlayer.isPlaying) {
        await localPlayer.player.pause();
      }
    });
  }

  Future<void> _handleAuthoritativeSyncTick(
      Map<String, dynamic> payload) async {
    final clock = _wsClient?.clockSync;
    if (clock == null ||
        !localPlayer.isPlaying ||
        isWaitingRoomReady ||
        isDetached) {
      return;
    }
    final anchorPos = (payload['position_ms'] as num).toInt();
    final anchorTs = (payload['anchor_server_ts'] as num).toInt();
    final tk = payload['timekeeper_id'] as String? ?? '';
    if (tk == myDeviceId) return;

    final generation = _generation;
    final speed =
        (payload['speed'] as num?)?.toDouble() ?? localPlayer.baseSpeed;
    final speedChanged = speed != localPlayer.baseSpeed;
    localPlayer.baseSpeed = speed;
    final transitMs = (clock.estimatedServerNowMs - anchorTs).clamp(0, 2500);
    final targetPos = anchorPos + (transitMs * localPlayer.baseSpeed).round();
    final deltaMs = targetPos - localPlayer.currentPositionMs;

    if (deltaMs.abs() < _deadzoneMs) {
      if (_isSoftCatchingUp || speedChanged) {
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
        if (generation != _generation) return;
        await localPlayer.player.setRate(localPlayer.baseSpeed);
      });
      return;
    }

    _isSoftCatchingUp = true;
    final catchUpRate = deltaMs > 0
        ? localPlayer.baseSpeed * 1.05
        : localPlayer.baseSpeed * 0.95;
    await localPlayer.runRemoteAction(
      () => localPlayer.player.setRate(catchUpRate),
    );
  }

  void _resetPlaybackSync() {
    _scheduledPlayTimer?.cancel();
    if (_preparing) localPlayer.cancelPendingOpen();
    _generation++;
    _preparing = false;
    if (_isSoftCatchingUp) {
      unawaited(localPlayer.runRemoteAction(
          () => localPlayer.player.setRate(localPlayer.baseSpeed)));
    }
    _isSoftCatchingUp = false;
    barrierProgress = null;
    isWaitingRoomReady = isDetached = false;
  }

  void _teardownWsOnly() {
    _tickTimer?.cancel();
    _wsSub?.cancel();
    _wsClient?.dispose();
    _wsClient = null;
    _resetPlaybackSync();
    _latestSeq = 0;
    _noticeClearTimer?.cancel();
    latestNotice = null;
    spaceName = '';
    hostDeviceId = timekeeperId = '';
    members = const [];
    controlMode = 'CO_CONTROL';
    isRoomLocked = false;
    _promoteLocalMediaOnSnapshot = false;
  }

  @override
  void dispose() {
    localPlayer.onUserPlayPause = null;
    localPlayer.onUserSeek = null;
    localPlayer.onUserSpeedChange = null;
    _teardownWsOnly();
    _bubbleCtrl.close();
    super.dispose();
  }
}
