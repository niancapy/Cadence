import 'dart:convert';

import '../comic/comic_models.dart';

/// Three first-class runtime modes:
/// - [solo]: Local-first standalone playback (zero server connection)
/// - [duoPrivate]: Strictly 2-person locked private space with persistent shared resume
/// - [partyRoom]: 2~N friends screening room with host lock & moderation
enum SessionMode {
  solo,
  duoPrivate,
  partyRoom;

  static SessionMode fromSpaceKind(String? kind) {
    if (kind == 'DUO_PRIVATE') return SessionMode.duoPrivate;
    return SessionMode.partyRoom;
  }

  String toSpaceKindString() =>
      this == SessionMode.duoPrivate ? 'DUO_PRIVATE' : 'PARTY_ROOM';
}

class SpaceCredentials {
  final String serverBaseUrl;
  final String spaceId;
  final String spaceName;
  final String description;
  final String ownerId;
  final SessionMode mode;
  final String controlMode;
  final String deviceId;
  final String nickname;
  final String token;
  final String? inviteCode;

  const SpaceCredentials({
    required this.serverBaseUrl,
    required this.spaceId,
    required this.spaceName,
    this.description = '',
    this.ownerId = '',
    required this.mode,
    this.controlMode = 'CO_CONTROL',
    required this.deviceId,
    required this.nickname,
    required this.token,
    this.inviteCode,
  });

  SpaceCredentials copyWith({
    String? spaceName,
    String? description,
    String? controlMode,
    String? ownerId,
  }) =>
      SpaceCredentials(
        serverBaseUrl: serverBaseUrl,
        spaceId: spaceId,
        spaceName: spaceName ?? this.spaceName,
        description: description ?? this.description,
        ownerId: ownerId ?? this.ownerId,
        mode: mode,
        controlMode: controlMode ?? this.controlMode,
        deviceId: deviceId,
        nickname: nickname,
        token: token,
        inviteCode: inviteCode,
      );
}

final _unsafeRoomText = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u2028\u2029]|<[^>]*>|'
    r'(?:^|[\s?&;])(?:(?:sig|signature|token)\s*=|(?:authorization|cookie|referer|user-agent|headers)\s*:)',
    caseSensitive: false);

String? roomText(Object? raw, int limit) {
  if (raw is! String || _unsafeRoomText.hasMatch(raw)) return null;
  final text = raw.trim();
  if (text.runes.length > limit) return null;
  try {
    return comicText(text);
  } on FormatException {
    return null;
  }
}

enum DuoReactionKind {
  heart('HEART', '比心'),
  hug('HUG', '贴贴'),
  nudge('NUDGE', '催一下'),
  laugh('LAUGH', '笑哭'),
  whisper('WHISPER', '悄悄话');

  const DuoReactionKind(this.wire, this.label);
  final String wire;
  final String label;

  static DuoReactionKind? tryParse(Object? raw) =>
      values.where((kind) => kind.wire == raw).firstOrNull;

  String? validatedText(Object? raw) {
    final text = roomText(raw, 48);
    return this == whisper && text == '' ? null : text;
  }
}

class DuoReactionEvent {
  final DuoReactionKind kind;
  final String text;
  final String senderId;
  final String senderName;
  final String colorHex;
  final int sentTs;
  String get id => '${sentTs}_${senderId}_${kind.wire}';

  const DuoReactionEvent({
    required this.kind,
    required this.text,
    required this.senderId,
    required this.senderName,
    required this.colorHex,
    required this.sentTs,
  });

  static DuoReactionEvent? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final kind = DuoReactionKind.tryParse(raw['reaction']);
    if (kind == null) return null;
    final text = kind.validatedText(raw.containsKey('text') ? raw['text'] : '');
    final sender = raw['sender_id'];
    final name = raw['sender_name'];
    final color = raw['color_hex'];
    final ts = raw['sent_ts'];
    if (text == null ||
        sender is! String ||
        sender.trim().isEmpty ||
        name is! String ||
        _unsafeRoomText.hasMatch(name) ||
        comicDisplayName(name) != name.trim() ||
        color is! String ||
        !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(color) ||
        ts is! int ||
        ts < 0) {
      return null;
    }
    return DuoReactionEvent(
        kind: kind,
        text: text,
        senderId: sender,
        senderName: name.trim(),
        colorHex: color,
        sentTs: ts);
  }
}

enum RoomSummaryStatus { ok, unauthorized, notFound, offline }

class RoomSummaryItem {
  final String serverBaseUrl;
  final String spaceId;
  final RoomSummaryStatus status;
  final SessionMode mode;
  final String spaceName;
  final String description;
  final String controlMode;
  final bool isLocked;
  final String ownerId;
  final String presenterId;
  final String presenterNickname;
  final bool ownerOnline;
  final int onlineCount;
  final int memberCount;
  final int maxMembers;
  final bool isPlaying;
  final String pauseReason;
  final SharedMediaDescriptor? lastMedia;
  final ComicMedia? lastComic;
  final int lastUpdatedTs;

  const RoomSummaryItem({
    required this.serverBaseUrl,
    required this.spaceId,
    required this.status,
    required this.mode,
    this.spaceName = '',
    this.description = '',
    this.controlMode = 'CO_CONTROL',
    this.isLocked = false,
    this.ownerId = '',
    this.presenterId = '',
    this.presenterNickname = '',
    this.ownerOnline = false,
    this.onlineCount = 0,
    this.memberCount = 0,
    this.maxMembers = 0,
    this.isPlaying = false,
    this.pauseReason = '',
    this.lastMedia,
    this.lastComic,
    this.lastUpdatedTs = 0,
  });

  factory RoomSummaryItem.fromJson(
      String base, SpaceCredentials saved, Map<String, dynamic> json) {
    final status = switch (json['status']) {
      'ok' => RoomSummaryStatus.ok,
      'not_found' => RoomSummaryStatus.notFound,
      'unauthorized' => RoomSummaryStatus.unauthorized,
      _ => RoomSummaryStatus.offline,
    };
    if (status != RoomSummaryStatus.ok) {
      return RoomSummaryItem(
          serverBaseUrl: base,
          spaceId: saved.spaceId,
          mode: saved.mode,
          status: status);
    }
    final mode = json['kind'] == null
        ? saved.mode
        : SessionMode.fromSpaceKind(json['kind']);
    final owner = json['owner_id'] ?? json['host_device_id'] ?? saved.ownerId;
    final presenter =
        mode == SessionMode.partyRoom ? json['presenter_id'] ?? owner : '';
    final media = parseLastMedia(json);
    return RoomSummaryItem(
      serverBaseUrl: base,
      spaceId: saved.spaceId,
      status: status,
      mode: mode,
      spaceName: roomText(json['space_name'], 40) ?? saved.spaceName,
      description: roomText(json['description'], 160) ?? '',
      controlMode: json['control_mode'] ?? saved.controlMode,
      isLocked: json['is_locked'] == true,
      ownerId: owner,
      presenterId: presenter,
      presenterNickname: presenter == '' || json['presenter_nickname'] == null
          ? ''
          : comicDisplayName(json['presenter_nickname']),
      ownerOnline: json['owner_online'] == true,
      onlineCount: json['online_count'] ?? 0,
      memberCount: json['member_count'] ?? 1,
      maxMembers:
          json['max_members'] ?? (mode == SessionMode.duoPrivate ? 2 : 8),
      isPlaying: json['is_playing'] == true,
      pauseReason: json['pause_reason'] == 'ALL_OFFLINE' ? 'ALL_OFFLINE' : '',
      lastMedia: media.video,
      lastComic: media.comic,
      lastUpdatedTs: json['last_updated_ts'] ?? 0,
    );
  }
}

({SharedMediaDescriptor? video, ComicMedia? comic}) parseLastMedia(
    Map<String, dynamic> data) {
  final raw = data['last_media'] as Map<String, dynamic>?;
  if (raw == null) return (video: null, comic: null);
  if (raw['media_type'] == 'comic') {
    return (video: null, comic: ComicMedia.fromJson(raw));
  }
  if (raw.containsKey('media_type') && raw['media_type'] != 'video') {
    throw const FormatException('未知媒体类型');
  }
  final video = SharedMediaDescriptor.fromJson(raw);
  return (
    video:
        video.copyWith(startPositionMs: (data['last_pos_ms'] as num?)?.toInt()),
    comic: null
  );
}

class WsEnvelope {
  final String type;
  final String spaceId;
  final String senderId;
  final int seq;
  final int serverTs;
  final Map<String, dynamic> payload;

  const WsEnvelope({
    required this.type,
    required this.spaceId,
    required this.senderId,
    required this.seq,
    required this.serverTs,
    required this.payload,
  });

  factory WsEnvelope.fromJsonString(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return WsEnvelope(
      type: map['type'] as String,
      spaceId: map['space_id'] as String? ?? '',
      senderId: map['sender_id'] as String? ?? '',
      seq: (map['seq'] as num?)?.toInt() ?? 0,
      serverTs: (map['server_ts'] as num?)?.toInt() ?? 0,
      payload: map['type'] == 'DUO_REACTION' && map['payload'] is! Map
          ? const {}
          : (map['payload'] as Map<String, dynamic>?) ?? const {},
    );
  }

  String toJsonString() => jsonEncode({
        'type': type,
        'space_id': spaceId,
        'sender_id': senderId,
        'seq': seq,
        'server_ts': serverTs,
        'payload': payload,
      });
}

class SharedMediaDescriptor {
  final String pluginId;
  final String repoUrl;
  final String mediaId;
  final int lineIndex;
  final String epId;
  final String title;
  final String episodeTitle;
  final int startPositionMs;

  const SharedMediaDescriptor({
    required this.pluginId,
    required this.repoUrl,
    required this.mediaId,
    required this.lineIndex,
    required this.epId,
    required this.title,
    this.episodeTitle = '',
    this.startPositionMs = 0,
  });

  SharedMediaDescriptor copyWith({int? startPositionMs}) {
    return SharedMediaDescriptor(
      pluginId: pluginId,
      repoUrl: repoUrl,
      mediaId: mediaId,
      lineIndex: lineIndex,
      epId: epId,
      title: title,
      episodeTitle: episodeTitle,
      startPositionMs: startPositionMs ?? this.startPositionMs,
    );
  }

  bool get hasLogicalIds => [pluginId, mediaId, epId].every((value) {
        final id = value.trim();
        return id.isNotEmpty && !id.contains('://') && !id.startsWith('//');
      });

  bool sameEpisode(SharedMediaDescriptor other) =>
      pluginId == other.pluginId &&
      repoUrl == other.repoUrl &&
      mediaId == other.mediaId &&
      lineIndex == other.lineIndex &&
      epId == other.epId;

  factory SharedMediaDescriptor.fromJson(Map<String, dynamic> json) {
    return SharedMediaDescriptor(
      pluginId: json['plugin_id'] as String,
      repoUrl: json['repo_url'] as String? ?? '',
      mediaId: json['media_id'] as String,
      lineIndex: (json['line_index'] as num?)?.toInt() ?? 0,
      epId: json['ep_id'] as String,
      title: json['title'] as String? ?? '',
      episodeTitle: json['episode_title'] as String? ?? '',
      startPositionMs: (json['start_position_ms'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'plugin_id': pluginId,
        'repo_url': repoUrl,
        'media_id': mediaId,
        'line_index': lineIndex,
        'ep_id': epId,
        'title': title,
        if (episodeTitle.isNotEmpty) 'episode_title': episodeTitle,
        'start_position_ms': startPositionMs,
      };
}

class RoomMemberPresence {
  final String deviceId;
  final String nickname;
  final String colorHex;
  final String role;
  final String state;
  final bool isOnline;

  const RoomMemberPresence({
    required this.deviceId,
    required this.nickname,
    required this.colorHex,
    required this.role,
    required this.state,
    required this.isOnline,
  });

  factory RoomMemberPresence.fromJson(Map<String, dynamic> json) {
    return RoomMemberPresence(
      deviceId: json['device_id'] as String? ?? '',
      nickname: comicDisplayName(json['nickname']),
      colorHex: json['color_hex'] is String ? json['color_hex'] : '#60A5FA',
      role: json['role'] is String ? json['role'] : 'MEMBER',
      state: json['state'] as String? ?? 'OFFLINE',
      isOnline: json['is_online'] as bool? ?? false,
    );
  }
}

class BarrierProgress {
  final int readyCount;
  final int targetCount;
  final List<String> waitingNicknames;

  const BarrierProgress({
    required this.readyCount,
    required this.targetCount,
    required this.waitingNicknames,
  });

  factory BarrierProgress.fromJson(Map<String, dynamic> json) {
    return BarrierProgress(
      readyCount: (json['ready_count'] as num?)?.toInt() ?? 0,
      targetCount: (json['target_count'] as num?)?.toInt() ?? 0,
      waitingNicknames: ((json['waiting_nicknames'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class FloatingBubbleItem {
  final String id;
  final String kind; // TEXT | EMOJI | POKE
  final String senderNickname;
  final String colorHex;
  final String content;

  const FloatingBubbleItem({
    required this.id,
    this.kind = 'TEXT',
    required this.senderNickname,
    required this.colorHex,
    required this.content,
  });
}
