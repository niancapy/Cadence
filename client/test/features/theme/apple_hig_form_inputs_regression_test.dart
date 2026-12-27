import 'package:cadence_client/core/config/room_preferences.dart';
import 'package:cadence_client/core/plugin/plugin_repository_service.dart';
import 'package:cadence_client/core/protocol/ws_models.dart';
import 'package:cadence_client/features/comic/comic_reader_adapter.dart';
import 'package:cadence_client/features/comic/comic_ui_models.dart';
import 'package:cadence_client/features/comic/widgets/comic_reader_hud.dart';
import 'package:cadence_client/features/home/widgets/plugin_hub_sheet.dart';
import 'package:cadence_client/features/home/widgets/space_cards.dart';
import 'package:cadence_client/features/plugins/plugin_hub_controller.dart';
import 'package:cadence_client/features/plugins/widgets/guoapp_import_sheet.dart';
import 'package:cadence_client/features/rooms/widgets/party_room_sheets.dart';
import 'package:cadence_client/features/rooms/widgets/room_modals.dart';
import 'package:cadence_client/features/watch_room/widgets/hot_promote_sheet.dart';
import 'package:cadence_client/theme/apple_hig_widgets.dart';
import 'package:cadence_client/theme/cadence_theme.dart';
import 'package:cadence_client/theme/material_compat.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/test_runtime.dart';
import '../../fixtures/demo_comic_fixtures.dart';

Widget _wrapViewport({
  required Widget child,
  required Brightness brightness,
  double textScale = 1.3,
}) {
  return MaterialApp(
    theme: buildCadenceLightTheme(SessionMode.solo),
    darkTheme: buildCadenceDarkTheme(SessionMode.solo),
    themeMode:
        brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    builder: (context, appChild) {
      final mq = MediaQuery.of(context);
      return MediaQuery(
        data: mq.copyWith(textScaler: TextScaler.linear(textScale)),
        child: appChild!,
      );
    },
    home: child,
  );
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

/// Verifies strict geometric boundaries for every [AppleGroupedTextField]
/// inside an [AppleGroupedSection]:
/// - Every static label Rect sits strictly inside the grouped card (`>= +4dp`)
///   so rounded card clipping can never slice off the top of the caption.
/// - Every subsequent field's label sits strictly below its preceding
///   [AppleHairlineDivider] (`>= +4dp`) so hairlines never cross the caption.
/// - Every inner [TextField] disables borders and fill.
void _assertGroupedSectionGeometry(
  WidgetTester tester, {
  required Finder sectionFinder,
  required List<String> expectedLabels,
  required String contextLabel,
}) {
  expect(sectionFinder, findsOneWidget, reason: contextLabel);

  final cardMaterialFinder = find.descendant(
    of: sectionFinder,
    matching: find.byWidgetPredicate(
      (w) => w is Material && w.clipBehavior == Clip.antiAlias,
    ),
  );
  expect(cardMaterialFinder, findsOneWidget, reason: contextLabel);
  final cardRect = tester.getRect(cardMaterialFinder);

  final fieldFinders = find.descendant(
    of: sectionFinder,
    matching: find.byType(AppleGroupedTextField),
  );
  expect(
    fieldFinders,
    findsNWidgets(expectedLabels.length),
    reason: '$contextLabel grouped field count',
  );

  final dividerFinder = find.descendant(
    of: sectionFinder,
    matching: find.byType(AppleHairlineDivider),
  );
  expect(
    dividerFinder,
    findsNWidgets(expectedLabels.length - 1),
    reason: '$contextLabel hairline divider count',
  );
  final dividerRects = [
    for (var i = 0; i < expectedLabels.length - 1; i++)
      tester.getRect(dividerFinder.at(i)),
  ];

  for (var i = 0; i < expectedLabels.length; i++) {
    final fieldFinder = fieldFinders.at(i);
    final labelTextFinder = find.descendant(
      of: fieldFinder,
      matching: find.text(expectedLabels[i]),
    );
    expect(
      labelTextFinder,
      findsOneWidget,
      reason: '$contextLabel label "${expectedLabels[i]}"',
    );
    final labelRect = tester.getRect(labelTextFinder);
    expect(
      labelRect.top,
      greaterThanOrEqualTo(cardRect.top + 4),
      reason:
          '$contextLabel field #$i ("${expectedLabels[i]}") label clipped at top '
          '(labelTop=${labelRect.top}, cardTop=${cardRect.top})',
    );
    expect(
      labelRect.bottom,
      lessThanOrEqualTo(cardRect.bottom),
      reason:
          '$contextLabel field #$i ("${expectedLabels[i]}") label exceeds card bottom',
    );

    if (i > 0) {
      final prevDivider = dividerRects[i - 1];
      expect(
        labelRect.top,
        greaterThanOrEqualTo(prevDivider.bottom + 4),
        reason:
            '$contextLabel field #$i ("${expectedLabels[i]}") label intersects hairline divider '
            '(labelTop=${labelRect.top}, dividerBottom=${prevDivider.bottom})',
      );
    }

    final innerTextField = tester.widget<TextField>(
      find.descendant(of: fieldFinder, matching: find.byType(TextField)),
    );
    final decoration = innerTextField.decoration!;
    expect(decoration.filled, isFalse, reason: '$contextLabel filled:false');
    expect(decoration.border, InputBorder.none, reason: '$contextLabel border');
    expect(
      decoration.enabledBorder,
      InputBorder.none,
      reason: '$contextLabel enabledBorder',
    );
    expect(
      decoration.focusedBorder,
      InputBorder.none,
      reason: '$contextLabel focusedBorder',
    );
    expect(decoration.labelText, isNull, reason: '$contextLabel no floating label');
    expect(
      decoration.floatingLabelBehavior,
      FloatingLabelBehavior.never,
      reason: '$contextLabel floatingLabelBehavior.never',
    );
  }
}

void _assertStandaloneFieldGeometry(
  WidgetTester tester, {
  required Finder fieldFinder,
  required String expectedLabel,
  required String contextLabel,
}) {
  expect(fieldFinder, findsOneWidget, reason: '$contextLabel field present');

  final textFieldFinder = find.descendant(
    of: fieldFinder,
    matching: find.byType(TextField),
  );
  expect(textFieldFinder, findsOneWidget, reason: '$contextLabel inner TextField');

  // Static label must be a Text outside the inner TextField (above it).
  final allLabelTexts = find.descendant(
    of: fieldFinder,
    matching: find.text(expectedLabel),
  );
  final innerTextFieldElement = tester.element(textFieldFinder);
  final staticLabelElements = allLabelTexts.evaluate().where((el) {
    var insideTextField = false;
    el.visitAncestorElements((ancestor) {
      if (ancestor == innerTextFieldElement) {
        insideTextField = true;
        return false;
      }
      return true;
    });
    return !insideTextField;
  }).toList();

  expect(
    staticLabelElements.length,
    1,
    reason: '$contextLabel static label outside TextField',
  );

  final labelBox = staticLabelElements.single.renderObject! as RenderBox;
  final labelTopLeft = labelBox.localToGlobal(Offset.zero);
  final labelRect = labelTopLeft & labelBox.size;
  final inputRect = tester.getRect(textFieldFinder);

  expect(
    labelRect.bottom,
    lessThanOrEqualTo(inputRect.top),
    reason:
        '$contextLabel static label "$expectedLabel" must sit strictly above filled input '
        '(labelBottom=${labelRect.bottom}, inputTop=${inputRect.top})',
  );

  final tf = tester.widget<TextField>(textFieldFinder);
  expect(tf.decoration?.labelText, isNull, reason: '$contextLabel no labelText');
  expect(
    tf.decoration?.floatingLabelBehavior,
    FloatingLabelBehavior.never,
    reason: '$contextLabel floatingLabelBehavior.never',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AppleGroupedTextField & AppleStandaloneTextField unit behavior', () {
    testWidgets(
      'AppleGroupedTextField transitions label color on focus/error and forwards fieldKey',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final controller = TextEditingController(text: '初始值');
        final focusNode = FocusNode();
        String? currentError;
        late StateSetter rebuild;
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          _wrapViewport(
            brightness: Brightness.light,
            textScale: 1.0,
            child: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.all(16),
                    child: AppleGroupedSection(
                      children: [
                        AppleGroupedTextField(
                          fieldKey: const ValueKey('unit_grouped_input'),
                          controller: controller,
                          focusNode: focusNode,
                          label: '服务器地址',
                          hintText: 'https://sync.example',
                          helperText: '支持反向代理子路径',
                          errorText: currentError,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final cs = Theme.of(
          tester.element(find.byType(AppleGroupedTextField)),
        ).colorScheme;

        Text labelWidget() => tester.widget<Text>(find.text('服务器地址'));

        // Unfocused: onSurfaceVariant + helper visible
        expect(labelWidget().style?.color, cs.onSurfaceVariant);
        expect(labelWidget().style?.fontSize, 12.5);
        expect(labelWidget().style?.fontWeight, FontWeight.w500);
        expect(find.text('支持反向代理子路径'), findsOneWidget);

        // Focused: primary (focus notification fires on microtask -> rebuilds on next pump)
        focusNode.requestFocus();
        await tester.pumpAndSettle();
        expect(labelWidget().style?.color, cs.primary);

        // enterText via forwarded fieldKey
        await tester.enterText(
          find.byKey(const ValueKey('unit_grouped_input')),
          'https://cadence.example/sync',
        );
        expect(controller.text, 'https://cadence.example/sync');

        // Error state replaces helper text & tints caption with error color
        rebuild(() => currentError = '地址格式不正确');
        await tester.pump();
        expect(labelWidget().style?.color, cs.error);
        expect(find.text('地址格式不正确'), findsOneWidget);
        expect(find.text('支持反向代理子路径'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Grouped form geometric regression matrix (390x844 & 320x568, 1.3x, Light/Dark)', () {
    const viewports = [Size(390, 844), Size(320, 568)];
    const brightnesses = [Brightness.light, Brightness.dark];

    for (final size in viewports) {
      for (final brightness in brightnesses) {
        final tag = '${size.width.toInt()}x${size.height.toInt()} ${brightness.name}';

        testWidgets('SyncConnectionDialog geometry, enterText & error ($tag)', (tester) async {
          _setViewport(tester, size);
          final prefs = RoomPreferencesController();
          await prefs.load();
          addTearDown(prefs.dispose);

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: SyncConnectionDialog(
                    initialServerUrl: 'https://sync.cadence.test/subpath',
                    initialNickname: '测试用户',
                    preferences: prefs,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          _assertGroupedSectionGeometry(
            tester,
            sectionFinder: find.byType(AppleGroupedSection),
            expectedLabels: const ['同步服务器地址', '默认昵称'],
            contextLabel: 'SyncConnectionDialog ($tag)',
          );

          // Invalid URL displays error cleanly without overflow
          await tester.enterText(
            find.byKey(const ValueKey('sync_server_url_input')),
            'ftp://invalid-scheme',
          );
          await tester.enterText(
            find.byKey(const ValueKey('sync_nickname_input')),
            '新昵称',
          );
          await tester.tap(find.byKey(const ValueKey('sync_settings_save_btn')));
          await tester.pumpAndSettle();

          expect(find.textContaining('http'), findsWidgets);
          expect(tester.takeException(), isNull);
        });

        testWidgets('CreateRoomDialog (Party 3 fields) geometry, enterText & error ($tag)', (tester) async {
          _setViewport(tester, size);

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: const Scaffold(
                body: Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: CreateRoomDialog(
                    initialNickname: '房主小明',
                    initialMode: SessionMode.partyRoom,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final inputSection = find.ancestor(
            of: find.byKey(const ValueKey('create_room_name_input')),
            matching: find.byType(AppleGroupedSection),
          );
          _assertGroupedSectionGeometry(
            tester,
            sectionFinder: inputSection,
            expectedLabels: const ['房间名（可选）', '房间描述（可选）', '你的昵称'],
            contextLabel: 'CreateRoomDialog ($tag)',
          );

          await tester.enterText(
            find.byKey(const ValueKey('create_room_name_input')),
            'https://not-allowed.test',
          );
          await tester.enterText(
            find.byKey(const ValueKey('create_room_desc_input')),
            '周末追番场',
          );
          await tester.enterText(
            find.byKey(const ValueKey('create_room_nickname_input')),
            '阿明',
          );
          await tester.tap(find.byKey(const ValueKey('create_room_submit_btn')));
          await tester.pumpAndSettle();

          expect(find.textContaining('40 字以内'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });

        testWidgets('JoinRoomDialog (autofocus + prefilled) geometry & enterText ($tag)', (tester) async {
          _setViewport(tester, size);

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: const Scaffold(
                body: Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: JoinRoomDialog(initialNickname: '伴侣小红'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          _assertGroupedSectionGeometry(
            tester,
            sectionFinder: find.byType(AppleGroupedSection),
            expectedLabels: const ['6 位邀请码 / 房间码', '你的昵称'],
            contextLabel: 'JoinRoomDialog ($tag)',
          );

          await tester.enterText(
            find.byKey(const ValueKey('join_room_code_input')),
            '482910',
          );
          await tester.enterText(
            find.byKey(const ValueKey('join_room_nickname_input')),
            '小红',
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        });

        testWidgets('PartyRoomManagementPanel settings tab geometry, enterText & error ($tag)', (tester) async {
          _setViewport(tester, size);

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: Scaffold(
                body: PartyRoomManagementPanel(
                  roomName: '周五动画之夜',
                  roomDescription: '大家一起追新番',
                  controlMode: 'CO_CONTROL',
                  isLocked: false,
                  ownerId: 'dev_owner',
                  presenterId: 'dev_owner',
                  myDeviceId: 'dev_owner',
                  isOwner: true,
                  isPresenter: true,
                  canManageRoom: true,
                  canTransferPresenter: true,
                  isSidePanel: false,
                  initialTab: PartyManageTab.settings,
                  members: const [
                    PartyRoomMemberItem(
                      deviceId: 'dev_owner',
                      nickname: '房主',
                      colorHex: '#007AFF',
                      isOnline: true,
                      statusLabel: '在线',
                      isOwner: true,
                      isPresenter: true,
                    ),
                  ],
                  onClose: () {},
                  onUpdateRoomSettings: ({spaceName, description, controlMode}) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final inputSection = find.ancestor(
            of: find.byKey(const ValueKey('party_settings_name_input')),
            matching: find.byType(AppleGroupedSection),
          );
          _assertGroupedSectionGeometry(
            tester,
            sectionFinder: inputSection,
            expectedLabels: const ['房间名', '房间描述（可选）'],
            contextLabel: 'PartyRoomManagementPanel ($tag)',
          );

          await tester.enterText(
            find.byKey(const ValueKey('party_settings_name_input')),
            '',
          );
          await tester.enterText(
            find.byKey(const ValueKey('party_settings_desc_input')),
            '更新后的简介',
          );
          final saveBtn = find.byKey(const ValueKey('party_settings_save_btn'));
          await tester.ensureVisible(saveBtn);
          await tester.pumpAndSettle();
          await tester.tap(saveBtn);
          await tester.pumpAndSettle();

          expect(find.textContaining('1–40 字纯文本'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('Standalone form regression (empty & prefilled, 390x844 & 320x568, 1.3x)', () {
    for (final size in const [Size(390, 844), Size(320, 568)]) {
      for (final brightness in const [Brightness.light, Brightness.dark]) {
        final tag = '${size.width.toInt()}x${size.height.toInt()} ${brightness.name}';

        testWidgets('HotPromotePanel empty & prefilled fields render cleanly ($tag)', (tester) async {
          _setViewport(tester, size);

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: Scaffold(
                body: HotPromotePanel(
                  initialServerUrl: 'https://sync.cadence.test',
                  initialNickname: '追剧人',
                  currentPosition: const Duration(minutes: 12, seconds: 34),
                  mediaTitle: '测试剧集 第 1 集',
                  busy: false,
                  isSidePanel: false,
                  onClose: () {},
                  onPromote: ({
                    required targetMode,
                    required serverUrl,
                    required nickname,
                    required maxMembers,
                    spaceName = '',
                    description = '',
                    controlMode,
                  }) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Expand server & nickname fields so all 4 standalone inputs are visible
          final expandBtn = find.text('修改服务器或昵称');
          await tester.ensureVisible(expandBtn);
          await tester.pumpAndSettle();
          await tester.tap(expandBtn);
          await tester.pumpAndSettle();

          final standaloneFields = find.byType(AppleStandaloneTextField);
          expect(standaloneFields, findsNWidgets(4));

          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: standaloneFields.at(0),
            expectedLabel: '房间名（可选）',
            contextLabel: 'HotPromotePanel name ($tag)',
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: standaloneFields.at(1),
            expectedLabel: '房间描述（可选）',
            contextLabel: 'HotPromotePanel desc ($tag)',
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: standaloneFields.at(2),
            expectedLabel: '同步服务器地址',
            contextLabel: 'HotPromotePanel server ($tag)',
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: standaloneFields.at(3),
            expectedLabel: '显示昵称',
            contextLabel: 'HotPromotePanel nickname ($tag)',
          );

          // Backward compatibility with existing widgetWithText(TextField, ...) lookup
          expect(find.widgetWithText(TextField, '同步服务器地址'), findsOneWidget);
          expect(find.widgetWithText(TextField, '显示昵称'), findsOneWidget);

          // Fill empty fields and verify no overflow
          await tester.enterText(
            find.byKey(const ValueKey('hot_promote_name_input')),
            '一起看电影',
          );
          await tester.enterText(
            find.byKey(const ValueKey('hot_promote_desc_input')),
            '晚场包场',
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        });

        testWidgets('_AddSubscriptionDialog empty & filled input renders cleanly ($tag)', (tester) async {
          _setViewport(tester, size);
          final dio = Dio();
          final storage = MemoryStorage();
          final repoService = PluginRepositoryService(dio: dio, storage: storage);
          final hub = PluginHubController(repositoryService: repoService);
          addTearDown(() {
            hub.dispose();
            repoService.dispose();
            dio.close(force: true);
          });

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: Scaffold(
                body: PluginHubPanel(
                  pluginHub: hub,
                  onPlayEpisode: (_, __) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey('plugin_open_subscribe_btn')));
          await tester.pumpAndSettle();

          final repoField = find.ancestor(
            of: find.byKey(const ValueKey('plugin_repo_url_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: repoField,
            expectedLabel: '仓库地址',
            contextLabel: '_AddSubscriptionDialog empty ($tag)',
          );

          await tester.enterText(
            find.byKey(const ValueKey('plugin_repo_url_input')),
            'https://example.com/plugins/index.v2.json',
          );
          await tester.pump();
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: repoField,
            expectedLabel: '仓库地址',
            contextLabel: '_AddSubscriptionDialog filled ($tag)',
          );
          expect(tester.takeException(), isNull);
        });

        testWidgets('GuoappImportPanel all 3 modes empty & prefilled render cleanly ($tag)', (tester) async {
          _setViewport(tester, size);

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(12),
                  child: GuoappImportPanel(
                    showNsfw: false,
                    onPrepareZipUrl: (_) async => throw UnimplementedError(),
                    onPreparePaste: ({
                      required manifestJson,
                      required mainJs,
                    }) async =>
                        throw UnimplementedError(),
                    onPrepareLocalPath: (_) async =>
                        throw UnimplementedError(),
                    onCommitImport: (_) async => throw UnimplementedError(),
                    onImported: (_) {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Mode 1: HTTPS zip URL (empty -> filled)
          final zipField = find.ancestor(
            of: find.byKey(const ValueKey('guoapp_zip_url_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: zipField,
            expectedLabel: '模块包 HTTPS 链接',
            contextLabel: 'GuoappImportPanel zipUrl empty ($tag)',
          );
          await tester.enterText(
            find.byKey(const ValueKey('guoapp_zip_url_input')),
            'https://example.com/modules/demo.zip',
          );
          await tester.pump();
          expect(tester.takeException(), isNull);

          // Mode 2: Multi-line code fields (manifest.json + main.js)
          await tester.tap(find.byKey(const ValueKey('guoapp_mode_paste')));
          await tester.pumpAndSettle();

          final manifestField = find.ancestor(
            of: find.byKey(const ValueKey('guoapp_manifest_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          final mainJsField = find.ancestor(
            of: find.byKey(const ValueKey('guoapp_main_js_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: manifestField,
            expectedLabel: 'manifest.json',
            contextLabel: 'GuoappImportPanel manifest empty ($tag)',
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: mainJsField,
            expectedLabel: 'main.js',
            contextLabel: 'GuoappImportPanel main.js empty ($tag)',
          );

          await tester.enterText(
            find.byKey(const ValueKey('guoapp_manifest_input')),
            '{"id":"demo","name":"示例源","version":"1.0.0","runtime":"js","api":1,"adult":false}',
          );
          await tester.enterText(
            find.byKey(const ValueKey('guoapp_main_js_input')),
            'exports.categories = () => [];\nexports.catalogPage = () => ({ items: [] });',
          );
          await tester.pump();
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: manifestField,
            expectedLabel: 'manifest.json',
            contextLabel: 'GuoappImportPanel manifest filled ($tag)',
          );
          expect(tester.takeException(), isNull);

          // Mode 3: Local zip path
          final localPathModeBtn =
              find.byKey(const ValueKey('guoapp_mode_local_path'));
          await tester.ensureVisible(localPathModeBtn);
          await tester.pumpAndSettle();
          await tester.tap(localPathModeBtn);
          await tester.pumpAndSettle();
          final localField = find.ancestor(
            of: find.byKey(const ValueKey('guoapp_local_path_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: localField,
            expectedLabel: '本机 .zip 文件路径',
            contextLabel: 'GuoappImportPanel localPath empty ($tag)',
          );
          await tester.enterText(
            find.byKey(const ValueKey('guoapp_local_path_input')),
            r'D:\downloads\demo.zip',
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        });

        testWidgets('ComicReaderHud promote & embedded party settings forms render cleanly ($tag)', (tester) async {
          _setViewport(tester, size);
          final comic = demoComics.first;

          // Case A: Solo mode -> _ComicPromoteForm (empty -> filled)
          final soloAdapter = ComicReaderAdapter(comic: comic);
          addTearDown(soloAdapter.dispose);

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: Scaffold(
                body: ComicReaderDrawerContent(
                  kind: ComicReaderDrawerKind.space,
                  adapter: soloAdapter,
                  isSideDrawer: false,
                  isWideViewport: false,
                  serverBaseUrl: 'https://sync.cadence.test',
                  nickname: '漫迷',
                  onClose: () {},
                  onSelectChapter: (_) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final promoteNameField = find.ancestor(
            of: find.byKey(const ValueKey('comic_promote_name_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          final promoteDescField = find.ancestor(
            of: find.byKey(const ValueKey('comic_promote_desc_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: promoteNameField,
            expectedLabel: '房间名（可选）',
            contextLabel: 'ComicPromoteForm name empty ($tag)',
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: promoteDescField,
            expectedLabel: '多人房描述（可选）',
            contextLabel: 'ComicPromoteForm desc empty ($tag)',
          );

          await tester.enterText(
            find.byKey(const ValueKey('comic_promote_name_input')),
            '深夜追漫房',
          );
          await tester.enterText(
            find.byKey(const ValueKey('comic_promote_desc_input')),
            '一起来吐槽',
          );
          await tester.pump();
          expect(tester.takeException(), isNull);

          // Case B: Party owner mode -> _ComicPartyManageEmbedded (prefilled)
          final partyAdapter = ComicReaderAdapter(
            comic: comic,
            initialSyncState: const ComicSyncSnapshot(
              mode: SessionMode.partyRoom,
              spaceId: 'sp_party_1',
              spaceName: '连载讨论组',
              roomDescription: '每周日更新共读',
              myDeviceId: 'dev_host',
              hostDeviceId: 'dev_host',
              presenterId: 'dev_host',
              canManageRoomOverride: true,
            ),
          );
          addTearDown(partyAdapter.dispose);

          await tester.pumpWidget(
            _wrapViewport(
              brightness: brightness,
              child: Scaffold(
                body: ComicReaderDrawerContent(
                  kind: ComicReaderDrawerKind.space,
                  adapter: partyAdapter,
                  isSideDrawer: false,
                  isWideViewport: false,
                  serverBaseUrl: 'https://sync.cadence.test',
                  nickname: '房主',
                  onClose: () {},
                  onSelectChapter: (_) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final settingsNameField = find.ancestor(
            of: find.byKey(const ValueKey('party_settings_name_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          final settingsDescField = find.ancestor(
            of: find.byKey(const ValueKey('party_settings_desc_input')),
            matching: find.byType(AppleStandaloneTextField),
          );
          await tester.ensureVisible(settingsDescField);
          await tester.pumpAndSettle();

          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: settingsNameField,
            expectedLabel: '房间名',
            contextLabel: 'ComicPartyManageEmbedded name prefilled ($tag)',
          );
          _assertStandaloneFieldGeometry(
            tester,
            fieldFinder: settingsDescField,
            expectedLabel: '房间描述（可选）',
            contextLabel: 'ComicPartyManageEmbedded desc prefilled ($tag)',
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
