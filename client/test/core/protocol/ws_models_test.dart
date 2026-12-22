import 'dart:convert';

import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
