import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'desktop_ui_capture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/license/windows_credentials.dart';
import 'package:qrscan_windows/features/mcp/jiemei_controller.dart';
import 'package:qrscan_windows/features/mcp/jiemei_settings.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_screen.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';

class _Config extends FileAiConfigStore {
  @override
  Future<AiOcrConfig> load() async => AiOcrConfig.fromJson({});
  @override
  Future<void> save(AiOcrConfig config) async {}
}

class _Running extends JiemeiController {
  _Running()
      : super(WindowsCredentials(target: 'unused'),
            (_, skills) => throw StateError('test')) {
    enabled = true;
  }
  @override
  bool get running => true;
  @override
  String get url => 'http://127.0.0.1:17689/mcp';
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('技能卡片：展开、复制、隐藏、窄窗和建单权限', (t) async {
    final c = _Running();
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
      c.dispose();
      t.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    String? copied;
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (method) async {
      if (method.method == 'Clipboard.setData') {
        copied = method.arguments['text'];
      }
      return null;
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(800, 768);
    await t.pumpWidget(captureUi(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: SingleChildScrollView(
                        child: JiemeiSkillSettings(c))))))));
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'skills');
    expect(find.text('导出技能包（6）'), findsOneWidget);
    final locked = find.byKey(const ValueKey('skill-jiemei-create-order'));
    expect(t.widget<Switch>(locked).onChanged, isNull);
    final toggle = find.byKey(const ValueKey('skill-jiemei-inventory'));
    await t.tap(find.text('库存分析'));
    await t.pumpAndSettle();
    expect(find.text('复制技能指令'), findsOneWidget);
    await t.tap(find.text('复制技能指令'));
    await t.pumpAndSettle();
    expect(copied, contains('inventory.query'));
    expect(copied, isNot(contains('Bearer')));
    expect(find.byKey(const ValueKey('desktop-notice')), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(t.widget<Switch>(toggle).value, false);
    expect(find.text('导出技能包（5）'), findsOneWidget);
    t.view.physicalSize = const Size(410, 600);
    await t.pumpAndSettle();
    expect(find.text('复制技能指令'), findsOneWidget);
    expect(t.widget<Switch>(toggle).value, false);
    await t.tap(find.text('库存分析'));
    await t.pumpAndSettle();
    expect(find.text('复制技能指令'), findsNothing);
    await t.ensureVisible(locked);
    await t.pumpAndSettle();
    expect(locked.hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('AI 设置面板随实际内容宽度换列和按钮换行', (t) async {
    final c = _Running();
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
      c.dispose();
    });
    t.view.devicePixelRatio = 1;
    final store = _Config();
    for (final width in [800, 968, 969, 1024, 1099, 1100, 1366, 1440, 1920]) {
      for (final height in [600, 768]) {
        for (final scale in [1.0, 1.25, 1.5]) {
          t.view.physicalSize = Size(width.toDouble(), height.toDouble());
          final nav = width >= 1100 ? 187.0 : 77.0;
          final content = width - nav - 32;
          await t.pumpWidget(MaterialApp(
              theme: height == 600 ? ThemeData.dark() : ThemeData.light(),
              home: Scaffold(
                  body: MediaQuery(
                      data:
                          MediaQueryData(textScaler: TextScaler.linear(scale)),
                      child: Padding(
                          padding: EdgeInsets.only(left: nav),
                          child: AiConfigScreen(
                              desktop: true, mcp: c, configStore: store))))));
          await t.pumpAndSettle();
          final panel = find.byKey(const ValueKey('jiemei-mcp'));
          await t.ensureVisible(panel);
          await t.pumpAndSettle();
          final rect = t.getRect(panel);
          expect(rect.width,
              (content >= 860 ? content - 336 : content).clamp(0, 640));
          expect(rect.left >= nav, true);
          final skills = find.byKey(const ValueKey('jiemei-skills'));
          await t.ensureVisible(skills);
          await t.pumpAndSettle();
          final skillRect = t.getRect(skills);
          expect(skillRect.width, rect.width);
          expect(skillRect.left, rect.left);
          expect(skillRect.right, lessThanOrEqualTo(width - 16));
          debugPrint('SKILLS $width x $height @$scale: $skillRect');
          expect(find.text('智能建单'), findsOneWidget);
          expect(find.text('复制给 AI'), findsOneWidget);
          expect(t.takeException(), isNull);
          debugPrint('MCP $width x $height @$scale: $rect');
        }
      }
    }
  });

  testWidgets('小窗口复核支持滚动、取消、确认和授权状态变化', (t) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final cancel = ValueNotifier(0);
    addTearDown(cancel.dispose);
    bool? answer;
    await t.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      answer = await confirmJiemeiOrder(
                          context,
                          {
                            'waybillNo': '123',
                            'merchantName': '商家甲',
                            'orderDate': '2026-12-31',
                            'totalBoxes': 50,
                            'rows': List.generate(
                                50,
                                (i) => {
                                      'productCode': 'P001',
                                      'productName': '商品',
                                      'actualBatch': 'B$i',
                                      'dateBatch': '2026.12.1',
                                      'boxes': 1,
                                      'availableBoxes': 12
                                    })
                          },
                          cancel: cancel);
                    },
                    child: const Text('预览'))))));
    for (final action in ['取消', '确认建单', '暂停']) {
      answer = null;
      await t.tap(find.text('预览'));
      await t.pumpAndSettle();
      expect(find.text('商家：商家甲'), findsOneWidget);
      await t.ensureVisible(find.text('合计 50 箱'));
      await t.pumpAndSettle();
      if (action == '暂停') {
        cancel.value++;
        await t.pump();
      } else {
        await t.tap(find.text(action));
      }
      await t.pumpAndSettle();
      expect(answer, action == '确认建单', reason: action);
      expect(t.takeException(), isNull);
    }
  });
}
