import 'dart:ui';

import '../comic/comic_models.dart';

enum ComicFollowMode {
  viewportFollow('VIEWPORT_FOLLOW'),
  following('FOLLOWING'),
  freeRead('FREE_READ'),
  detached('DETACHED');

  final String wire;
  const ComicFollowMode(this.wire);

  static ComicFollowMode parse(Object? value) => switch (value) {
        'VIEWPORT_FOLLOW' => viewportFollow,
        'FOLLOWING' => following,
        'FREE_READ' => freeRead,
        'DETACHED' => detached,
        _ => throw const FormatException('未知漫画跟随模式'),
      };
}

String _identity(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('漫画成员无效');
  }
  return value;
}

class ComicFollow {
  final int mediaSeq;
  final ComicFollowMode mode;
  final String leaderId;
  const ComicFollow(this.mediaSeq, this.mode, this.leaderId);

  factory ComicFollow.fromJson(Map<String, dynamic> data) {
    final leader = data['leader_id'];
    return ComicFollow(
        comicIndex(data['media_seq']),
        ComicFollowMode.parse(data['mode']),
        leader == '' ? '' : _identity(leader));
  }

  Map<String, dynamic> toJson() =>
      {'media_seq': mediaSeq, 'mode': mode.wire, 'leader_id': leaderId};
}

class ComicSyncState {
  final ComicFollow follow;
  final ComicPosition anchor;
  final Map<String, ComicPosition> members;
  final Map<String, ComicFollowMode> memberModes;
  final List<ComicPinBubble> pins;

  ComicSyncState(this.follow, this.anchor, Map<String, ComicPosition> members,
      Map<String, ComicFollowMode> modes, List<ComicPinBubble> pins)
      : members = Map.unmodifiable(members),
        memberModes = Map.unmodifiable(modes),
        pins = List.unmodifiable(pins);

  factory ComicSyncState.fromJson(Map<String, dynamic> data,
      {bool discardInvalidPins = false}) {
    final anchor = ComicPosition.fromJson(data['anchor']);
    final positions = <String, ComicPosition>{};
    final modes = <String, ComicFollowMode>{};
    for (final member
        in (data['members'] as List).cast<Map<String, dynamic>>()) {
      final id = _identity(member['device_id']);
      final position = ComicPosition.fromJson(member);
      if (position.chapterId != anchor.chapterId || positions.containsKey(id)) {
        throw const FormatException('漫画成员位置无效');
      }
      positions[id] = position;
      if (member.containsKey('mode')) {
        final mode = ComicFollowMode.parse(member['mode']);
        if (mode == ComicFollowMode.viewportFollow) {
          throw const FormatException('漫画成员跟随模式无效');
        }
        modes[id] = mode;
      }
    }
    final follow = ComicFollow.fromJson(data);
    if (follow.mode != ComicFollowMode.viewportFollow &&
        follow.mode != ComicFollowMode.freeRead) {
      throw const FormatException('漫画房间模式无效');
    }
    final pins = <ComicPinBubble>[];
    for (final item in data['pins'] as List? ?? const []) {
      final pin = ComicPinBubble.tryParse(item);
      if (pin != null &&
          pin.mediaSeq == follow.mediaSeq &&
          pin.chapterId == anchor.chapterId) {
        pins.add(pin);
      } else if (!discardInvalidPins) {
        throw const FormatException('快照气泡无效或与章节不匹配');
      }
    }
    return ComicSyncState(follow, anchor, positions, modes, pins);
  }

  Map<String, dynamic> toJson() => {
        ...follow.toJson(),
        'anchor': anchor.toJson(),
        'members': [
          for (final entry in members.entries)
            {
              'device_id': entry.key,
              if (memberModes.containsKey(entry.key))
                'mode': memberModes[entry.key]!.wire,
              ...entry.value.toJson()
            }
        ],
        if (pins.isNotEmpty) 'pins': [for (final pin in pins) pin.toJson()],
      };
}

class ComicPinBubble {
  final int mediaSeq;
  final String chapterId;
  final int pageIndex;
  final double normX;
  final double normY;
  final String text;
  final String? senderId;
  final String? senderName;
  final int? remainingMs;

  ComicPinBubble(
      {required this.mediaSeq,
      required this.chapterId,
      required this.pageIndex,
      required this.normX,
      required this.normY,
      required String text,
      this.senderId,
      this.senderName,
      this.remainingMs})
      : text = comicText(text.trim()) {
    comicIndex(mediaSeq);
    if (remainingMs != null && (remainingMs! < 1 || remainingMs! > 10000)) {
      throw const FormatException('气泡有效期无效');
    }
    comicId(chapterId);
    comicIndex(pageIndex);
    comicRatio(normX);
    comicRatio(normY);
    if (this.text.isEmpty || this.text.runes.length > 120) {
      throw const FormatException('气泡需为 1 至 120 字');
    }
  }

  // A display-only event must never invalidate the room's authoritative state.
  static ComicPinBubble? tryParse(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    try {
      return ComicPinBubble.fromJson(value);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  factory ComicPinBubble.fromJson(Map<String, dynamic> data) => ComicPinBubble(
      mediaSeq: comicIndex(data['media_seq']),
      chapterId: comicId(data['chapter_id']),
      pageIndex: comicIndex(data['page_index']),
      normX: comicRatio(data['norm_x']),
      normY: comicRatio(data['norm_y']),
      text: comicText(data['text']),
      senderId: _identity(data['sender_id']),
      senderName: comicDisplayName(data['sender_name']),
      remainingMs: data['remaining_ms'] as int?);

  Map<String, dynamic> toJson() => {
        'media_seq': mediaSeq,
        'chapter_id': chapterId,
        'page_index': pageIndex,
        'norm_x': normX,
        'norm_y': normY,
        'text': text,
        if (senderId != null) 'sender_id': senderId,
        if (senderName != null) 'sender_name': senderName,
        if (remainingMs != null) 'remaining_ms': remainingMs,
      };

  /// Hit testing uses the rendered image after zoom, translation and safe-area offsets.
  static Offset? normalize(Rect image, Offset point) {
    if (image.isEmpty ||
        point.dx < image.left ||
        point.dx > image.right ||
        point.dy < image.top ||
        point.dy > image.bottom) {
      return null;
    }
    return Offset((point.dx - image.left) / image.width,
        (point.dy - image.top) / image.height);
  }

  Offset project(Rect image) => Offset(
      image.left + normX * image.width, image.top + normY * image.height);
}
