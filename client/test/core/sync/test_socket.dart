import 'dart:async';

import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/core/sync/clock_sync.dart';
import 'package:cadence_client/core/sync/ws_client.dart';

class TestSocket extends WsClient {
  TestSocket()
      : super(
          wsUrl: 'ws://localhost',
          spaceId: 'room',
          deviceId: 'me',
          clockSync:
              ClockSync(now: () => DateTime.fromMillisecondsSinceEpoch(10000)),
        );

  final incoming = StreamController<WsEnvelope>();
  final _outgoing = StreamController<String>.broadcast();
  final sent = <(String, Map<String, dynamic>)>[];
  bool connected = false;

  @override
  Stream<WsEnvelope> get messages => incoming.stream;

  @override
  void connect() => connected = true;

  @override
  void send(String type, Map<String, dynamic> payload, {int seq = 0}) {
    sent.add((type, payload));
    _outgoing.add(type);
  }

  Future<String> exchange(String type, Map<String, dynamic> payload) {
    final reply = _outgoing.stream.first;
    receive(type, payload);
    return reply;
  }

  void receive(String type, Map<String, dynamic> payload, {int seq = 1}) {
    incoming.add(WsEnvelope(
        type: type,
        spaceId: 'room',
        senderId: 'other',
        seq: seq,
        serverTs: 10000,
        payload: payload));
  }

  @override
  void dispose() {
    connected = false;
    _outgoing.close();
    incoming.close();
    super.dispose();
  }
}
