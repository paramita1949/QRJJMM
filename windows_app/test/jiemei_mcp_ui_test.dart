import 'package:flutter/material.dart';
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
            (_) => throw StateError('test')) {
    enabled = true;
  }
  @override
  bool get running => true;
  @override
  String get url => 'http://127.0.0.1:17689/mcp';
}

void main() {
  testWidgets('AI 设置面板随实际内容宽度换列和按钮换行', (t) async {
    final c = _Running();
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
      c.dispose();
    });
    t.view.devicePixelRatio = 1;
    final store = _Config();
    for (final width in [800, 1024, 1366, 1440, 1920]) {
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
