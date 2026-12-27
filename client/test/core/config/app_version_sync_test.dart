import 'dart:io';

import 'package:cadence_client/core/config/app_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AppConfig matches the top-level pubspec version without build metadata',
      () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .singleWhere((line) => line.startsWith('version:'));
    final match =
        RegExp(r'''^version:[ \t]*(["']?)([^"'\s#]+)\1[ \t]*(?:#.*)?$''')
            .firstMatch(line);
    expect(match, isNotNull);
    final version = match![2]!.split('+').first;
    expect(AppConfig.appVersion, version);
    expect(AppConfig.displayVersion, 'v$version');
  });
}
