import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quickjs_engine/quickjs_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MemoryStorage extends Fake implements SharedPreferencesAsync {
  final values = <String, String>{};

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async => values.keys
      .where((key) => allowList == null || allowList.contains(key))
      .toSet();

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }
}

// flutter test doesn't build Flutter desktop plugins. Use the package's own CMake target.
Future<void> buildQuickJs({String directory = 'quickjs_test'}) async {
  if (Platform.environment.containsKey('LIBQUICKJSC_TEST_PATH')) return;
  final config = File('.dart_tool/package_config.json').absolute;
  final packages = jsonDecode(config.readAsStringSync())['packages'] as List;
  final engine = packages.singleWhere((p) => p['name'] == 'quickjs_engine');
  final native = config.uri.resolve("${engine['rootUri']}/native").toFilePath();
  final root = Directory('.dart_tool/$directory').absolute;
  final build = '${root.path}/native/build';
  for (final args in [
    [
      '-S',
      native,
      '-B',
      build,
      if (Platform.isWindows) ...['-G', 'Ninja']
    ],
    ['--build', build],
  ]) {
    final result = await Process.run('cmake', args);
    if (result.exitCode != 0) fail('${result.stdout}\n${result.stderr}');
  }
  if (Platform.isWindows) {
    final dll = File('$build/libquickjs_c_bridge_plugin.dll');
    if (dll.existsSync()) dll.copySync('$build/quickjs_c_bridge_plugin.dll');
  }
  final original = Directory.current;
  try {
    Directory.current = root;
    QuickJsRuntime2().dispose();
  } finally {
    Directory.current = original;
  }
}
