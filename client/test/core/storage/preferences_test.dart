import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/player/video_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({
        'cadence_sync_server_url_v1': ' https://relay.test/cadence/// ',
        'cadence_sync_nickname_v1': '小葵',
        'cadence_comic_library': 'existing',
      }));

  test('room preferences keep legacy keys and permit clearing the relay',
      () async {
    final controller = RoomPreferencesController();
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.value.serverBaseUrl, 'https://relay.test/cadence');
    expect(controller.value.nickname, '小葵');
    expect(controller.value.duoIntimateEffectsEnabled, isTrue);
    for (final invalid in [
      'ftp://relay.test',
      'http://',
      'https://a b',
      'https://relay.test/?a=1'
    ]) {
      await expectLater(
          controller.update(controller.value.copyWith(serverBaseUrl: invalid)),
          throwsFormatException);
    }
    const store = RoomPreferencesStore();
    expect((await store.load()).serverBaseUrl, 'https://relay.test/cadence');
    await controller.update(const RoomPreferences(
        serverBaseUrl: '', nickname: '  ', duoIntimateEffectsEnabled: false));
    final saved = await store.load();
    expect(saved.serverBaseUrl, '');
    expect(saved.nickname, '念念');
    expect(saved.duoIntimateEffectsEnabled, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('cadence_sync_server_url_v1'), '');
    expect(prefs.getString('cadence_sync_nickname_v1'), '念念');
    expect(prefs.getBool('cadence_duo_intimate_effects_v1'), isFalse);
    expect(prefs.getString('cadence_comic_library'), 'existing');
  });

  test(
      'video defaults, validation and reset are independent of room and comic settings',
      () async {
    final controller = VideoPreferencesController();
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.value.defaultSpeed, 1);
    expect(controller.value.seekStepSeconds, 10);
    await controller.update(const VideoPreferences(
        defaultSpeed: 1.25,
        autoPlayNextEpisode: false,
        rememberSoloProgress: false,
        seekStepSeconds: 30,
        autoHideHud: false));
    const store = VideoPreferencesStore();
    await expectLater(store.save(const VideoPreferences(defaultSpeed: 3)),
        throwsFormatException);
    await expectLater(store.save(const VideoPreferences(seekStepSeconds: 7)),
        throwsFormatException);
    final saved = await store.load();
    expect(saved.defaultSpeed, 1.25);
    expect(saved.autoPlayNextEpisode, isFalse);
    expect(saved.rememberSoloProgress, isFalse);
    expect(saved.seekStepSeconds, 30);
    expect(saved.autoHideHud, isFalse);
    await controller.reset();
    final defaults = await store.load();
    expect(defaults.autoPlayNextEpisode, isTrue);
    expect(defaults.rememberSoloProgress, isTrue);
    expect(defaults.autoHideHud, isTrue);
    expect(defaults.defaultSpeed, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('cadence_sync_nickname_v1'), '小葵');
    expect(prefs.getString('cadence_comic_library'), 'existing');
  });
}
