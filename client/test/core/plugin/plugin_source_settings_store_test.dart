import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:cadence_client/core/plugin/plugin_source_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'test_runtime.dart';

void main() {
  test(
      'source partitions, concurrent updates, defaults, redaction and deletion',
      () async {
    SharedPreferences.setMockInitialValues({});
    final storage = MemoryStorage();
    final store = PluginSourceSettingsStore(
        await SharedPreferences.getInstance(),
        storage: storage,
        encrypt: (s) => 'sealed-$s',
        decrypt: (s) => s.substring(7));
    PluginManifest source(String repo, String id) => PluginManifest(
            id: id,
            name: 'Demo',
            version: '1',
            type: 'comic',
            repoUrl: repo,
            nsfw: id == 'adult',
            baseUrl: 'https://a.test',
            mirrors: const [
              'http://bad.test',
              'https://b.test'
            ],
            preferences: [
              PluginPreferenceSpec.fromJson(
                  {'key': 'token', 'type': 'secret', 'label': 'Token'}),
              PluginPreferenceSpec.fromJson({
                'key': 'flag',
                'type': 'switch',
                'label': 'Flag',
                'defaultValue': false
              })
            ]);
    final a = source('one', 'demo');
    expect(a.effectivePreferences.last.options.map((o) => o.value),
        ['https://a.test', 'https://b.test']);
    await Future.wait(
        [store.write(a, 'token', 'sample'), store.write(a, 'flag', true)]);
    expect(await store.read(a, 'token'), 'sample');
    expect(await store.read(a, 'flag'), true);
    expect((await store.redactedSnapshot(a))['token'], '***');
    expect(storage.values.values.single, contains('sealed-sample'));
    for (final b in [source('two', 'demo'), source('one', 'other')]) {
      expect(await store.read(b, 'flag'), false);
    }
    expect(resolveEffectiveBaseUrl(a, {'_mirror': 'https://b.test'}),
        'https://b.test');
    for (final url in [
      'https://a.test.evil',
      'http://bad.test',
      'https://127.0.0.1'
    ]) {
      expect(() => resolveEffectiveBaseUrl(a, {'_mirror': url}),
          throwsFormatException);
    }
    await store.removeSource(a);
    expect(storage.values, isEmpty);
    await store.write(a, 'token', 'sample');
    final adult = source('one', 'adult');
    await store.write(adult, 'token', 'sample');
    await store.revokeNsfw([adult, a]);
    expect(storage.values, hasLength(1));
    expect(await store.read(adult, 'token'), isNull);
    expect(await store.read(a, 'token'), 'sample');
    await store.reset(a);
    final locked = PluginSourceSettingsStore(
        await SharedPreferences.getInstance(),
        storage: storage);
    await expectLater(locked.write(a, 'token', 'sample'), throwsStateError);
    expect(storage.values, isEmpty);
  });
}
