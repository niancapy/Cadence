import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Future<void> until(String step, FutureOr<bool> Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 8));
  while (!await ready()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting for $step');
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

Future<String> startServer() async {
  final temp = await Directory.systemTemp.createTemp('cadence-relay-');
  addTearDown(() => temp.delete(recursive: true));
  final binary = '${temp.path}/relay${Platform.isWindows ? ".exe" : ""}';
  final build = await Process.run(
      'go', ['build', '-o', binary, './cmd/cadence-server'],
      workingDirectory: '../server');
  expect(build.exitCode, 0, reason: build.stderr.toString());
  final reservation = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final address = '127.0.0.1:${reservation.port}';
  await reservation.close();
  final server =
      await Process.start(binary, ['-addr', address, '-data', temp.path]);
  addTearDown(() async {
    server.kill();
    await server.exitCode;
  });
  await server.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .firstWhere((line) => line.contains('listening on'))
      .timeout(const Duration(seconds: 5));
  final client = HttpClient();
  try {
    for (var attempt = 0;; attempt++) {
      try {
        final request =
            await client.getUrl(Uri.parse('http://$address/healthz'));
        final response = await request.close();
        expect(response.statusCode, 200);
        await response.drain<void>();
        break;
      } on SocketException {
        if (attempt == 50) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  } finally {
    client.close();
  }
  return 'http://$address';
}
