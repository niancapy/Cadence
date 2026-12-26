import 'dart:async';

import 'package:flutter/foundation.dart';

import '../comic/comic_models.dart';
import '../comic/local_comic_controller.dart';
import '../player/local_player_controller.dart';
import '../plugin/plugin_repository_service.dart';
import '../protocol/ws_models.dart';
import 'comic_protocol.dart';
import 'space_credentials_store.dart';
import 'ws_client.dart';

part 'comic_sync_controller.dart';

enum MediaFailure { repositoryNotSubscribed, resolutionFailed, timeout }

enum ActiveRoomMediaKind { none, video, comic }

/// Pluggable Synchronization Overlay Controller.
/// - In `SessionMode.solo`: completely dormant (no WebSocket, pure local playback).
/// - Can hot-attach to `SessionMode.duoPrivate` or `SessionMode.partyRoom` at any time
///   (even mid-episode!) and hot-detach back to `SessionMode.solo` without stopping the video.
class SyncSessionController extends ChangeNotifier {
  final LocalPlayerController localPlayer;
  final LocalComicController? localComic;
  late final ComicSyncController comic = ComicSyncController._(this);
  void _comicChanged() => notifyListeners();
  final PluginRepositoryService? pluginRepository;
  final LegacyVideoCatalog? videoCatalog;
  final SpaceCredentialsStore? credentialsStore;

  ({MediaFailure code, SharedMediaDescriptor media, Type cause})? mediaError;
  Type? credentialsSaveError;

  static const int _deadzoneMs = 300;
  static const int _largeDriftMs = 2000;

  SessionMode mode = SessionMode.solo;
  SpaceCredentials? activeCredentials;
  bool hasRoomSnapshot = false;

  String spaceName = '';
  String get roomName => spaceName;
  String _roomDescription = '';
  String get roomDescription => _roomDescription;
  bool isRoomLocked = false;
  String controlMode = 'CO_CONTROL'; // CO_CONTROL | HOST_ONLY
  String hostDeviceId = '';
  String get ownerId => hostDeviceId;
  String _presenterId = '';
  String get presenterId => _presenterId;
  String _presenterNickname = '';
  int? _maxMembers;
  String _pauseReason = '';
  String get pauseReason => _pauseReason;
  String timekeeperId = '';
  List<RoomMemberPresence> members = const [];

  BarrierProgress? barrierProgress;
  bool isWaitingRoomReady = false;
  bool isDetached = false;
  String? latestNotice;
  bool _promoteLocalMediaOnSnapshot = false;
  double _correction = 1;
  Timer? _stall;
  Timer? _grace;
  Timer? _behind;
  bool _reportedBuffering = false;
  bool _soughtDuringStall = false;
  int _latestSeq = 0;
  int _clientSeq = 0;
  int? _videoSeq;

  final WsClient Function(SpaceCredentials) createClient;
  int _generation = 0;
  bool _preparing = false;
  bool _rejoiningVideo = false;
  ({SharedMediaDescriptor media, int? seq})? _pendingVideoStart;
  int? _lastPlayAtSeq;
  bool _awaitingVideoResync = false;
  bool _resumeVideoOnForeground = false;
  bool get awaitingVideoResync =>
      _awaitingVideoResync || _scheduledPlayTimer?.isActive == true;
  SharedMediaDescriptor? _roomMedia;
  SharedMediaDescriptor? get roomMedia => _roomMedia;
  ActiveRoomMediaKind get activeMediaKind {
    if (comic.active) return ActiveRoomMediaKind.comic;
    return roomMedia == null
        ? ActiveRoomMediaKind.none
        : ActiveRoomMediaKind.video;
  }

  WsClient? _wsClient;
  StreamSubscription? _wsSub;
  Timer? _tickTimer;
  Timer? _scheduledPlayTimer;
  Timer? _noticeClearTimer;

  final _bubbleCtrl = StreamController<FloatingBubbleItem>.broadcast();
  Stream<FloatingBubbleItem> get incomingBubbles => _bubbleCtrl.stream;
  final _duoReactionCtrl = StreamController<DuoReactionEvent>.broadcast();
  Stream<DuoReactionEvent> get incomingDuoReactions => _duoReactionCtrl.stream;

  bool get isSolo => mode == SessionMode.solo;
  bool get isDuoPrivate => mode == SessionMode.duoPrivate;
  bool get isPartyRoom => mode == SessionMode.partyRoom;
  String get myDeviceId => activeCredentials?.deviceId ?? 'local';
  String get myNickname => activeCredentials?.nickname ?? '我';
  bool get isOwner => !isSolo && myDeviceId == ownerId;
  bool get isHost => isOwner;
  bool get isPresenter =>
      isPartyRoom && presenterId.isNotEmpty && myDeviceId == presenterId;
  bool get canManageRoom => isOwner;
  bool get canControlRoom =>
      isSolo || controlMode == 'CO_CONTROL' || isOwner || isPresenter;
  bool get canTransferPresenter => isPartyRoom && (isOwner || isPresenter);
  RoomMemberPresence? get presenterMember =>
      members.where((m) => m.deviceId == presenterId).firstOrNull;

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
    this.localComic,
    this.createClient = WsClient.forSpace,
    this.pluginRepository,
    this.videoCatalog,
    this.credentialsStore,
  }) {
    _wireLocalPlayerHooks();
    localPlayer.addListener(_bufferChanged);
  }

  bool get _activeVideo =>
      !isSolo &&
      _roomMedia != null &&
      !comic._blocksVideo &&
      !isWaitingRoomReady &&
      !isDetached &&
      !comic._background;

  void _bufferChanged() {
    if (!_activeVideo) return;
    if (localPlayer.isBuffering && localPlayer.isPlaying) {
      _stall ??= Timer(const Duration(milliseconds: 1200), () {
        if (!_activeVideo ||
            !localPlayer.isBuffering ||
            !localPlayer.isPlaying) {
          return;
        }
        _reportedBuffering = true;
        _wsClient?.send('PEER_STATUS', {'state': 'BUFFERING'});
      });
    } else if (_stall != null && !localPlayer.isBuffering) {
      _stall?.cancel();
      _stall = null;
      _soughtDuringStall = false;
      _grace?.cancel();
      _grace = Timer(const Duration(milliseconds: 1500), () => _grace = null);
      if (_reportedBuffering) {
        _reportedBuffering = false;
        _wsClient?.send('PEER_STATUS', {'state': 'ONLINE'});
      }
    } else if (!_reportedBuffering) {
      _stall?.cancel();
      _stall = null;
    }
  }

  void _resetStall() {
    _stall?.cancel();
    _stall = null;
    _grace?.cancel();
    _grace = null;
    _reportedBuffering = _soughtDuringStall = false;
  }

  void _resetCorrection() {
    _behind?.cancel();
    _behind = null;
    _correction = 1;
  }

  void _wireLocalPlayerHooks() {
    localPlayer.onStreamRevoked = (media) {
      final current = _roomMedia;
      // During preparation the load itself reports failure for its generation.
      if (_preparing ||
          isDetached ||
          current == null ||
          !current.sameEpisode(media)) {
        return;
      }
      _reportMediaFailure(current, StateError('Video source changed'));
    };

    localPlayer.onUserPlayPause = (playing) {
      if (_roomMedia == null || comic._blocksVideo || isWaitingRoomReady) {
        return;
      }
      _cancelVideoResync();
      if (!canControlRoom) {
        if (!playing && !isDetached) {
          _resetStall();
          isDetached = true;
          _wsClient?.send('PEER_STATUS', {'state': 'DETACHED'});
          notifyListeners();
        }
        return;
      }
      _broadcastPlayState(playing ? 'PLAY' : 'PAUSE', isPlaying: playing);
    };

    localPlayer.onUserSeek = (posMs) {
      if (_roomMedia == null || comic._blocksVideo || isWaitingRoomReady) {
        return;
      }
      _cancelVideoResync();
      if (!canControlRoom) {
        _resetStall();
        isDetached = true;
        _wsClient?.send('PEER_STATUS', {'state': 'DETACHED'});
        notifyListeners();
        return;
      }
      _broadcastPlayState('SEEK',
          positionMs: posMs, isPlaying: localPlayer.isPlaying);
    };

    localPlayer.onUserSpeedChange = (speed) {
      if (_roomMedia == null ||
          comic._blocksVideo ||
          isWaitingRoomReady ||
          !canControlRoom) {
        return;
      }
      _awaitingVideoResync = false;
      _resetCorrection();
      _broadcastPlayState('SPEED', isPlaying: localPlayer.isPlaying);
    };
  }

  /// Hot-attaches a sync session (`DUO_PRIVATE` or `PARTY_ROOM`).
  /// If [promoteCurrentPlayback] is true and a video is already playing locally in Solo Mode,
  /// the room immediately syncs to the user's current episode & millisecond timestamp!
  void attachSpace(
    SpaceCredentials creds, {
    bool promoteCurrentPlayback = false,
    bool promoteCurrentComic = false,
  }) {
    _teardownWsOnly();

    activeCredentials = creds;
    mode = creds.mode;
    localPlayer.syncActive = true;
    controlMode = creds.controlMode;
    spaceName = creds.spaceName;
    _roomDescription = creds.description;
    hostDeviceId = creds.ownerId;
    unawaited(_saveSpace(attaching: true));
    _promoteLocalMediaOnSnapshot = !promoteCurrentComic &&
        promoteCurrentPlayback &&
        localPlayer.currentMedia != null;
    comic._invite = promoteCurrentComic;

    final client = createClient(creds);
    _wsClient = client;
    client.onDisconnect = () {
      _resetStall();
      localPlayer.clearPrefetch();
      comic._disconnect();
    };
    _wsSub = client.messages.listen(_onWsMessage);
    client.connect();

    _tickTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => _sendProgressTick(),
    );
    notifyListeners();
  }

  Future<bool> reconnectLatestDuo({String? serverBaseUrl}) async {
    final generation = _generation;
    final saved =
        await credentialsStore?.loadLatestDuo(serverBaseUrl: serverBaseUrl);
    if (saved == null || generation != _generation) return false;
    attachSpace(saved.credentials);
    return true;
  }

  Future<bool> reconnectSpace(
      {required String serverBaseUrl, required String spaceId}) async {
    final generation = _generation;
    final saved = await credentialsStore?.load(
        serverBaseUrl: serverBaseUrl, spaceId: spaceId);
    if (saved == null || generation != _generation) return false;
    attachSpace(saved.credentials);
    return true;
  }

  Future<void> _saveSpace(
      {bool attaching = false,
      SharedMediaDescriptor? media,
      ComicMedia? lastComic,
      bool clearLastMedia = false}) async {
    final store = credentialsStore;
    if (store == null) return;
    final credentials = activeCredentials!;
    try {
      if (attaching) {
        await store.save(credentials);
      } else {
        await store.updateMetadata(
            serverBaseUrl: credentials.serverBaseUrl,
            spaceId: credentials.spaceId,
            spaceName: spaceName,
            description: roomDescription,
            controlMode: controlMode,
            ownerId: ownerId,
            presenterId: presenterId,
            presenterNickname: _presenterNickname,
            isLocked: isRoomLocked,
            memberCount: members.isEmpty ? null : members.length,
            maxMembers: _maxMembers,
            onlineCount: members.where((m) => m.isOnline).length,
            lastMedia: media,
            lastComic: lastComic,
            clearLastMedia: clearLastMedia);
      }
      if (_wsClient != null &&
          activeCredentials == credentials &&
          credentialsSaveError != null) {
        credentialsSaveError = null;
        notifyListeners();
      }
    } on Exception catch (error) {
      _reportSaveFailure(credentials, error);
    } on StateError catch (error) {
      _reportSaveFailure(credentials, error);
    }
  }

  void _reportSaveFailure(SpaceCredentials credentials, Object error) {
    if (_wsClient == null || activeCredentials != credentials) return;
    credentialsSaveError = error.runtimeType;
    _setNotice('空间凭证保存失败，请在退出前重试保存');
  }

  /// Gracefully leaves the room and falls back to Solo Mode WITHOUT interrupting local video playback!
  void detachToSoloMode({bool silent = false}) {
    if (isSolo) return;
    _teardownWsOnly();
    mode = SessionMode.solo;
    activeCredentials = null;
    if (silent) {
      notifyListeners();
    } else {
      _setNotice('已退出同步房间，继续单人本地播放');
    }
  }

  Future<void> switchToVideo(SharedMediaDescriptor descriptor) =>
      loadMedia(descriptor);

  Future<void> switchToComic(ComicMedia next) =>
      comic.loadMedia(next, inRoomSwitch: !isSolo);

  /// Unified entry to load an episode in whichever mode is active (Solo, Duo, or Party).
  Future<void> loadMedia(
    SharedMediaDescriptor descriptor, {
    bool allowAutoResume = true,
  }) async {
    if (isSolo) {
      final repository = pluginRepository;
      if (repository == null) {
        await localPlayer.openAndPlaySolo(
          descriptor,
          allowAutoResume: allowAutoResume,
        );
      } else {
        await localPlayer.playResolvedMedia(
          descriptor,
          repository: repository,
          allowAutoResume: allowAutoResume,
        );
      }
      return;
    }
    if (!canControlRoom) {
      _setNotice('主持人模式下仅房主或主持人可换片切集');
      return;
    }
    if (!descriptor.hasLogicalIds ||
        unsafeRoomText.hasMatch(descriptor.title) ||
        unsafeRoomText.hasMatch(descriptor.episodeTitle)) {
      _setNotice('媒体标识无效，请重新选集后分享');
      return;
    }
    final repository = pluginRepository;
    bool Function()? canEmitMedia;
    final generation = _generation;
    if (repository != null) {
      try {
        canEmitMedia = await repository.checkPlaybackAuthorization(
          descriptor,
          videoCatalog: videoCatalog,
        );
      } on StateError {
        if (generation == _generation) _setNotice('视频源不可用，请检查订阅或启用该扩展');
        return;
      } on Exception {
        if (generation == _generation) _setNotice('视频源授权检查失败，请重试');
        return;
      }
      if (generation != _generation) return;
      if (!canControlRoom) {
        _setNotice('控场权限已变化，仅房主或主持人可换片切集');
        return;
      }
    }
    final previousPauseReason = _pauseReason;
    _clearOfflinePause();
    if (generation != _generation) return;
    if (canEmitMedia != null && !canEmitMedia()) {
      _pauseReason = previousPauseReason;
      _setNotice('视频源不可用，请检查订阅或启用该扩展');
      return;
    }
    localPlayer.cancelPendingRetry();
    // The matching slot is consumed only when the server echoes LOAD_MEDIA.
    localPlayer.clearPrefetch(keep: descriptor);
    _wsClient?.send('LOAD_MEDIA', descriptor.toJson(), seq: ++_clientSeq);
  }

  void toggleControlMode() {
    if (!isHost || !isPartyRoom) return;
    final next = controlMode == 'CO_CONTROL' ? 'HOST_ONLY' : 'CO_CONTROL';
    _wsClient?.send('ROOM_MODE', {'control_mode': next});
  }

  void toggleRoomLock() {
    if (!isHost || !isPartyRoom) return;
    _wsClient?.send('ROOM_LOCK', {'is_locked': !isRoomLocked});
  }

  void forceStartBarrier() {
    if (comic._blocksVideo || !canControlRoom) return;
    _wsClient
        ?.send('FORCE_START', {if (_videoSeq != null) 'media_seq': _videoSeq});
  }

  void updateRoomSettings(
      {String? spaceName,
      String? name,
      String? description,
      String? controlMode}) {
    if (!canManageRoom) return;
    final title = name ?? spaceName;
    final settings = <String, dynamic>{};
    if (title != null) {
      final text = roomText(title, 40);
      if (text == null || text.isEmpty) {
        return _setNotice('房间名需为 1 到 40 个纯文本字符');
      }
      settings['space_name'] = text;
    }
    if (description != null) {
      final text = roomText(description, 160);
      if (text == null) return _setNotice('房间描述需为 160 个字符以内的纯文本');
      settings['description'] = text;
    }
    if (controlMode != null) {
      if (controlMode != 'CO_CONTROL' &&
          !(isPartyRoom && controlMode == 'HOST_ONLY')) {
        return _setNotice('此房间不支持该操作模式');
      }
      settings['control_mode'] = controlMode;
    }
    if (settings.isNotEmpty) _wsClient?.send('ROOM_SETTINGS_UPDATE', settings);
  }

  void transferPresenter(String targetDeviceId) {
    if (!canTransferPresenter || targetDeviceId.trim().isEmpty) return;
    _wsClient?.send('TRANSFER_PRESENTER', {'target_device_id': targetDeviceId});
  }

  void sendDuoReaction(DuoReactionKind kind, {String text = ''}) {
    if (!isDuoPrivate) return;
    final message = kind.validatedText(text);
    if (message == null) return _setNotice('互动文字需为 1 到 48 个纯文本字符');
    _wsClient?.send('DUO_REACTION', {
      'reaction': kind.wire,
      if (message.isNotEmpty) 'text': message,
    });
  }

  void resyncToRoom() {
    if (isSolo) return;
    if (comic.active) {
      comic._resync();
      return;
    }
    if (comic._background || isWaitingRoomReady) return;
    if (_pendingVideoStart != null) {
      _rejoinPreparedVideo();
      return;
    }
    // RESYNC_ME only sends the clock. A failed load needs a fresh media snapshot.
    if (mediaError != null) {
      attachSpace(activeCredentials!);
      return;
    }
    isDetached = false;
    _awaitingVideoResync = true;
    notifyListeners();
    _wsClient?.send('RESYNC_ME', {});
  }

  void _cancelVideoResync() {
    _awaitingVideoResync = false;
    _resumeVideoOnForeground = false;
    _scheduledPlayTimer?.cancel();
  }

  void _rejoinPreparedVideo() {
    final ready = _pendingVideoStart!;
    if (ready.seq != _videoSeq ||
        localPlayer.currentMedia?.sameEpisode(ready.media) != true ||
        !localPlayer.currentStreamAuthorized) {
      _reportMediaFailure(ready.media, StateError('Video source changed'));
      return;
    }
    // CLIENT_READY joins an active barrier or requests one late PLAY_AT.
    isDetached = false;
    isWaitingRoomReady = true;
    _rejoiningVideo = true;
    _sendVideoReady(ready.media);
    notifyListeners();
  }

  void sendChatBubble(String text, {String kind = 'TEXT'}) {
    if (isSolo ||
        text.trim().isEmpty ||
        unsafeRoomText.hasMatch(text) ||
        unsafeRoomText.hasMatch(kind)) {
      return;
    }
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

  void notifyAppLifecycle({required bool inBackground, bool pauseVideo = false}) {
    if (inBackground) unawaited(localComic?.flush());
    // Inactive may already have announced BACKGROUND before the actual pause.
    if (pauseVideo) {
      if (_roomMedia != null &&
          !isDetached &&
          !isWaitingRoomReady &&
          localPlayer.isPlaying) {
        _resumeVideoOnForeground = true;
      }
      unawaited(localPlayer.pauseForAppBackground());
    }
    if (isSolo || comic._background == inBackground) return;
    comic._background = inBackground;
    if (inBackground) _resetStall();
    if (inBackground) comic._cancelGesture();
    if (!inBackground && (isDetached || (_preparing && _rejoiningVideo))) {
      return;
    }
    if (!inBackground && _pendingVideoStart != null) {
      _rejoinPreparedVideo();
      return;
    }
    _wsClient?.send('PEER_STATUS', {
      'state': inBackground ? 'BACKGROUND' : 'ONLINE',
    });
    if (!inBackground) {
      if (_resumeVideoOnForeground) {
        _resumeVideoOnForeground = false;
        resyncToRoom();
      }
      _bufferChanged();
    }
  }

  void _clearOfflinePause() {
    if (_pauseReason.isEmpty) return;
    _pauseReason = '';
    if (latestNotice?.startsWith('此前全员离线') == true) {
      _noticeClearTimer?.cancel();
      latestNotice = null;
    }
    notifyListeners();
  }

  void _broadcastPlayState(String action,
      {int? positionMs, required bool isPlaying}) {
    if (isPlaying) _clearOfflinePause();
    final position = positionMs ?? localPlayer.currentPositionMs;
    _saveRoomPosition(position);
    _wsClient?.send(
      'PLAY_STATE',
      {
        if (_videoSeq != null) 'media_seq': _videoSeq,
        if (action == 'SPEED' && localPlayer.temporarySpeed != null)
          'temporary': true,
        'action': action,
        'position_ms': position,
        'is_playing': isPlaying,
        'speed': action == 'SPEED'
            ? localPlayer.effectiveSpeed
            : localPlayer.baseSpeed,
      },
      seq: ++_clientSeq,
    );
  }

  void _saveRoomPosition(int positionMs) {
    final media = _roomMedia;
    if (media != null && !isDetached) {
      unawaited(_saveSpace(media: media.copyWith(startPositionMs: positionMs)));
    }
  }

  void _sendProgressTick() {
    if (!_activeVideo || localPlayer.isBuffering) return;
    final clock = _wsClient?.clockSync;
    if (clock == null ||
        timekeeperId != myDeviceId ||
        localPlayer.inRemoteGuard) {
      return;
    }
    if (!localPlayer.isPlaying) return;
    _wsClient?.send('PROGRESS_TICK', {
      if (_videoSeq != null) 'media_seq': _videoSeq,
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
    if (env.type == 'DUO_REACTION') {
      if (isDuoPrivate) {
        final event = DuoReactionEvent.tryParse(env.payload);
        if (event != null) _duoReactionCtrl.add(event);
      }
      return;
    }
    int? readyVideoSeq;
    if (env.type == 'ROOM_SNAPSHOT') {
      if (isWaitingRoomReady && !_preparing) readyVideoSeq = _videoSeq;
      _resetPlaybackSync();
      _clientSeq = _latestSeq = 0;
    }
    if ((comic._blocksVideo || _roomMedia == null) &&
        const {'PLAY_AT', 'PLAY_STATE', 'SYNC_TICK', 'BARRIER_STATUS'}
            .contains(env.type)) {
      return;
    }
    try {
      if (env.type.startsWith('COMIC_')) {
        comic._receive(env);
        return;
      }
      if (env.type == 'LOAD_MEDIA') {
        if (comic._load(env)) return;
      }
      if (env.type == 'ROOM_SNAPSHOT') {
        hasRoomSnapshot = true;
        if (env.payload['space_kind'] != null) {
          mode = SessionMode.fromSpaceKind(env.payload['space_kind']);
        }
        _pauseReason = env.payload['pause_reason'] == 'ALL_OFFLINE' &&
                env.payload['is_playing'] != true
            ? 'ALL_OFFLINE'
            : '';
        _updateRoster(env.payload, snapshot: true);
        if (comic._snapshot(env)) {
          _promoteLocalMediaOnSnapshot = false;
          return;
        }
      }
    } on FormatException {
      comic._invalidMessage();
      return;
    } on TypeError {
      comic._invalidMessage();
      return;
    }
    if (env.seq > 0 && env.seq < _latestSeq && env.type == 'PLAY_STATE') {
      return;
    }
    if (env.seq > _clientSeq) _clientSeq = env.seq;
    if (env.seq > _latestSeq) {
      _latestSeq = env.seq;
    }

    switch (env.type) {
      case 'ROOM_SNAPSHOT':
        await _handleRoomSnapshot(env.payload, readyVideoSeq);
        break;
      case 'ROSTER_UPDATE':
      case 'ROOM_SETTINGS_UPDATE':
      case 'TRANSFER_PRESENTER':
        _updateRoster(env.payload);
        break;
      case 'ROOM_LOCK':
        _updateRoster(env.payload);
        _setNotice(isRoomLocked ? '房间已上锁，禁止新成员加入' : '房间已解锁');
        break;
      case 'ROOM_MODE':
        _updateRoster(env.payload);
        _setNotice(controlMode == 'HOST_ONLY' ? '已切换为主持人模式' : '已切换为共同操作');
        break;
      case 'LOAD_MEDIA':
        _videoSeq = env.seq;
        final desc = SharedMediaDescriptor.fromJson(env.payload);
        await _prepareAndReportReady(desc);
        break;
      case 'BARRIER_STATUS':
        barrierProgress = BarrierProgress.fromJson(env.payload);
        notifyListeners();
        break;
      case 'PLAY_AT':
        final episode = env.payload['ep_id'];
        final last = _lastPlayAtSeq;
        // Speed and lock changes advance the room sequence within one load.
        // Only RESYNC_ME can request another start for that load.
        if ((episode != null && episode != _roomMedia?.epId) ||
            (env.seq > 0 && env.seq < (_videoSeq ?? 0)) ||
            (last != null && (!_awaitingVideoResync || env.seq < last))) {
          return;
        }
        _clearOfflinePause();
        if (!_preparing && !isDetached) _handlePlayAt(env);
        break;
      case 'PLAY_STATE':
        if (env.payload['is_playing'] == true) _clearOfflinePause();
        if (!_preparing && !isDetached) {
          await _handleRemotePlayState(env.payload);
        }
        break;
      case 'SYNC_TICK':
        if (!isDetached) await _handleAuthoritativeSyncTick(env.payload);
        break;
      case 'CHAT_BUBBLE':
        final content = env.payload['content'];
        if (content is String &&
            content.isNotEmpty &&
            !unsafeRoomText.hasMatch(content)) {
          _bubbleCtrl.add(FloatingBubbleItem(
            id: '${env.serverTs}_${env.senderId}',
            kind: env.payload['kind'] is String ? env.payload['kind'] : 'TEXT',
            senderNickname: comicDisplayName(env.payload['sender_nickname']),
            colorHex: env.payload['color_hex'] is String
                ? env.payload['color_hex']
                : '#F472B6',
            content: content,
          ));
        }
        break;
      case 'ERROR':
        final msg = env.payload['message'] as String? ??
            (env.payload['code'] == 'COMIC_CAPABILITY_REQUIRED'
                ? '房间内有旧版客户端，请全员升级后再共读'
                : '');
        if (comic._error(msg)) return;
        if (msg.isNotEmpty) _setNotice(msg);
        break;
    }
  }

  void _updateRoster(Map<String, dynamic> payload, {bool snapshot = false}) {
    final name = roomText(payload['space_name'], 40);
    if (name != null && name.isNotEmpty) spaceName = name;
    if (snapshot && !payload.containsKey('description')) _roomDescription = '';
    _roomDescription =
        roomText(payload['description'], 160) ?? _roomDescription;
    isRoomLocked = payload['is_locked'] as bool? ?? isRoomLocked;
    controlMode = payload['control_mode'] as String? ?? controlMode;
    hostDeviceId =
        payload['owner_id'] ?? payload['host_device_id'] ?? hostDeviceId;
    final previousPresenter = presenterId;
    _presenterId = isPartyRoom
        ? payload['presenter_id'] ??
            (snapshot || payload.containsKey('host_device_id')
                ? ownerId
                : presenterId)
        : '';
    timekeeperId = payload['timekeeper_id'] as String? ?? timekeeperId;
    if (timekeeperId == myDeviceId && _correction != 1) {
      _resetCorrection();
      unawaited(localPlayer.runRemoteAction(
          () => localPlayer.player.setRate(localPlayer.effectiveSpeed)));
    }
    if (payload['members'] case final List rawMembers) {
      members = rawMembers
          .whereType<Map<String, dynamic>>()
          .map(RoomMemberPresence.fromJson)
          .toList();
      comic._positions.removeWhere(
          (id, _) => !members.any((m) => m.deviceId == id && m.isOnline));
      comic._memberModes
          .removeWhere((id, _) => !comic._positions.containsKey(id));
    }
    if (previousPresenter != presenterId) _presenterNickname = '';
    if (presenterId.isNotEmpty) {
      _presenterNickname = payload['presenter_nickname'] is String
          ? comicDisplayName(payload['presenter_nickname'])
          : presenterMember?.nickname ?? _presenterNickname;
    }
    _maxMembers = payload['max_members'] as int? ?? _maxMembers;
    // Ordinary snapshots persist the roster and their authoritative media together.
    if (!snapshot || _promoteLocalMediaOnSnapshot || comic._invite) {
      unawaited(_saveSpace());
    }
    notifyListeners();
  }

  Future<void> _handleRoomSnapshot(
      Map<String, dynamic> payload, int? readyVideoSeq) async {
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
      _videoSeq = payload['media_seq'] as int?;
      final desc = SharedMediaDescriptor.fromJson(mediaJson);
      final posMs = (payload['position_ms'] as num?)?.toInt() ?? 0;
      _applyRoomSpeed(payload, (payload['speed'] as num?)?.toDouble() ?? 1.0);
      final barrier =
          payload['is_playing'] == true || payload['is_buffering'] == true;
      final media = desc.copyWith(startPositionMs: posMs);
      if (!barrier &&
          readyVideoSeq != null &&
          readyVideoSeq == _videoSeq &&
          localPlayer.currentMedia?.sameEpisode(media) == true) {
        // This snapshot acknowledges CLIENT_READY. Preparing again would
        // drop a PLAY immediately following the pause.
        _roomMedia = media;
        _saveRoomPosition(posMs);
        notifyListeners();
        await localPlayer.runRemoteAction(() async {
          await Future.wait([
            localPlayer.seekTo(Duration(milliseconds: posMs)),
            localPlayer.player.setRate(localPlayer.effectiveSpeed),
          ]);
        });
        return;
      }
      await _prepareAndReportReady(media, barrier: barrier);
    } else {
      unawaited(_saveSpace(clearLastMedia: true));
      localPlayer.cancelPendingOpen();
      if (localPlayer.isPlaying) {
        await localPlayer.runRemoteAction(localPlayer.player.pause);
      }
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
    if (mediaError != null) {
      _noticeClearTimer?.cancel();
      latestNotice = null;
      mediaError = null;
    }
    _roomMedia = desc;
    _saveRoomPosition(desc.startPositionMs);
    notifyListeners();

    // Leave a margin before the server's ten-second barrier, even after a slow resolve.
    final deadline = Completer<void>();
    final budget = barrier && localPlayer.prebufferForSync
        ? Timer(const Duration(seconds: 9), deadline.complete)
        : null;
    try {
      final repository = pluginRepository;
      if (repository == null) {
        await localPlayer.prepareForSyncBarrier(desc);
      } else {
        await localPlayer.playResolvedMedia(desc,
            repository: repository, forSync: true);
      }
      if (budget != null && budget.isActive && generation == _generation) {
        await localPlayer.waitForSyncBuffer(
            desc.startPositionMs, deadline.future);
      }
      if (!localPlayer.currentStreamAuthorized) {
        throw StateError('Video source changed');
      }
    } on Exception catch (error) {
      if (generation == _generation) _reportMediaFailure(desc, error);
      return;
    } on StateError catch (error) {
      if (generation == _generation) _reportMediaFailure(desc, error);
      return;
    } finally {
      budget?.cancel();
      if (generation == _generation) _preparing = false;
    }
    if (generation != _generation) return;
    _resetCorrection();
    if (!barrier) {
      isWaitingRoomReady = false;
      if (pauseReason == 'ALL_OFFLINE') {
        final seconds = desc.startPositionMs ~/ 1000;
        final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
        final remainder = (seconds % 60).toString().padLeft(2, '0');
        _setNotice('此前全员离线，已自动暂停在 $minutes:$remainder，点击播放继续');
      } else if (desc.startPositionMs > 0) {
        _setNotice(
            '已恢复上次共看进度 (${(desc.startPositionMs / 1000).round()}s)，点击播放即可续看');
      } else {
        notifyListeners();
      }
      return;
    }
    // The server can exclude a background peer even after CLIENT_READY.
    _pendingVideoStart = (media: desc, seq: _videoSeq);
    if (comic._background) {
      isWaitingRoomReady = false;
      isDetached = true;
      notifyListeners();
      return;
    }
    _sendVideoReady(desc);
  }

  void _sendVideoReady(SharedMediaDescriptor desc) {
    if (_rejoiningVideo) {
      // Go ignores CLIENT_READY from detached peers, even after the barrier.
      _wsClient?.send('PEER_STATUS', {'state': 'ONLINE'});
    }
    _wsClient?.send('CLIENT_READY', {
      if (_videoSeq != null) 'media_seq': _videoSeq,
      'ep_id': desc.epId,
      'position_ms': desc.startPositionMs,
    });
  }

  void _reportMediaFailure(SharedMediaDescriptor media, Object error) {
    _pendingVideoStart = null;
    _cancelVideoResync();
    _resetStall();
    final code = switch (error) {
      RepositoryNotSubscribedError() => MediaFailure.repositoryNotSubscribed,
      TimeoutException() => MediaFailure.timeout,
      _ => MediaFailure.resolutionFailed,
    };
    mediaError = (code: code, media: media, cause: error.runtimeType);
    isWaitingRoomReady = false;
    isDetached = true;
    _wsClient?.send('PEER_STATUS', {'state': 'DETACHED'});
    _setNotice(switch (code) {
      MediaFailure.repositoryNotSubscribed => '尚未订阅此插件仓库，请确认来源并订阅后重试',
      MediaFailure.timeout => '媒体准备超时，请重试',
      MediaFailure.resolutionFailed => '媒体解析或加载失败（${error.runtimeType}），请重试',
    });
  }

  void _applyRoomSpeed(Map<String, dynamic> payload, double speed) {
    final base = (payload['base_speed'] as num?)?.toDouble();
    localPlayer.baseSpeed = base ?? speed;
    localPlayer.temporarySpeed = base == null ? null : speed;
  }

  void _handlePlayAt(WsEnvelope env) {
    localPlayer.cancelPendingRetry(takeOver: true);
    final clock = _wsClient?.clockSync;
    if (clock == null) return;
    final payload = env.payload;
    final targetServerTs = (payload['target_server_ts'] as num).toInt();
    final posMs = (payload['position_ms'] as num).toInt();
    _pendingVideoStart = null;
    _lastPlayAtSeq = env.seq;
    _cancelVideoResync();
    _saveRoomPosition(posMs);
    _applyRoomSpeed(payload, (payload['speed'] as num?)?.toDouble() ?? 1.0);

    final generation = _generation;
    final waitMs = (targetServerTs - clock.estimatedServerNowMs).clamp(0, 3000);
    _scheduledPlayTimer = Timer(Duration(milliseconds: waitMs), () async {
      if (generation != _generation || isDetached) return;
      if (comic._background) {
        // The original start expired off-screen. Rejoin this barrier on resume.
        _pendingVideoStart = (media: _roomMedia!, seq: _videoSeq);
        _lastPlayAtSeq = null;
        return;
      }
      if (!localPlayer.currentStreamAuthorized) {
        _reportMediaFailure(_roomMedia!, StateError('Video source changed'));
        return;
      }
      _finishScheduledStart();
      await localPlayer.runRemoteAction(() async {
        await localPlayer.seekTo(Duration(milliseconds: posMs));
        if (generation != _generation) return;
        await localPlayer.player.setRate(localPlayer.effectiveSpeed);
        if (generation != _generation) return;
        await _playAuthorized();
      });
    });
  }

  Future<void> _playAuthorized() async {
    if (comic._background) {
      _resumeVideoOnForeground = true;
      return;
    }
    final generation = _generation;
    if (!await localPlayer.play() && generation == _generation && !isDetached) {
      _reportMediaFailure(_roomMedia!, StateError('Video source changed'));
    }
  }

  void _finishScheduledStart() {
    isWaitingRoomReady = false;
    // A late CLIENT_READY leaves the peer in READY even after directed PLAY_AT.
    if (_rejoiningVideo && !comic._background) {
      _wsClient?.send('PEER_STATUS', {'state': 'ONLINE'});
    }
    _rejoiningVideo = false;
    _resetCorrection();
    barrierProgress = null;
    notifyListeners();
  }

  Future<void> _handleRemotePlayState(Map<String, dynamic> payload) async {
    final generation = _generation;
    final action = payload['action'] as String? ?? '';
    if (action != 'SPEED') {
      localPlayer.cancelPendingRetry(takeOver: true);
      final scheduled = _scheduledPlayTimer;
      if (scheduled != null && scheduled.isActive) {
        if (!const {'PLAY', 'PAUSE', 'SEEK'}.contains(action)) return;
        scheduled.cancel();
        _finishScheduledStart();
      } else if (isWaitingRoomReady) {
        return;
      }
      _awaitingVideoResync = false;
    }
    final actor = payload['actor_nickname'] == null
        ? ''
        : comicDisplayName(payload['actor_nickname']);
    final speed =
        (payload['speed'] as num?)?.toDouble() ?? localPlayer.baseSpeed;
    _applyRoomSpeed(payload, speed);
    _resetCorrection();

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

    if (action == 'SPEED') {
      await localPlayer.runRemoteAction(
        () => localPlayer.player.setRate(localPlayer.effectiveSpeed),
      );
      return;
    }
    final posMs = (payload['position_ms'] as num).toInt();
    final isPlaying = payload['is_playing'] as bool;
    if (!isPlaying) _resumeVideoOnForeground = false;
    _saveRoomPosition(posMs);
    await localPlayer.runRemoteAction(() async {
      final diff = (localPlayer.currentPositionMs - posMs).abs();
      if (action == 'SEEK' || diff >= _deadzoneMs) {
        await localPlayer.seekTo(Duration(milliseconds: posMs));
      }
      if (generation != _generation) return;
      await localPlayer.player.setRate(localPlayer.effectiveSpeed);
      if (generation != _generation) return;
      if (isPlaying && !localPlayer.isPlaying) {
        await _playAuthorized();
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
    final speedChanged = speed != localPlayer.effectiveSpeed;
    _applyRoomSpeed(payload, speed);
    final transitMs = (clock.estimatedServerNowMs - anchorTs).clamp(0, 2500);
    final targetPos = anchorPos + (transitMs * speed).round();
    final deltaMs = targetPos - localPlayer.currentPositionMs;

    if (deltaMs >= _largeDriftMs) {
      _behind ??= Timer(const Duration(seconds: 3), () {});
    } else {
      _behind?.cancel();
      _behind = null;
    }
    final stalled = localPlayer.isBuffering;
    final hardSeek = stalled
        ? _reportedBuffering && !_soughtDuringStall && deltaMs > 6000
        : _grace == null &&
            (deltaMs < -_largeDriftMs ||
                deltaMs > 4500 ||
                _behind?.isActive == false);
    if (hardSeek) {
      _soughtDuringStall = stalled;
      _resetCorrection();
      await localPlayer.runRemoteAction(() async {
        await localPlayer.seekTo(Duration(milliseconds: targetPos));
        if (generation != _generation) return;
        await localPlayer.player.setRate(localPlayer.effectiveSpeed);
      });
      return;
    }

    final sameDirection = (_correction - 1) * deltaMs > 0;
    final correction = switch (deltaMs) {
      >= _largeDriftMs => 1.08,
      >= _deadzoneMs => 1.05,
      <= -_deadzoneMs => 0.95,
      _ when sameDirection && deltaMs.abs() > 200 => _correction,
      _ => 1.0,
    };
    if (!speedChanged && _correction == correction) return;
    _correction = correction;
    await localPlayer.runRemoteAction(
      () => localPlayer.player.setRate(speed * correction),
    );
  }

  void _resetPlaybackSync({String? videoSenderId}) {
    _pendingVideoStart = null;
    _lastPlayAtSeq = null;
    // Only someone else's video-to-video switch preserves DETACHED on Go.
    _rejoiningVideo = videoSenderId != null &&
        videoSenderId != myDeviceId &&
        _roomMedia != null &&
        (isDetached || (_preparing && _rejoiningVideo));
    localPlayer.cancelPendingRetry();
    _resetStall();
    if (mediaError != null || latestNotice?.startsWith('此前全员离线') == true) {
      _noticeClearTimer?.cancel();
      latestNotice = null;
    }
    _pauseReason = '';
    _roomMedia = null;
    _videoSeq = null;
    final wasBoosting = localPlayer.temporarySpeed != null;
    localPlayer.temporarySpeed = null;
    mediaError = null;
    _cancelVideoResync();
    if (_preparing) localPlayer.cancelPendingOpen();
    _generation++;
    _preparing = false;
    if (_correction != 1 || wasBoosting) {
      unawaited(localPlayer.runRemoteAction(
          () => localPlayer.player.setRate(localPlayer.effectiveSpeed)));
    }
    _resetCorrection();
    barrierProgress = null;
    isWaitingRoomReady = isDetached = false;
  }

  void _teardownWsOnly() {
    localPlayer.clearPrefetch();
    localPlayer.syncActive = false;
    hasRoomSnapshot = false;
    comic._reset();
    _tickTimer?.cancel();
    _wsSub?.cancel();
    _wsClient?.dispose();
    _wsClient = null;
    _resetPlaybackSync();
    _clientSeq = _latestSeq = 0;
    _noticeClearTimer?.cancel();
    latestNotice = null;
    credentialsSaveError = null;
    spaceName = '';
    _roomDescription = _presenterId = _presenterNickname = '';
    _maxMembers = null;
    hostDeviceId = timekeeperId = '';
    members = const [];
    controlMode = 'CO_CONTROL';
    isRoomLocked = false;
    _promoteLocalMediaOnSnapshot = false;
  }

  @override
  void dispose() {
    localPlayer.removeListener(_bufferChanged);
    localPlayer.onStreamRevoked = null;
    localPlayer.onUserPlayPause = null;
    localPlayer.onUserSeek = null;
    localPlayer.onUserSpeedChange = null;
    _teardownWsOnly();
    _bubbleCtrl.close();
    _duoReactionCtrl.close();
    super.dispose();
  }
}
