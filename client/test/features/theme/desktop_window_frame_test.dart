import 'dart:async';

import 'package:cadence_client/core/platform/desktop_window_chrome_controller.dart';
import 'package:cadence_client/theme/apple_hig_widgets.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/desktop_window_frame.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cadence/window_chrome');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final bar = find.byKey(const ValueKey('desktop_title_bar'));
  final frame = find.byKey(const ValueKey('desktop_window_frame'));
  final dragArea = find.byKey(const ValueKey('desktop_title_bar_drag_area'));
  final minimize = find.byKey(const ValueKey('desktop_window_minimize_btn'));
  final maximize = find.byKey(const ValueKey('desktop_window_maximize_btn'));
  final close = find.byKey(const ValueKey('desktop_window_close_btn'));
  late DesktopWindowChromeController controller;

  setUp(() {
    controller = DesktopWindowChromeController();
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'isMaximized' => false,
        'toggleMaximize' => true,
        _ => null,
      };
    });
  });

  tearDown(() {
    controller.detach();
    controller.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> native(String method, [Map<String, bool>? args]) async {
    final response = await messenger.handlePlatformMessage(channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, args)), null);
    channel.codec.decodeEnvelope(response!);
  }

  Widget app({bool? enabled = true, bool dark = false, Widget? home}) {
    return MaterialApp(
      theme: dark ? buildCadenceDarkTheme() : buildCadenceLightTheme(),
      builder: (context, child) => DesktopWindowFrame(
        controller: controller,
        forceEnabled: enabled,
        child: child!,
      ),
      home: home ?? const SizedBox.expand(key: ValueKey('page')),
    );
  }

  testWidgets('desktop chrome uses 38dp and three 44dp controls',
      (tester) async {
    await tester.pumpWidget(app(enabled: null));
    expect(frame, findsOneWidget);
    expect(tester.getSize(bar), const Size(800, 38));
    expect(tester.getSize(dragArea), const Size(668, 38));
    expect(find.text('Cadence'), findsOneWidget);
    expect(find.byType(AppleHairlineDivider), findsOneWidget);
    for (final button in [minimize, maximize, close]) {
      expect(tester.getSize(button), const Size(44, 38));
    }
    expect(tester.getTopLeft(find.byType(Navigator)).dy, 38);
    expect(find.byTooltip('最小化'), findsOneWidget);
    expect(find.byTooltip('最大化'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);
  },
      variant: TargetPlatformVariant(const {
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.linux,
      }));

  testWidgets('mobile preserves full viewport and 48dp system padding',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);
    await tester.pumpWidget(app(enabled: null));
    expect(frame, findsNothing);
    expect(bar, findsNothing);
    final page = find.byKey(const ValueKey('page'));
    expect(tester.getRect(page), const Rect.fromLTWH(0, 0, 390, 844));
    expect(MediaQuery.viewPaddingOf(tester.element(page)).bottom, 48);
    expect(MediaQuery.paddingOf(tester.element(page)).bottom, 48);
    expect(calls, isEmpty);
  },
      variant: TargetPlatformVariant(
          const {TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets(
      'drag and double tap occupy the blank area, native changes update controls',
      (tester) async {
    controller.attach();
    await tester.pumpWidget(app());
    expect(calls.first.method, 'isMaximized');
    await tester.drag(dragArea, const Offset(80, 0));
    expect(calls.last.method, 'startDragging');
    await tester.tap(dragArea);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(dragArea);
    await tester.pumpAndSettle();
    expect(calls.last.method, 'toggleMaximize');
    expect(find.byTooltip('还原'), findsOneWidget);
    expect(find.byIcon(Icons.filter_none_rounded), findsOneWidget);
    await native('windowStateChanged', {'isMaximized': false});
    await tester.pump();
    expect(find.byTooltip('最大化'), findsOneWidget);
    expect(find.byIcon(Icons.crop_square_rounded), findsOneWidget);
    await tester.tap(minimize);
    await tester.tap(maximize);
    await tester.pumpAndSettle();
    expect(calls.skip(calls.length - 2).map((c) => c.method),
        ['minimize', 'toggleMaximize']);
    expect(find.byTooltip('还原'), findsOneWidget);
  });

  testWidgets('native state supersedes a late startup reply', (tester) async {
    final startup = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (call) => startup.future);
    controller.attach();
    await native('windowStateChanged', {'isMaximized': true});
    startup.complete(false);
    await tester.pump();
    expect(controller.isMaximized, isTrue);
  });

  testWidgets('native and Flutter fullscreen preserve Navigator and page State',
      (tester) async {
    controller.attach();
    var builds = 0;
    const key = ValueKey('video');
    await tester.pumpWidget(app(
        home: StatefulBuilder(
            key: key,
            builder: (_, __) {
              builds++;
              return const SizedBox.expand();
            })));
    final video = tester.state(find.byKey(key));
    final navigator = tester.state(find.byType(Navigator));
    await controller.setFullscreen(true);
    await tester.pump();
    expect(calls.last.method, 'setFullscreenFlag');
    expect(calls.last.arguments, {'fullscreen': true});
    expect(bar, findsNothing);
    expect(tester.getSize(find.byType(Navigator)), const Size(800, 600));
    await controller.setFullscreen(false);
    await tester.pump();
    expect(calls[calls.length - 2].arguments, {'fullscreen': false});
    expect(calls.last.method, 'isMaximized');
    expect(bar, findsOneWidget);
    for (final fullscreen in [true, false]) {
      await native('windowStateChanged',
          {'isMaximized': true, 'isFullscreen': fullscreen});
      await tester.pump();
      expect(bar, fullscreen ? findsNothing : findsOneWidget);
      expect(tester.state(find.byType(Navigator)), same(navigator));
      expect(tester.state(find.byKey(key)), same(video));
    }
    expect(builds, 1);
    expect(find.byTooltip('还原'), findsOneWidget);
  });

  testWidgets(
      'light and OLED panel, native brightness, red hover and white close icon',
      (tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    for (final dark in [false, true]) {
      await tester.pumpWidget(app(dark: dark));
      await tester.pumpAndSettle();
      expect(tester.widget<Material>(bar).color,
          dark ? const Color(0xff161618) : const Color(0xfff9f9fb));
      expect(calls.last.method, 'setBrightness');
      expect(calls.last.arguments, {'isDark': dark});
      await mouse.moveTo(tester.getCenter(close));
      await tester.pumpAndSettle();
      final background =
          find.descendant(of: close, matching: find.byType(Material));
      expect(tester.widget<Material>(background).color,
          dark ? const Color(0xffff453a) : const Color(0xffff3b30));
      expect(
          IconTheme.of(tester.element(find.byIcon(Icons.close_rounded))).color,
          Colors.white);
      await mouse.moveTo(const Offset(100, 120));
      await tester.pumpAndSettle();
    }
    expect(calls.length, 2);
  });

  testWidgets('0x0 and small prewarm recover into all four viewports',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final size in const [
      Size.zero,
      Size(10, 10),
      Size(259, 300),
      Size(300, 119),
      Size(390, 844),
      Size(844, 390),
      Size(768, 1024),
      Size(1280, 800),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(app());
      expect(tester.takeException(), isNull, reason: '$size');
      if (size.width < 260 || size.height < 120) {
        expect(bar, findsNothing);
      } else {
        expect(tester.getSize(bar), Size(size.width, 38));
        expect(tester.getTopRight(close).dx, size.width);
      }
    }
  });

  testWidgets('close button and concurrent Alt+F4 await a single stop',
      (tester) async {
    final stopped = Completer<void>();
    var stops = 0;
    controller.attach(onCloseRequested: () {
      stops++;
      return stopped.future;
    });
    await tester.pumpWidget(app());
    await tester.tap(close);
    await native('closeRequested');
    expect(stops, 1);
    expect(calls.map((c) => c.method), isNot(contains('close')));
    stopped.complete();
    await tester.pump();
    expect(calls.where((c) => c.method == 'close'), hasLength(1));
  });

  testWidgets('native close alone stops before acknowledging', (tester) async {
    controller.attach(onCloseRequested: () async {
      calls.add(const MethodCall('stop'));
    });
    await native('closeRequested');
    expect(calls.map((c) => c.method), ['isMaximized', 'stop', 'close']);
  });

  testWidgets('title-bar close bounds a stalled cleanup at 600ms',
      (tester) async {
    controller.attach(onCloseRequested: () => Completer<void>().future);
    await tester.pumpWidget(app());
    await tester.tap(close);
    await tester.pump(const Duration(milliseconds: 599));
    expect(calls.last.method, isNot('close'));
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls.last.method, 'close');
  });

  testWidgets(
      'P1-4: window control buttons span [width-132, width]x[0, 38] and inner edges (right-3,19) and (right-66,3) activate close/maximize',
      (tester) async {
    controller.attach();
    await tester.pumpWidget(app());
    const width = 800.0;
    expect(tester.getRect(minimize), const Rect.fromLTWH(width - 132, 0, 44, 38));
    expect(tester.getRect(maximize), const Rect.fromLTWH(width - 88, 0, 44, 38));
    expect(tester.getRect(close), const Rect.fromLTWH(width - 44, 0, 44, 38));

    // Inner top edge of maximize button (right - 66, top + 3)
    await tester.tapAt(const Offset(width - 66, 3));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'toggleMaximize');

    // Inner right edge of close button (right - 3, top + 19)
    await tester.tapAt(const Offset(width - 3, 19));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'close');
  });
}
