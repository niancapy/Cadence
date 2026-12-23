import 'dart:convert';
import 'dart:io';

import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('room display text uses shared credential boundaries', () {
    final examples = jsonDecode(File('../shared/protocol/media-examples.json')
        .readAsStringSync())['roomText'];
    for (final text in examples['valid']) {
      expect(roomText(text, 40), text);
      expect(DuoReactionKind.whisper.validatedText(text), text);
    }
    for (final text in examples['invalid']) {
      expect(roomText(text, 160), isNull);
      expect(DuoReactionKind.whisper.validatedText(text), isNull);
      final video = SharedMediaDescriptor.fromJson({
        'plugin_id': 'demo',
        'media_id': 'film',
        'ep_id': 'ep1',
        'title': text,
        'episode_title': text,
      });
      expect(video.title, isEmpty);
      expect(video.episodeTitle, isEmpty);
      expect(
          RoomMemberPresence.fromJson({'device_id': 'a', 'nickname': text})
              .nickname,
          '伙伴');
    }
  });
  test('V1 titles preserve ordinary colon words and media filenames', () {
    final video = SharedMediaDescriptor.fromJson({
      'plugin_id': 'demo',
      'media_id': 'film',
      'ep_id': 'ep1',
      'title': 'Metadata: A Film',
      'episode_title': 'Profile: Alice.mp4',
    });
    expect(video.title, 'Metadata: A Film');
    expect(video.episodeTitle, 'Profile: Alice.mp4');
    expect(roomText(video.episodeTitle, 40), isNull);
  });

  test(
      'reaction payloads count Unicode code points and reject malformed display data independently',
      () {
    final valid = {
      'reaction': 'WHISPER',
      'sender_id': 'me',
      'sender_name': 'reader.png',
      'color_hex': '#F472B6',
      'sent_ts': 123,
      'text': '✨' * 48,
    };
    for (final wire in ['HEART', 'HUG', 'NUDGE', 'LAUGH', 'WHISPER']) {
      final event = DuoReactionEvent.tryParse(
          {...valid, 'reaction': wire, 'text': '💕' * 48})!;
      expect(event.kind.wire, wire);
      expect(event.senderName, 'reader.png');
      expect(event.text.runes.length, 48);
    }
    for (final invalid in [
      null,
      0,
      [],
      {},
      {...valid, 'reaction': 'UNKNOWN'},
      {...valid, 'sender_name': 1},
      {...valid, 'sender_name': '<b>伙伴</b>'},
      {...valid, 'sender_id': false},
      {...valid, 'color_hex': 'red'},
      {...valid, 'sent_ts': '1'},
      for (final text in [
        null,
        true,
        ' ',
        '💕' * 49,
        'https://private.test',
        'clip.mp4',
        'a\nb',
        'a\u0000b',
        'a\u2028b',
        '<img>',
        'headers: example',
        'a;token = example',
        '<script>',
        '?token=secret',
        'Authorization: example',
        'signature=example',
      ])
        {...valid, 'text': text},
    ]) {
      expect(DuoReactionEvent.tryParse(invalid), isNull);
    }
    final malformed =
        WsEnvelope.fromJsonString('{"type":"DUO_REACTION","payload":false}');
    expect(DuoReactionEvent.tryParse(malformed.payload), isNull);
  });
  test('LOAD_MEDIA round trips episode_title and omits it for legacy payloads',
      () {
    const raw =
        '{"type":"LOAD_MEDIA","space_id":"duo","sender_id":"a","seq":7,"server_ts":42,'
        '"payload":{"plugin_id":"demo","repo_url":"repo","media_id":"movie","line_index":2,'
        '"ep_id":"e1","title":"影片","episode_title":"第一集","start_position_ms":754000}}';
    final message = WsEnvelope.fromJsonString(raw);
    final media = SharedMediaDescriptor.fromJson(message.payload);
    expect(media.episodeTitle, '第一集');
    expect(media.startPositionMs, 754000);
    expect(media.copyWith(startPositionMs: 42).episodeTitle, '第一集');
    expect(media.toJson(), message.payload);
    expect(jsonDecode(message.toJsonString()), jsonDecode(raw));

    final legacy = {...message.payload}..remove('episode_title');
    final decoded = SharedMediaDescriptor.fromJson(legacy);
    expect(decoded.episodeTitle, '');
    expect(decoded.toJson(), legacy);
  });
}
