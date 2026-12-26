import 'package:media_kit_video/media_kit_video.dart';

import '../platform/desktop_window_chrome_controller.dart';

abstract class PlayerFullscreenAdapter {
  bool get isFullscreen;
  Future<void> enterFullscreen();
  Future<void> exitFullscreen();
  Future<void> toggleFullscreen() =>
      isFullscreen ? exitFullscreen() : enterFullscreen();
}

/// media_kit_video handles the desktop window and mobile SystemChrome
/// orientation/overlay restoration without pushing another Video route.
class MediaKitFullscreenAdapter extends PlayerFullscreenAdapter {
  bool _fullscreen = false;
  Future<void> _transition = Future.value();

  @override
  bool get isFullscreen => _fullscreen;

  @override
  Future<void> enterFullscreen() => _setFullscreen(true);

  @override
  Future<void> exitFullscreen() => _setFullscreen(false);

  Future<void> _setFullscreen(bool enabled) {
    if (_fullscreen == enabled) return _transition;
    // A dispose during entry must still restore the window after entry finishes.
    _fullscreen = enabled;
    return _transition = _transition.then((_) async {
      if (enabled) {
        if (DesktopWindowChromeController.supported) {
          await DesktopWindowChromeController.shared.setFullscreen(true);
        }
        try {
          await defaultEnterNativeFullscreen();
        } catch (_) {
          if (DesktopWindowChromeController.supported) {
            await DesktopWindowChromeController.shared.setFullscreen(false);
          }
          rethrow;
        }
      } else {
        await defaultExitNativeFullscreen();
        if (DesktopWindowChromeController.supported) {
          await DesktopWindowChromeController.shared.setFullscreen(false);
        }
      }
    });
  }
}
