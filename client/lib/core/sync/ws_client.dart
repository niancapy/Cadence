import 'dart:async';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/app_config.dart';
import '../protocol/ws_models.dart';
import 'clock_sync.dart';

class WsClient {
  final String wsUrl;
  final String spaceId;
  final String deviceId;
  final ClockSync clockSync;

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  bool _disposed = false;
  int _retryAttempt = 0;

  final _incomingCtrl = StreamController<WsEnvelope>.broadcast();
  Stream<WsEnvelope> get messages => _incomingCtrl.stream;
  void Function()? onDisconnect;

  Uri get connectionUri {
    final base = Uri.parse(wsUrl);
    return base
        .replace(queryParameters: {...base.queryParametersAll, 'comic': '1'});
  }

  WsClient({
    required this.wsUrl,
    required this.spaceId,
    required this.deviceId,
    required this.clockSync,
  });

  factory WsClient.forSpace(SpaceCredentials creds) => WsClient(
        wsUrl: AppConfig.toWebSocketUrl(
          httpBaseUrl: creds.serverBaseUrl,
          spaceId: creds.spaceId,
          deviceId: creds.deviceId,
          token: creds.token,
        ),
        spaceId: creds.spaceId,
        deviceId: creds.deviceId,
        clockSync: ClockSync(),
      );

  void connect() {
    if (_disposed) return;
    _cleanupChannel();

    final ch = WebSocketChannel.connect(connectionUri);
    _channel = ch;

    _sub = ch.stream.listen(
      (dynamic data) {
        _retryAttempt = 0;
        if (data is! String) return;
        final env = WsEnvelope.fromJsonString(data);
        if (env.type == 'PONG') {
          final sendTs = (env.payload['client_send_ts'] as num?)?.toInt();
          if (sendTs != null) {
            clockSync.recordPong(
              clientSendTs: sendTs,
              clientRecvTs: clockSync.now().millisecondsSinceEpoch,
              serverTs: env.serverTs,
            );
          }
          return;
        }
        _incomingCtrl.add(env);
      },
      onDone: _scheduleReconnect,
      onError: (_) => _scheduleReconnect(),
    );

    _sendPing();
    _pingTimer =
        Timer.periodic(const Duration(seconds: 10), (_) => _sendPing());
  }

  void send(String type, Map<String, dynamic> payload, {int seq = 0}) {
    final ch = _channel;
    if (ch == null) return;
    final env = WsEnvelope(
      type: type,
      spaceId: spaceId,
      senderId: deviceId,
      seq: seq,
      serverTs: clockSync.estimatedServerNowMs,
      payload: payload,
    );
    ch.sink.add(env.toJsonString());
  }

  void _sendPing() {
    send('PING', {'client_send_ts': clockSync.now().millisecondsSinceEpoch});
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _cleanupChannel();
    final delaySec = min(15, pow(2, _retryAttempt).toInt());
    _retryAttempt++;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delaySec), connect);
    onDisconnect?.call();
  }

  void _cleanupChannel() {
    _pingTimer?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    _channel = null;
  }

  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _cleanupChannel();
    _incomingCtrl.close();
  }
}
