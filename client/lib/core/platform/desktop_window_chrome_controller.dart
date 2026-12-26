import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One channel owner per native window. Attach with the player's stop callback
/// when the app starts, and detach before disposing the player.
class DesktopWindowChromeController extends ChangeNotifier {
  static final shared = DesktopWindowChromeController();
  static const _channel = MethodChannel('cadence/window_chrome');

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  bool _maximized = false;
  bool _fullscreen = false;
  bool _closing = false;
  int _revision = 0;
  Brightness? _brightness;
  Future<void> Function()? _onCloseRequested;

  bool get isMaximized => _maximized;
  bool get isFullscreen => _fullscreen;

  void attach({Future<void> Function()? onCloseRequested}) {
    _onCloseRequested = onCloseRequested;
    _channel.setMethodCallHandler(_handleCall);
    unawaited(refreshWindowState());
  }

  void detach() {
    _channel.setMethodCallHandler(null);
    _onCloseRequested = null;
    _maximized = false;
    _fullscreen = false;
    _closing = false;
    _brightness = null;
    _revision++;
  }

  Future<void> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'windowStateChanged':
        final state = call.arguments as Map;
        _revision++;
        // Native fullscreen can also be initiated outside the Flutter frame.
        _update(state['isMaximized'] as bool,
            state['isFullscreen'] as bool? ?? _fullscreen);
      case 'closeRequested':
        await requestClose();
      default:
        throw MissingPluginException(call.method);
    }
  }

  void _update(bool maximized, bool fullscreen) {
    if (maximized == _maximized && fullscreen == _fullscreen) return;
    _maximized = maximized;
    _fullscreen = fullscreen;
    notifyListeners();
  }

  Future<void> _readMaximized(String method) async {
    final revision = ++_revision;
    try {
      final value = await _channel.invokeMethod<bool>(method);
      // A newer native notification or detach supersedes an outstanding reply.
      if (value != null && revision == _revision) _update(value, _fullscreen);
    } on MissingPluginException {
      // No native chrome handler registered (e.g. headless test or Linux stub).
    }
  }

  Future<void> refreshWindowState() => _readMaximized('isMaximized');

  Future<void> startDragging() async {
    try {
      await _channel.invokeMethod<void>('startDragging');
    } on MissingPluginException {
      // No native chrome handler registered.
    }
  }

  Future<void> minimize() async {
    try {
      await _channel.invokeMethod<void>('minimize');
    } on MissingPluginException {
      // No native chrome handler registered.
    }
  }

  Future<void> toggleMaximize() => _readMaximized('toggleMaximize');

  Future<void> requestClose() async {
    if (_closing) return;
    _closing = true;
    try {
      // A title-bar click has no native WM_CLOSE timer yet.
      await _onCloseRequested?.call().timeout(const Duration(milliseconds: 600),
          onTimeout: () =>
              debugPrint('Cadence: window close cleanup timed out'));
    } finally {
      try {
        await _channel.invokeMethod<void>('close');
      } on MissingPluginException {
        _closing = false;
      } on PlatformException {
        _closing = false;
        rethrow;
      }
    }
  }

  Future<void> setFullscreen(bool enabled) async {
    final previous = _fullscreen;
    _update(_maximized, enabled);
    try {
      await _channel
          .invokeMethod<void>('setFullscreenFlag', {'fullscreen': enabled});
      if (!enabled) await refreshWindowState();
    } on MissingPluginException {
      // No native chrome handler registered.
    } on PlatformException {
      _update(_maximized, previous);
      rethrow;
    }
  }

  Future<void> syncBrightness(Brightness brightness) async {
    if (_brightness == brightness) return;
    _brightness = brightness;
    try {
      await _channel.invokeMethod<void>('setBrightness', {
        'isDark': brightness == Brightness.dark,
      });
    } on MissingPluginException {
      // No native chrome handler registered.
    }
  }
}
