import 'package:flutter/foundation.dart'
    show ChangeNotifier, Listenable, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:media_kit_video/media_kit_video.dart';

import '../platform/desktop_window_chrome_controller.dart';

abstract class PlayerFullscreenAdapter {
  bool get isFullscreen;
  bool get isTransitioning => false;
  Listenable? get changes => null;
  Future<void> enterFullscreen();
  Future<void> exitFullscreen();
  Future<void> toggleFullscreen() =>
      isFullscreen ? exitFullscreen() : enterFullscreen();
  void dispose() {}
}

class _FullscreenNotifier extends ChangeNotifier {
  void emit() => notifyListeners();
}

/// media_kit_video handles the desktop window and mobile SystemChrome
/// orientation/overlay restoration without pushing another Video route.
///
/// On desktop, invokes `com.alexmercerind/media_kit_video` directly so
/// [PlatformException] is observed (instead of swallowed by
/// `defaultEnterNativeFullscreen`), keeps [DesktopWindowChromeController]
/// strictly synchronized on failures, and observes external OS fullscreen
/// exits pushed via `windowStateChanged`.
class MediaKitFullscreenAdapter extends PlayerFullscreenAdapter {
  static const _mediaKitChannel =
      MethodChannel('com.alexmercerind/media_kit_video');

  final DesktopWindowChromeController _chrome;
  final _FullscreenNotifier _changes = _FullscreenNotifier();
  bool _fullscreen = false;
  bool _disposed = false;
  int _inFlight = 0;
  int _requestSeq = 0;
  Future<void> _transition = Future.value();

  MediaKitFullscreenAdapter({DesktopWindowChromeController? chrome})
      : _chrome = chrome ?? DesktopWindowChromeController.shared {
    if (DesktopWindowChromeController.supported) {
      _fullscreen = _chrome.isFullscreen;
      _chrome.addListener(_onChromeChanged);
    }
  }

  static bool get _isDesktopNative =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  @override
  bool get isFullscreen => _fullscreen;

  @override
  bool get isTransitioning => _inFlight > 0;

  @override
  Listenable get changes => _changes;

  void _onChromeChanged() {
    if (_disposed || _inFlight > 0) return;
    if (_chrome.isFullscreen != _fullscreen) {
      _fullscreen = _chrome.isFullscreen;
      _changes.emit();
    }
  }

  void _emitIfAlive() {
    if (!_disposed) _changes.emit();
  }

  @override
  Future<void> enterFullscreen() => _setFullscreen(true);

  @override
  Future<void> exitFullscreen() => _setFullscreen(false);

  Future<void> _setFullscreen(bool enabled) {
    if (_fullscreen == enabled) return _transition;
    // A dispose during entry must still restore the window after entry finishes.
    _fullscreen = enabled;
    final seq = ++_requestSeq;
    _inFlight++;
    _emitIfAlive();
    final previous = _transition.catchError((Object _) {});
    return _transition = previous.then((_) async {
      try {
        if (_isDesktopNative) {
          await _runDesktopTransition(enabled, seq);
        } else {
          if (enabled) {
            await defaultEnterNativeFullscreen();
          } else {
            await defaultExitNativeFullscreen();
          }
        }
      } finally {
        _inFlight--;
        if (!_disposed && _inFlight == 0) {
          if (DesktopWindowChromeController.supported &&
              seq == _requestSeq &&
              _chrome.isFullscreen != _fullscreen) {
            _fullscreen = _chrome.isFullscreen;
          }
          _emitIfAlive();
        }
      }
    });
  }

  Future<void> _runDesktopTransition(bool enabled, int seq) async {
    final method = enabled
        ? 'Utils.EnterNativeFullscreen'
        : 'Utils.ExitNativeFullscreen';
    try {
      await _mediaKitChannel.invokeMethod<void>(method);
    } on MissingPluginException {
      // Headless environment without media_kit_video plugin registered.
    } on PlatformException {
      if (seq == _requestSeq) {
        _fullscreen = !enabled;
        _emitIfAlive();
      }
      return;
    }

    if (!DesktopWindowChromeController.supported) return;
    try {
      await _chrome.setFullscreen(enabled);
    } on PlatformException {
      if (enabled) {
        // Roll back native fullscreen so title bar and window stay consistent.
        try {
          await _mediaKitChannel
              .invokeMethod<void>('Utils.ExitNativeFullscreen');
        } on Object {
          // Best-effort rollback.
        }
        if (seq == _requestSeq) {
          _fullscreen = false;
          _emitIfAlive();
        }
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _chrome.removeListener(_onChromeChanged);
    _changes.dispose();
  }
}
