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
  Future<AiOcrConfig> load() async => AiOcrConfig.fromJson({
        'provider': 'modelscope',
        'modelscopeModel': 'Qwen/Qwen4-35B-A3B',
        'modelscopeToken': 'fixture-only-not-a-real-key',
        'modelScopeModelPresets': [
          'Qwen/Qwen3.8-Flash-Next',
          'ZhipuAI/GLM-5.3-Flash',
          'deepseek-ai/DeepSeek-V4.1-Flash-1214:auto',
          'Qwen/Qwen4-35B-A3B'
        ]
      });
  @override
  Future<void> save(AiOcrConfig config) async {
    saves++;
    if (fail) throw StateError('test');
    last = config;
  }

  bool fail = false;
  int saves = 0;
  AiOcrConfig? last;
}

class _Running extends JiemeiController {
  _Running()
      : super(WindowsCredentials(target: 'unused'),
            (_, skills, database) => throw StateError('test')) {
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
                    child: JiemeiSkillSettings(c)))))));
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
    for (final width in [
      788,
      789,
      800,
      968,
      969,
      1024,
      1099,
      1100,
      1366,
      1440,
      1920
    ]) {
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
          final model = find.byKey(const ValueKey('ai-model'));
          final skills = find.byKey(const ValueKey('jiemei-skill-list'));
          final top = t.getTopLeft(find.text('图片识别')).dy;
          Future<void> open(String label) async {
            await t.tap(find.text(label));
            await t.pumpAndSettle();
            expect(t.getTopLeft(find.text('图片识别')).dy, top);
          }

          await open('图片识别');
          expect(panel, findsNothing);
          final split = content >= (scale > 1.125 ? 860 : 680);
          final leading = (content - 432).clamp(248, 320);
          final expected =
              (split ? content - leading - 16 : content).clamp(0, 640);
          final form = t.getRect(model);
          expect(form.width, expected);
          await t.ensureVisible(find.text('立即保存'));
          await t.pumpAndSettle();
          expect(find.text('立即保存').hitTestable(), findsOneWidget);
          final button = find.widgetWithText(FilledButton, '立即保存');
          final origin = t.getRect(button);
          expect(origin.right, closeTo(form.right - 18, 1));
          final options = find.byTooltip('移出收藏');
          expect(options, findsNWidgets(4));
          final field =
              t.widget<TextField>(find.byType(TextField).last).controller!;
          final next = field.text == 'Qwen/Qwen4-35B-A3B'
              ? 'Qwen/Qwen3.8-Flash-Next'
              : 'Qwen/Qwen4-35B-A3B';
          final row = find.widgetWithText(TextButton, next);
          await t.ensureVisible(row);
          await t.pumpAndSettle();
          final position = t.getRect(button);
          final rowRect = t.getRect(row);
          await t.tap(row);
          await t.pump();
          expect(t.getRect(button), position);
          await t.pump(const Duration(milliseconds: 550));
          await t.pumpAndSettle();
          expect(find.text('已自动保存'), findsOneWidget);
          expect(t.getRect(button), position);
          expect(t.getRect(row), rowRect);
          await open('MCP 连接');
          expect(model, findsNothing);
          expect(skills, findsNothing);
          final rect = t.getRect(panel);
          expect(rect.width, expected);
          expect(rect.left, form.left);
          expect(rect.right, lessThanOrEqualTo(width - 16));
          expect(find.text('全库只读'), findsOneWidget);
          for (final label in ['复制 MCP 配置给AI', '重置密钥']) {
            await t.ensureVisible(find.text(label));
            await t.pumpAndSettle();
            expect(find.text(label).hitTestable(), findsOneWidget);
          }
          await open('内置技能');
          expect(panel, findsNothing);
          final list = t.getRect(skills);
          expect(list.width, split ? leading : expected);
          expect(list.left, nav + 16);
          if (split) {
            final steps =
                t.getRect(find.byKey(const ValueKey('jiemei-skills')));
            expect(steps.left, rect.left);
            expect(steps.width, expected);
          }
          await t.ensureVisible(find.text('智能建单'));
          await t.pumpAndSettle();
          expect(find.text('智能建单').hitTestable(), findsOneWidget);
          expect(t.getTopLeft(find.text('图片识别')).dy, top);
          expect(t.takeException(), isNull);
          debugPrint('AI $width x $height @$scale: $form / $rect / $list');
        }
      }
    }
  });

  testWidgets('固定标签保留草稿、收藏、明文保护和技能选择', (t) async {
    final c = _Running();
    final config = _Config();
    String? copied;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
      c.dispose();
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1024, 640);
    await t.pumpWidget(captureUi(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: desktopCaptureTheme,
        home: Scaffold(
            body:
                AiConfigScreen(desktop: true, mcp: c, configStore: config)))));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    expect(find.textContaining('尚未验证连接'), findsNothing);
    expect(find.byTooltip('移出收藏'), findsNWidgets(4));
    await captureDesktopUi(t, 'ai-model');
    t.view.physicalSize = const Size(723, 600);
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'ai-compact');
    expect(find.text('立即保存').hitTestable(), findsOneWidget);
    await tap('MCP 连接');
    expect(find.text('复制 MCP 配置给AI').hitTestable(), findsOneWidget);
    await tap('复制 MCP 配置给AI');
    expect(copied, c.connectionConfig);
    expect(copied, contains('Streamable HTTP'));
    expect(copied, contains(c.url));
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'ai-compact-connect');
    await tap('图片识别');
    t.view.physicalSize = const Size(1024, 640);
    await t.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, '立即保存');
    final before = t.getRect(save);
    final panel = t.getRect(find.byKey(const ValueKey('ai-model')));
    expect(before.right, closeTo(panel.right - 18, 1));
    const item = 'Qwen/Qwen3.8-Flash-Next';
    final choice = find.widgetWithText(TextButton, item);
    final slot = t.getRect(choice);
    await tap(item);
    expect(t.getRect(save), before);
    await t.pump(const Duration(milliseconds: 600));
    await t.pumpAndSettle();
    expect(config.last!.modelscopeModel, item);
    expect(find.text('已自动保存'), findsOneWidget);
    expect(t.getRect(save), before);
    expect(t.getRect(choice), slot);
    final saves = config.saves;
    t.widget<TextField>(find.byType(TextField).last).controller!.selection =
        const TextSelection.collapsed(offset: 1);
    await t.pump(const Duration(milliseconds: 600));
    expect(config.saves, saves);
    expect(find.text('已自动保存'), findsOneWidget);
    await captureDesktopUi(t, 'ai-saved');
    await tap('立即保存');
    expect(find.text('配置已保存'), findsOneWidget);
    expect(t.getRect(save), before);
    config.fail = true;
    await tap('立即保存');
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(t.getRect(save), before);
    config.fail = false;
    await tap('立即保存');
    expect(find.text('配置已保存'), findsOneWidget);
    debugPrint('SAVE stable $before / $panel');
    final model = find.byType(TextField).last;
    expect(
        t.widget<TextField>(model).controller!.text, 'Qwen/Qwen3.8-Flash-Next');
    await t.tap(find.byTooltip('移出收藏').first);
    await t.pumpAndSettle();
    expect(
        t.widget<TextField>(model).controller!.text, 'Qwen/Qwen3.8-Flash-Next');
    await tap('收藏当前模型');
    expect(find.text('收藏模型（4）'), findsOneWidget);
    await t.enterText(model, 'model-next');
    await t.tap(find.byTooltip('显示凭据'));
    await t.pumpAndSettle();
    await tap('MCP 连接');
    final aiButton =
        t.getRect(find.widgetWithText(FilledButton, '复制 MCP 配置给AI'));
    final reset = t.getRect(find.widgetWithText(TextButton, '重置密钥'));
    expect(reset.left, closeTo(aiButton.right + 8, 1));
    expect(reset.center.dy, closeTo(aiButton.center.dy, 1));
    expect(find.text('复制 JSON'), findsNothing);
    expect(find.text('复制 TOML'), findsNothing);
    expect(find.textContaining('不含密钥'), findsNothing);
    expect(find.text('复制 Codex 配置'), findsNothing);
    expect(find.text('让 AI 协助连接'), findsNothing);
    await captureDesktopUi(t, 'ai-connect');
    await tap('内置技能');
    await tap('库存分析');
    await captureDesktopUi(t, 'ai-skills');
    await tap('图片识别');
    expect(t.widget<TextField>(model).controller!.text, 'model-next');
    expect(find.byTooltip('显示凭据'), findsOneWidget);
    await tap('内置技能');
    expect(find.text('库存分析 · 执行步骤'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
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
