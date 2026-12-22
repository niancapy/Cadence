import 'package:cadence_client/core/sync/clock_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('midpoints, even median, worst RTT exclusion and five-sample window',
      () {
    final clock =
        ClockSync(now: () => DateTime.fromMillisecondsSinceEpoch(5000));
    clock.recordPong(clientSendTs: 1000, clientRecvTs: 1020, serverTs: 990);
    expect(clock.lastRttMs, 20);
    expect(clock.estimatedServerNowMs, 4980);
    clock.recordPong(clientSendTs: 1000, clientRecvTs: 1040, serverTs: 1080);
    expect(clock.offsetMs, 20);
    clock.recordPong(clientSendTs: 1000, clientRecvTs: 1500, serverTs: 8000);
    expect(clock.offsetMs, 20);
    clock.recordPong(clientSendTs: 1000, clientRecvTs: 1030, serverTs: 1025);
    expect(clock.offsetMs, 10);
    clock.recordPong(clientSendTs: 1000, clientRecvTs: 1030, serverTs: 1055);
    expect(clock.offsetMs, 25);
    clock.recordPong(clientSendTs: 1000, clientRecvTs: 1030, serverTs: 1115);
    expect(clock.offsetMs, 50);
    clock.recordPong(clientSendTs: 1000, clientRecvTs: 999, serverTs: 8000);
    expect(clock.estimatedServerNowMs, 5050);
    expect(clock.lastRttMs, 30);
  });
}
