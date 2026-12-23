part of 'sync_session_controller.dart';

/// Room state belongs to the session. Listen to the session for confirmations.
class ComicSyncController {
  ComicSyncController._(this._session);
  final SyncSessionController _session;
  LocalComicController get _reader => _session.localComic!;
  WsClient? get _socket => _session._wsClient;
  bool _capable = false;
  bool _invite = false;
  bool _requested = false;
  bool _switchingInRoom = false;
  bool _background = false;
  bool _ready = false;
  bool _resyncing = false;
  int _generation = 0;
  int _lastSeq = -1;
  int _stateSeq = 0;
  ComicMedia? _media;
  ComicMedia? _duoSnapshot;
  ComicPosition? _anchor;
  ComicFollow? _follow;
  int? _mediaSeq;
  final _positions = <String, ComicPosition>{};
  final _memberModes = <String, ComicFollowMode>{};
  final _pins = <ComicPinBubble, Timer>{};

  bool get active => _media != null;
  bool get promoting => _invite || _requested;
  bool get supported => _capable;
  bool get _blocksVideo => active || promoting;
  int? get mediaSeq => _mediaSeq;
  ComicMedia? get media => _media;
  ComicMedia? get duoSnapshot => _duoSnapshot;
  ComicPosition? get anchor => _anchor;
  String get leaderId => _follow?.leaderId ?? '';
  bool get isLeader => leaderId == _session.myDeviceId;
  ComicFollowMode? get roomMode => _follow?.mode;
  ComicFollowMode? get mode {
    if (_session.isDetached) return ComicFollowMode.detached;
    return _memberModes[_session.myDeviceId] ??
        (roomMode == ComicFollowMode.viewportFollow
            ? ComicFollowMode.following
            : roomMode);
  }

  Map<String, ComicFollowMode> get memberModes =>
      Map.unmodifiable(_memberModes);
  Map<String, ComicPosition> get members => Map.unmodifiable(_positions);
  List<ComicPinBubble> get pins => List.unmodifiable(_pins.keys);
  Iterable<ComicPinBubble> get visiblePins => _pins.keys
      .where((pin) => _ready && _reader.visiblePages.contains(pin.pageIndex));
  bool get _online =>
      _capable &&
      _ready &&
      !_background &&
      !_session.isDetached &&
      !_resyncing &&
      _follow != null;

  void _leave(String reason) {
    _session.detachToSoloMode();
    _session._setNotice(reason);
  }

  void _invalidMessage() {
    if (_invite || _requested) {
      _leave('中转服返回的漫画状态无效，已保留独看进度');
    } else {
      _detach('房间媒体或漫画坐标无效，请检查源版本并重试');
    }
  }

  void _detach(String message) {
    _cancelGesture();
    _session.isDetached = true;
    _socket?.send('PEER_STATUS', {'state': 'DETACHED'});
    _session._setNotice(message);
  }

  bool _error(String message) {
    if (_switchingInRoom) {
      _switchingInRoom = false;
      _session._setNotice(message.isEmpty ? '切换漫画失败，请重试' : message);
      return true;
    }
    if (_invite || _requested) {
      _leave(message.isEmpty ? '共读请求被拒绝，请确认各端均支持漫画' : message);
      return true;
    }
    if (active) {
      _cancelGesture();
      _resyncing = false;
      _forceAnchor = true;
      _takingOver = false;
    }
    return false;
  }

  Future<void> loadMedia(ComicMedia next, {bool inRoomSwitch = true}) async {
    if (_session.localComic == null) {
      _session._setNotice('请先打开漫画阅读器');
      return;
    }
    if (_session.isSolo) {
      await _reader.openChapter(next);
      return;
    }
    if (!_capable) {
      _session._setNotice('中转服或客户端不支持漫画共读，请升级后重试');
      return;
    }
    if (!_session.canControlRoom) {
      _session._setNotice('仅房主或主持人可切换漫画章节');
      return;
    }
    final generation = _generation;
    final repository = _session.pluginRepository;
    if (repository != null) {
      try {
        await repository.checkComicAuthorization(
            repoUrl: next.book.repoUrl, pluginId: next.book.pluginId);
      } on StateError {
        if (generation == _generation) _unauthorized();
        return;
      } on Exception {
        if (generation == _generation) _unauthorized();
        return;
      }
      if (generation != _generation || !_capable) return;
      if (!_session.canControlRoom) {
        if (_requested) {
          _leave('控场权限已变更，已保留独看进度');
        } else {
          _session._setNotice('控场权限已变更，仅房主或主持人可切换漫画');
        }
        return;
      }
    }
    if (inRoomSwitch) {
      _switchingInRoom = true;
      if (!active) _session.isDetached = false;
      _session._clearOfflinePause();
    }
    _socket?.send('LOAD_MEDIA', next.toJson());
  }

  void _unauthorized() {
    const message = '漫画源不可用，请检查订阅或启用本机漫画源';
    if (_requested) {
      _leave(message);
    } else {
      _session._setNotice(message);
    }
  }

  bool _snapshot(WsEnvelope env) {
    final payload = env.payload;
    final invite = _invite;
    final wasReading = active || _requested;
    _clearChapter();
    _lastSeq = -1;
    _invite = _requested = false;
    _capable = payload['comic'] == true;
    final raw = payload['media'] as Map<String, dynamic>?;
    if (!_capable && (invite || wasReading || raw?['media_type'] == 'comic')) {
      _leave('中转服未确认漫画能力，请升级后重试');
      return true;
    }
    if (invite) {
      final current = _session.localComic?.current;
      if (current == null || !_session.canControlRoom) {
        _leave('当前无法邀请共读，请先打开漫画并确认控场权限');
      } else {
        _requested = true;
        unawaited(loadMedia(current, inRoomSwitch: false));
      }
      return true;
    }
    if (raw == null || _video(raw)) {
      _duoSnapshot = null;
      _lastSeq = env.seq;
      return false;
    }
    final next = ComicMedia.fromJson(raw);
    final state = ComicSyncState.fromJson(payload['comic_state'],
        discardInvalidPins: true);
    if (state.anchor.chapterId != next.position.chapterId) {
      throw const FormatException('快照话号不匹配');
    }
    _begin(next.at(state.anchor), state.follow.mediaSeq, env.seq, state);
    return true;
  }

  bool _video(Map<String, dynamic> data) {
    if (data['media_type'] == 'comic') return false;
    if ((data.containsKey('media_type') && data['media_type'] != 'video') ||
        data.keys.any(const {
          'chapter_id',
          'comic_id',
          'page_index',
          'viewport_ratio',
          'chapter_title'
        }.contains)) {
      throw const FormatException('媒体类型无效');
    }
    return true;
  }

  bool _load(WsEnvelope env) {
    final video = _video(env.payload);
    if ((active || !video) && env.seq <= _lastSeq) return true;
    if (video) {
      // A newer video also supersedes a pending comic authorization.
      _clearChapter();
      _requested = false;
      _duoSnapshot = null;
      _lastSeq = env.seq;
      return false;
    }
    if (!_capable) {
      _session._setNotice('当前服务端未确认漫画能力');
      return true;
    }
    final next = ComicMedia.fromJson(env.payload);
    _session._resetPlaybackSync();
    _clearChapter();
    _requested = false;
    _begin(next, env.seq, env.seq, null);
    return true;
  }

  void _begin(ComicMedia next, int mediaSeq, int seq, ComicSyncState? state) {
    unawaited(_session.localPlayer.suspendForCrossMedia());
    _session.timekeeperId = '';
    _session.localPlayer.baseSpeed = 1;
    _media = next;
    _mediaSeq = mediaSeq;
    _lastSeq = _stateSeq = seq;
    _anchor = next.position;
    if (state != null) {
      _applyState(state, snapshot: true);
    } else {
      unawaited(_session._saveSpace(lastComic: next));
    }
    if (_session.localComic == null) {
      _detach('请打开漫画阅读器后重试');
      return;
    }
    _reader.onRevoked = () {
      if (!_ready) return;
      _ready = false;
      _detach(_reader.error!);
    };
    _reader.onGesture = _gesture;
    _reader.onPositioning = _positioning;
    unawaited(_prepare(next, _generation));
    _session._comicChanged();
  }

  Future<void> _prepare(ComicMedia next, int generation) async {
    final opened =
        await _reader.openChapter(next, latestPosition: () => _anchor!);
    if (generation != _generation) return;
    if (!opened) {
      _detach(_reader.error ?? '无法打开漫画，请检查订阅和源版本');
      return;
    }
    // Snapshot pins arrive before the local chapter's page count is known.
    _pins.removeWhere((pin, timer) {
      if (pin.pageIndex < _reader.pages.length) return false;
      timer.cancel();
      return true;
    });
    _ready = true;
    _session._comicChanged();
  }

  void _receive(WsEnvelope env) {
    final correction =
        _forceAnchor && env.type == 'COMIC_SYNC_STATE' && env.seq == _lastSeq;
    if (!_capable || _resyncing || (env.seq <= _lastSeq && !correction)) return;
    final data = env.payload;
    final pin =
        env.type == 'COMIC_PIN_BUBBLE' ? ComicPinBubble.tryParse(data) : null;
    if (env.type == 'COMIC_PIN_BUBBLE' && pin == null) return;
    final seq = comicIndex(data['media_seq']);
    if (!active || seq != _mediaSeq) {
      if (seq > (_mediaSeq ?? _lastSeq)) _resync();
      return;
    }
    switch (env.type) {
      case 'COMIC_SYNC_STATE':
        final state = ComicSyncState.fromJson(data, discardInvalidPins: true);
        if (state.anchor.chapterId != _media!.position.chapterId) return;
        final changed = _anchor != state.anchor;
        final becameLeader =
            !isLeader && state.follow.leaderId == _session.myDeviceId;
        final switched = _applyState(state);
        if (_online &&
            _pending == null &&
            (correction ||
                (mode == ComicFollowMode.following &&
                    !isLeader &&
                    (changed || switched || _forceAnchor)) ||
                (becameLeader && !_takingOver) ||
                _alignLeader)) {
          _jump(state.anchor);
        }
        _forceAnchor = _alignLeader = _takingOver = false;
        _stateSeq = env.seq;
      case 'COMIC_FOLLOW_MODE':
        final next = ComicFollow.fromJson(data);
        if (next.mode == ComicFollowMode.detached ||
            next.mode == ComicFollowMode.following ||
            (next.mode == ComicFollowMode.freeRead && next.leaderId.isEmpty)) {
          _memberModes[env.senderId] = next.mode;
          if (env.senderId == _session.myDeviceId) {
            _session.isDetached = next.mode == ComicFollowMode.detached;
            _cancelGesture();
            _forceAnchor = true;
          }
          break;
        }
        _alignLeader = !isLeader && next.leaderId == _session.myDeviceId;
        _forceAnchor = _setFollow(next);
        _stateSeq = env.seq;
      case 'COMIC_PIN_BUBBLE':
        if (pin == null ||
            pin.chapterId != _media!.position.chapterId ||
            (_ready && pin.pageIndex >= _reader.pages.length)) {
          return;
        }
        _addPin(pin);
      default:
        return;
    }
    _lastSeq = env.seq;
    _session._comicChanged();
  }

  bool _forceAnchor = false;
  bool _alignLeader = false;
  bool _takingOver = false;

  void _addPin(ComicPinBubble pin) {
    _pins[pin] = Timer(Duration(milliseconds: pin.remainingMs ?? 10000), () {
      _pins.remove(pin);
      _session._comicChanged();
    });
  }

  bool _setFollow(ComicFollow next) {
    if (next.mode == ComicFollowMode.detached) {
      _session.isDetached = true;
      _cancelGesture();
      return false;
    }
    final switched = _follow?.mode != next.mode || leaderId != next.leaderId;
    if (switched) _cancelGesture();
    _follow = next;
    return switched;
  }

  bool _applyState(ComicSyncState state, {bool snapshot = false}) {
    final previous = mode;
    final roomChanged = _setFollow(state.follow);
    _memberModes.addAll(state.memberModes);
    final mine = state.memberModes[_session.myDeviceId];
    if (mine == ComicFollowMode.detached && !_background) {
      _session.isDetached = true;
    }
    final switched = roomChanged || mode != previous;
    if (switched) _cancelGesture();
    _positions.addAll(state.members);
    _anchor = state.anchor;
    if (state.pins.isNotEmpty) {
      // Only pins present before this frame can account for a replay, once each.
      final unmatched = _pins.keys.toList();
      for (final pin in state.pins) {
        if (_ready && pin.pageIndex >= _reader.pages.length) continue;
        final match = unmatched.indexWhere((p) =>
            p.senderId == pin.senderId &&
            p.pageIndex == pin.pageIndex &&
            p.normX == pin.normX &&
            p.normY == pin.normY &&
            p.text == pin.text);
        if (match < 0) {
          _addPin(pin);
        } else {
          unmatched.removeAt(match);
        }
      }
    }
    final activeLeader = leaderId.isNotEmpty &&
        _memberModes[leaderId] != ComicFollowMode.detached &&
        ((_session.members.isEmpty && _positions.containsKey(leaderId)) ||
            _session.members.any((m) =>
                m.deviceId == leaderId && m.isOnline && m.state == 'ONLINE'));
    if (snapshot || activeLeader) {
      final confirmed = _media!.at(state.anchor);
      if (_session.isDuoPrivate && activeLeader) _duoSnapshot = confirmed;
      unawaited(_session._saveSpace(lastComic: confirmed));
    }
    return switched;
  }

  void requestFollowMode(ComicFollowMode next, {String? leaderId}) {
    if (!_ready || !_capable || _background || _resyncing) return;
    final roomChange = next == ComicFollowMode.viewportFollow ||
        (next == ComicFollowMode.freeRead && leaderId != null);
    if (roomChange &&
        _session.isPartyRoom &&
        !(_session.isOwner || _session.isPresenter)) {
      _session._setNotice('仅房主或主持人可切换跟随模式或指定领读者');
      return;
    }
    _socket?.send(
        'COMIC_FOLLOW_MODE',
        ComicFollow(
                _mediaSeq!, next, leaderId ?? (roomChange ? this.leaderId : ''))
            .toJson());
  }

  void _resync() {
    if (_resyncing) return;
    _cancelGesture();
    _resyncing = true;
    _socket?.send('RESYNC_ME', {});
  }

  void jumpToMember(String id) {
    final target = id == leaderId ? _anchor : _positions[id];
    if (target != null && _ready) _jump(target);
  }

  void _jump(ComicPosition position) {
    if (position.pageIndex >= _reader.pages.length) {
      _detach('页码超出本地漫画页表，请检查源版本并重试');
      return;
    }
    _reader.positionAt(position);
  }

  void sendPin(
      {required int pageIndex,
      required double normX,
      required double normY,
      required String text}) {
    if (!_online || pageIndex < 0 || pageIndex >= _reader.pages.length) return;
    final pin = ComicPinBubble(
        mediaSeq: _mediaSeq!,
        chapterId: _media!.position.chapterId,
        pageIndex: pageIndex,
        normX: normX,
        normY: normY,
        text: text);
    _socket?.send('COMIC_PIN_BUBBLE', pin.toJson());
  }

  Timer? _cooldown;
  Timer? _pace;
  ComicPosition? _lastSent;
  bool _positioningNow = false;
  ({int generation, int mediaSeq, int seq, ComicPosition position})? _pending;
  ComicPosition? get pendingLocalGesture => _pending?.position;
  bool get inRemoteGuard => _positioningNow || _cooldown?.isActive == true;
  static const _interval = Duration(milliseconds: 180);

  void _positioning(ComicPositioning phase) {
    _positioningNow = phase != ComicPositioning.applied;
    _cooldown?.cancel();
    if (phase == ComicPositioning.target) _cancelGesture();
    if (!_positioningNow) {
      _cooldown = Timer(const Duration(milliseconds: 350), _submit);
    }
  }

  void _gesture(ComicPosition position) {
    if (!_online || position.chapterId != _media!.position.chapterId) return;
    final follower = mode == ComicFollowMode.following && !isLeader;
    if (follower &&
        (!_session.isDuoPrivate || _session.controlMode != 'CO_CONTROL')) {
      _detach('已暂离，点击归队回到领读页');
      return;
    }
    _pending = (
      generation: _generation,
      mediaSeq: _mediaSeq!,
      seq: _pending?.seq ?? _stateSeq,
      position: position
    );
    if (follower) {
      _pace?.cancel();
      _pace = Timer(_interval, _submit);
    } else {
      _submit();
    }
  }

  void _submit() {
    final gesture = _pending;
    if (gesture == null || inRemoteGuard || _pace?.isActive == true) return;
    _pending = null;
    if (!_online ||
        gesture.generation != _generation ||
        gesture.mediaSeq != _mediaSeq ||
        gesture.position.chapterId != _media!.position.chapterId) {
      return;
    }
    if (mode == ComicFollowMode.following && !isLeader) {
      if (!_session.isDuoPrivate || _session.controlMode != 'CO_CONTROL') {
        return;
      }
      _takingOver = true;
    } else {
      if (gesture.position == _lastSent) return;
      _lastSent = gesture.position;
      _pace = Timer(_interval, _submit);
    }
    _socket?.send('COMIC_PROGRESS',
        {'media_seq': gesture.mediaSeq, ...gesture.position.toJson()},
        seq: gesture.seq);
  }

  void _cancelGesture() {
    _pace?.cancel();
    _pending = null;
    _lastSent = null;
  }

  void _clearChapter() {
    _switchingInRoom = false;
    _generation++;
    _cancelGesture();
    _cooldown?.cancel();
    _forceAnchor = _alignLeader = _takingOver = false;
    _positioningNow = _ready = _resyncing = false;
    if (active && _session.localComic != null) {
      _reader.onRevoked = null;
      _reader.onGesture = null;
      _reader.onPositioning = null;
      _reader.cancelPending();
      unawaited(_reader.flush());
    }
    _positions.clear();
    _memberModes.clear();
    for (final timer in _pins.values) {
      timer.cancel();
    }
    _pins.clear();
    _follow = null;
    _mediaSeq = null;
    _media = null;
    _anchor = null;
  }

  void _disconnect() {
    _capable = false;
    _cancelGesture();
    if (_switchingInRoom) {
      _switchingInRoom = false;
      _session._setNotice('切换漫画时连接中断，正在重连');
    }
    if (_invite || _requested) _leave('邀请共读时连接中断，请重试');
  }

  void _reset() {
    _clearChapter();
    _capable = _invite = _requested = _background = false;
    _lastSeq = -1;
    _duoSnapshot = null;
  }
}
