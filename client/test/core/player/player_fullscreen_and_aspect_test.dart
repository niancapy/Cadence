import 'package:cadence_client/core/player/player_fullscreen_adapter.dart';
import 'package:cadence_client/core/player/video_aspect_mode.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('duplicate requests coalesce and dispose during entry exits last',
      (tester) async {
    const channel = MethodChannel('com.alexmercerind/media_kit_video');
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call.method);
      return null;
    });
    final PlayerFullscreenAdapter adapter = MediaKitFullscreenAdapter();
    await adapter.exitFullscreen();
    final entering = adapter.toggleFullscreen();
    expect(adapter.isFullscreen, isTrue);
    final duplicate = adapter.enterFullscreen();
    await adapter.toggleFullscreen();
    await Future.wait([entering, duplicate, adapter.exitFullscreen()]);
    expect(adapter.isFullscreen, isFalse);
    expect(
        calls, ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen']);
  });

  test('five modes wrap and fixed ratios fit both viewport orientations', () {
    const wide = Size(1600, 900);
    const tall = Size(320, 700);
    var mode = VideoAspectMode.contain;
    for (final fit in [BoxFit.contain, BoxFit.cover, BoxFit.fill]) {
      expect(mode.boxFit, fit);
      expect(mode.computeViewportSize(tall), tall);
      mode = mode.next;
    }
    expect(mode.label, '16:9');
    expect(mode.computeViewportSize(tall), const Size(320, 180));
    expect(mode.computeViewportSize(wide), wide);
    mode = mode.next;
    expect(mode.label, '4:3');
    expect(mode.computeViewportSize(wide), const Size(1200, 900));
    expect(mode.computeViewportSize(tall), const Size(320, 240));
    expect(mode.next, VideoAspectMode.contain);
    expect(mode.next.computeViewportSize(wide), wide);
  });
}
