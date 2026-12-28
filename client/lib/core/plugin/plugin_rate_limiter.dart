import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';

class PluginHostRateLimiter {
  final _buckets = <(String, String), _Bucket>{};

  _Bucket _bucket(String scope, String host) =>
      _buckets.putIfAbsent((scope, host.toLowerCase()), () => _Bucket(4, 1000));

  void configure(String sourceScope, String host, int permits, int periodMs) {
    if (permits <= 0 || periodMs <= 0) {
      throw ArgumentError('Invalid rate limit');
    }
    final bucket = _bucket(sourceScope, host);
    bucket.configure(permits, periodMs);
  }

  void recordRetryAfter(
      String sourceScope, String host, String? retryAfterHeader) {
    final value = retryAfterHeader?.trim();
    if (value == null || value.isEmpty) return;
    int ms;
    if (RegExp(r'^\d+$').hasMatch(value)) {
      ms = (int.tryParse(value) ?? 60).clamp(0, 60) * 1000;
    } else {
      try {
        ms = HttpDate.parse(value).difference(DateTime.now()).inMilliseconds;
      } on HttpException {
        return;
      }
    }
    if (ms <= 0) return;
    final bucket = _bucket(sourceScope, host);
    bucket.cooldown =
        max(bucket.cooldown, bucket.clock.elapsedMilliseconds + min(ms, 60000));
  }

  Future<void> acquire(String sourceScope, String host,
      {CancelToken? cancelToken}) async {
    final bucket = _bucket(sourceScope, host);
    while (true) {
      if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
      if (bucket.cleared) {
        throw DioException.requestCancelled(
            requestOptions: RequestOptions(), reason: 'Scope cleared');
      }
      final delay = bucket.take();
      if (delay <= 0) return;
      final wake = Completer<void>();
      void resume() {
        if (!wake.isCompleted) wake.complete();
      }

      bucket.waiters.add(resume);
      final timer = Timer(Duration(milliseconds: delay), resume);
      final subscription =
          cancelToken?.whenCancel.asStream().listen((_) => resume());
      try {
        await wake.future;
      } finally {
        timer.cancel();
        bucket.waiters.remove(resume);
        await subscription?.cancel();
      }
    }
  }

  void clearScope(String sourceScope) {
    _buckets.removeWhere((key, bucket) {
      if (key.$1 != sourceScope) return false;
      bucket.cleared = true;
      for (final wake in bucket.waiters) {
        wake();
      }
      return true;
    });
  }
}

class _Bucket {
  final clock = Stopwatch()..start();
  final waiters = <void Function()>{};
  bool cleared = false;
  int cooldown = 0;
  int last = 0;
  int capacity;
  int period;
  double tokens;
  _Bucket(this.capacity, this.period) : tokens = capacity.toDouble();

  void configure(int permits, int periodMs) {
    if (capacity == permits && period == periodMs) return;
    capacity = permits;
    period = periodMs;
    tokens = capacity.toDouble();
    last = clock.elapsedMilliseconds;
    for (final wake in waiters) {
      wake();
    }
  }

  int take() {
    final now = clock.elapsedMilliseconds;
    if (now < cooldown) return cooldown - now;
    tokens =
        min(capacity.toDouble(), tokens + (now - last) * capacity / period);
    last = now;
    if (tokens < 1) return ((1 - tokens) * period / capacity).ceil();
    tokens--;
    return 0;
  }
}
