import 'dart:convert';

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
    required this.mode,
    this.controlMode = 'CO_CONTROL',
    required this.deviceId,
    required this.nickname,
    required this.token,
    this.inviteCode,
  });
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
      payload: (map['payload'] as Map<String, dynamic>?) ?? const {},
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
      nickname: json['nickname'] as String? ?? '伙伴',
      colorHex: json['color_hex'] as String? ?? '#60A5FA',
      role: json['role'] as String? ?? 'MEMBER',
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
