import 'dart:io';
import 'package:cadence_client/core/plugin/plugin_rate_limiter.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('revocation wakes cooldown waiters and resets the bucket', () async {
    final limiter = PluginHostRateLimiter();
    limiter.recordRetryAfter('s', 'host', '30');
    final pending = limiter.acquire('s', 'host');
    limiter.clearScope('s');
    await expectLater(pending.timeout(const Duration(seconds: 1)),
        throwsA(isA<DioException>()));
    await limiter.acquire('s', 'host').timeout(const Duration(seconds: 1));
  });
  test('bucket refills and cooldown waits cancel immediately', () async {
    final limiter = PluginHostRateLimiter();
    limiter.configure('s', 'HOST', 1, 80);
    final watch = Stopwatch()..start();
    await limiter.acquire('s', 'host');
    await limiter.acquire('s', 'host');
    expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(75));
    for (final retry in [
      '120',
      HttpDate.format(DateTime.now().toUtc().add(const Duration(seconds: 10)))
    ]) {
      limiter.clearScope('s');
      limiter.recordRetryAfter('s', 'host', retry);
      final token = CancelToken();
      final wait = limiter.acquire('s', 'host', cancelToken: token);
      await limiter.acquire('other', 'host');
      await limiter.acquire('s', 'other');
      token.cancel();
      await expectLater(wait.timeout(const Duration(seconds: 1)),
          throwsA(isA<DioException>()));
      limiter.clearScope('s');
    }
  });
}
