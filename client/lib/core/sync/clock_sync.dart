class _ClockSample {
  final int rttMs;
  final int offsetMs;
  const _ClockSample(this.rttMs, this.offsetMs);
}

class ClockSync {
  static const int _windowSize = 5;
  final List<_ClockSample> _samples = [];
  int _medianOffsetMs = 0;
  int _lastRttMs = 0;

  int get offsetMs => _medianOffsetMs;
  int get lastRttMs => _lastRttMs;

  int get estimatedServerNowMs =>
      DateTime.now().millisecondsSinceEpoch + _medianOffsetMs;

  void recordPong({
    required int clientSendTs,
    required int clientRecvTs,
    required int serverTs,
  }) {
    final rtt = (clientRecvTs - clientSendTs).clamp(0, 30000);
    final midpoint = (clientSendTs + clientRecvTs) ~/ 2;
    final offset = serverTs - midpoint;

    _lastRttMs = rtt;
    _samples.add(_ClockSample(rtt, offset));
    if (_samples.length > _windowSize) {
      _samples.removeAt(0);
    }

    final sortedByRtt = List<_ClockSample>.from(_samples)
      ..sort((a, b) => a.rttMs.compareTo(b.rttMs));
    final filtered = sortedByRtt.length >= 3
        ? sortedByRtt.sublist(0, sortedByRtt.length - 1)
        : sortedByRtt;

    final offsets = filtered.map((s) => s.offsetMs).toList()..sort();
    _medianOffsetMs = offsets[offsets.length ~/ 2];
  }
}
