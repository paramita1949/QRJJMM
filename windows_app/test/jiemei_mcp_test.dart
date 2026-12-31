import 'dart:async';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:qrscan_windows/features/mcp/jiemei_skills.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'package:image/image.dart' as img;
import 'package:qrscan_windows/features/orders/ocr/waybill_ocr_models.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_photo_ocr_service.dart';
import 'package:qrscan_windows/features/mcp/jiemei_controller.dart';
import 'package:qrscan_windows/features/license/windows_credentials.dart';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/mcp/jiemei_tools.dart';
import 'package:qrscan_windows/features/mcp/jiemei_server.dart';

void main() {
  late AppDatabase db;
  late JiemeiTools tools;
  late int batch;
  var allow = false;
  var confirms = 0;
  const line = {'productCode': 'P001', 'actualBatch': 'B001', 'boxes': 5};
  const order = {
    'waybillNo': '000123',
    'merchantName': '商家甲',
    'orderDate': '2026-12-31',
    'rows': [line, line],
    'totalBoxes': 10
  };
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final products = ProductDao(db);
    final id = await products.createProduct(
        code: 'P001', name: '示例', boxesPerBoard: 20, piecesPerBox: 12);
    batch = await products.createBatch(
        productId: id,
        actualBatch: 'B001',
        dateBatch: '2026.12.23',
        initialBoxes: 100,
        frozenBoxes: 5);
    await StockDao(db).addMovement(
        batchId: batch,
        movementDate: DateTime(2026, 12, 31),
        type: StockMovementType.orderOut,
        boxes: 7);
    confirms = 0;
    allow = false;
    tools = JiemeiTools(db,
        workspace: () => {'module': 'home'},
        confirm: (draft) async {
          confirms++;
          return allow;
        },
        canCreate: true);
  });
  tearDown(() async {
    tools.invalidate();
    await db.close();
  });
  test('预览、取消、确认、幂等回读和真实库存报表', () async {
    final draft = await tools.call('orders.prepare_create', order);
    expect((draft['rows'] as List).length, 1);
    final args = {'draftId': draft['draftId']};
    expect((await tools.call('orders.commit_create', args))['status'],
        'cancelled');
    expect(await db.select(db.orders).get(), isEmpty);
    allow = true;
    final created = await tools.call('orders.commit_create', args);
    expect(created['status'], 'pending');
    expect(await tools.call('orders.commit_create', args), created);
    expect(confirms, 2);
    expect((await db.select(db.orderItems).getSingle()).boxes, 10);
    expect(
        ((await tools.call('orders.query', {}))['rows'] as List)
            .single['waybillNo'],
        '123');
    final stock =
        ((await tools.call('inventory.query', {}))['rows'] as List).single;
    expect(stock['currentBoxes'], 93);
    expect(stock['reservedBoxes'], 10);
    expect(stock['availableBoxes'], 78);
    expect(
        (await tools
            .call('reports.query', {'start': '2026-12-31'}))['totalBoxes'],
        7);
    await expectLater(
        tools.call('orders.prepare_create', order), throwsFormatException);
  });
  test('拒绝不确定行、错误日期、无效数量、未知字段和过期库存', () async {
    for (final bad in [
      {'orderDate': '2026-02-30'},
      {
        'rows': [
          {...line, 'boxes': -1}
        ]
      },
      {
        'rows': [
          {...line, 'productCode': 'X'}
        ]
      },
      {'totalBoxes': 20},
      {'sql': 'x'}
    ]) {
      await expectLater(tools.call('orders.prepare_create', {...order, ...bad}),
          throwsFormatException);
    }
    final draft = await tools.call('orders.prepare_create', order);
    await StockDao(db).addMovement(
        batchId: batch,
        movementDate: DateTime.now(),
        type: StockMovementType.lossOut,
        boxes: 1);
    allow = true;
    await expectLater(
        tools.call('orders.commit_create', {'draftId': draft['draftId']}),
        throwsFormatException);
    expect(await db.select(db.orders).get(), isEmpty);
    tools.invalidate();
    await expectLater(tools.call('inventory.query', {}), throwsFormatException);
  });
  test('PNG 转换、识别建议、精确匹配、保存及清理', () async {
    final ocr = _Ocr();
    final api = JiemeiTools(db,
        workspace: () => {},
        confirm: (_) async => true,
        canCreate: true,
        ocr: ocr);
    final image = base64Encode(img.encodePng(img.Image(width: 64, height: 64)));
    final data =
        await api.call('documents.recognize_order', {'imageBase64': image});
    expect(ocr.file!.existsSync(), false);
    expect(data['suggestions'].single['batchId'], batch);
    final draft =
        await api.call('orders.prepare_create', data['prepareArguments']);
    expect(
        (await api.call('orders.commit_create', {'draftId': draft['draftId']}))[
            'totalBoxes'],
        5);
    await expectLater(
        api.call('documents.recognize_order', {'imageBase64': 'xx'}),
        throwsFormatException);
  });
  test('凭据、切换、重置和关闭不会沿用旧草稿', () async {
    final store = _Store();
    var module = 'home';
    late JiemeiTools active;
    final c = JiemeiController(
        store,
        (enabled, skills) => active = JiemeiTools(db,
            skills: skills,
            workspace: () => {
                  'module': module,
                  'widgets': [
                    {'type': 'pending-orders'}
                  ]
                },
            confirm: (_) async => true,
            canCreate: enabled),
        port: 0);
    addTearDown(c.dispose);
    await c.load();
    expect(c.running, false);
    expect(store.value, isNull);
    await c.configure(enable: true);
    expect(c.running, true);
    final token = jsonDecode(store.value!)['token'];
    expect(c.allowCreate, false);
    expect(c.prompt, isNot(contains(token)));
    expect(c.codexConfig, contains('Bearer $token'));
    expect(jsonDecode(c.jsonConfig)['mcpServers']['JIEMEI']['url'], c.url);
    module = 'inventory';
    final workspace = await active.call('workspace.get_context', {});
    expect(workspace['module'], module);
    expect(workspace['widgets'].single['value'], 0);
    expect(workspace['trend'].single['ordersCreated'], 0);
    await c.configure(create: true);
    expect(active.definitions.length, 9);
    expect((await active.call('skills.get', {}))['skills'].length, 7);
    expect(
        (await active.call(
            'skills.get', {'name': 'jiemei-create-order'}))['instructions'],
        contains('orders.prepare_create'));
    final before = active;
    final draft = await before.call('orders.prepare_create', order);
    await c.suspend(true);
    expect(c.running, false);
    await c.suspend(false);
    expect(c.running, true);
    for (final t in [before, active]) {
      await expectLater(
          t.call('orders.commit_create', {'draftId': draft['draftId']}),
          throwsFormatException);
    }
    await c.configure(rotate: true);
    expect(c.jsonConfig, isNot(contains(token)));
    await c.configure(enable: false);
    expect(store.value, isNull);
    expect(c.running, false);
  });
  test('写入中途失败会回滚订单头和明细', () async {
    final draft = await tools.call('orders.prepare_create', order);
    await db.customStatement(
        "CREATE TRIGGER fail_line BEFORE INSERT ON order_items BEGIN SELECT RAISE(ABORT,'line failure'); END;");
    allow = true;
    await expectLater(
        tools.call('orders.commit_create', {'draftId': draft['draftId']}),
        throwsA(anything));
    expect(await db.select(db.orders).get(), isEmpty);
    expect(await db.select(db.orderItems).get(), isEmpty);
  });
  test('技能开关只影响目录和导出，保存失败保留原设置', () async {
    final prefs = MemoryDesktopStore();
    final catalog = JiemeiSkills(prefs);
    final c = JiemeiController(
        _Store(), (_, skills) => throw StateError('unused'),
        skills: catalog);
    addTearDown(c.dispose);
    await c.load();
    expect(catalog.available(false), hasLength(6));
    expect(catalog.available(true), hasLength(7));
    final readOnly = ZipDecoder().decodeBytes(catalog.archive(false));
    expect(readOnly, hasLength(6));
    expect(readOnly.findFile('jiemei-create-order/SKILL.md'), isNull);
    final all = ZipDecoder().decodeBytes(catalog.archive(true));
    expect(all, hasLength(7));
    for (final skill in JiemeiSkill.values) {
      final entry = all.findFile('${skill.id}/SKILL.md')!;
      final markdown = utf8.decode(entry.content);
      expect(markdown, startsWith('---\nname: ${skill.id}\ndescription: '));
      expect(markdown, contains(skill.instructions));
      expect(markdown, isNot(contains('Bearer')));
      if (skill != JiemeiSkill.create) {
        expect(markdown, isNot(contains('orders.commit_create')));
      }
    }
    await c.toggleSkill(JiemeiSkill.inventory, false);
    final restored = JiemeiSkills(prefs);
    await restored.load();
    expect(restored.enabled(JiemeiSkill.inventory), false);
    expect(ZipDecoder().decodeBytes(restored.archive(false)), hasLength(5));
    prefs.failWrite = true;
    await c.toggleSkill(JiemeiSkill.inventory, true);
    expect(c.skillError, isNotNull);
    expect(catalog.enabled(JiemeiSkill.inventory), false);
    prefs.failWrite = false;
    await c.toggleSkill(JiemeiSkill.inventory, true);
    expect(c.skillError, isNull);
    expect(catalog.enabled(JiemeiSkill.inventory), true);
  });

  test('商家榜和产品榜沿用实际出库日期及订单包装，按单去重', () async {
    final oid = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'W2',
        merchantName: '商家乙',
        orderDate: DateTime(2026, 11),
        status: const Value(OrderStatus.done)));
    final product = await db.select(db.products).getSingle();
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: oid,
        productId: product.id,
        batchId: batch,
        boxes: 8,
        boxesPerBoard: 20,
        piecesPerBox: 24));
    for (final count in [3, 5]) {
      await StockDao(db).addMovement(
          batchId: batch,
          movementDate: DateTime(2026, 12, 31, 23, 59),
          type: StockMovementType.orderOut,
          boxes: count,
          orderId: Value(oid));
    }
    const query = {
      'start': '2026-12-31',
      'groupBy': 'merchant',
      'merchant': '商家乙'
    };
    for (final pair in {
      'boxes': 8,
      'pieces': 192,
      'days': 1,
      'orders': 1,
      'coverage': 1,
      'average': 8
    }.entries) {
      final result =
          await tools.call('reports.query', {...query, 'metric': pair.key});
      expect(result['rows'].single['merchantName'], '商家乙');
      expect(result['rows'].single['quantity'], pair.value);
    }
    final result =
        await tools.call('reports.query', {...query, 'groupBy': 'product'});
    expect(result['rows'].single['productCode'], 'P001');
    expect(result['rows'].single['quantity'], 8);
    expect((await tools.call('reports.query', {...query, 'offset': 1}))['rows'],
        isEmpty);
    expect(
        (await tools
            .call('reports.query', {...query, 'start': '2026-11-01'}))['total'],
        0);
    expect(
        (await tools
            .call('reports.query', {'start': '2026-12-31'}))['totalBoxes'],
        15);
    for (final invalid in [
      {'metric': 'bad'},
      {'groupBy': 'bad'},
      {'groupBy': 'batch'}
    ]) {
      await expectLater(tools.call('reports.query', {...query, ...invalid}),
          throwsFormatException);
    }
  });

  test('确认期间禁止二次提交，切换资料后原确认失效', () async {
    final pending = Completer<bool>();
    final api = JiemeiTools(db,
        workspace: () => {}, canCreate: true, confirm: (_) => pending.future);
    final draft = await api.call('orders.prepare_create', order);
    final args = {'draftId': draft['draftId']};
    final first = api.call('orders.commit_create', args);
    await expectLater(
        api.call('orders.commit_create', args), throwsFormatException);
    api.invalidate();
    pending.complete(true);
    await expectLater(first, throwsFormatException);
    expect(await db.select(db.orders).get(), isEmpty);
  });
  test('真实 HTTP：本机认证、协商、资源、只读、禁止未声明写操作', () async {
    final token = randomKey();
    final api = JiemeiTools(db,
        workspace: () => {'module': 'home'}, confirm: (_) async => true);
    final server = await JiemeiServer.start(api, token, port: 0);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      client.close(force: true);
      await server.stop();
    });
    Future<dynamic> rpc(String method,
        {Map params = const {},
        String? auth,
        String? origin,
        int status = 200}) async {
      final request = await client.postUrl(Uri.parse(server.url));
      request.headers.contentType = ContentType.json;
      request.headers.set('Authorization', 'Bearer ${auth ?? token}');
      if (origin != null) request.headers.set('Origin', origin);
      request.write(jsonEncode({
        'jsonrpc': '2.0',
        'method': method,
        if (!method.startsWith('notifications/')) 'id': 1,
        'params': params
      }));
      final response = await request.close();
      expect(response.statusCode, status);
      final content = await response.transform(utf8.decoder).join();
      return content.isEmpty ? null : jsonDecode(content)['result'];
    }

    await rpc('initialize', auth: 'wrong', status: 401);
    await rpc('initialize', origin: 'https://example.com', status: 403);
    expect(
        (await rpc('initialize',
            params: {'protocolVersion': '2025-06-18'}))['serverInfo']['name'],
        'JIEMEI');
    await rpc('notifications/initialized', status: 202);
    final init =
        await rpc('initialize', params: {'protocolVersion': '2025-11-25'});
    expect(init['capabilities'], contains('prompts'));
    final prompts = (await rpc('prompts/list'))['prompts'] as List;
    expect(prompts, hasLength(6));
    expect(
        prompts.map((e) => e['name']), isNot(contains('jiemei-create-order')));
    final prompt =
        await rpc('prompts/get', params: {'name': 'jiemei-inventory'});
    final message = prompt['messages'].single;
    expect(message['role'], 'user');
    expect(message['content']['text'], contains('inventory.query'));
    expect(message['content']['text'], isNot(contains(token)));
    expect(await rpc('prompts/get', params: {'name': 'jiemei-create-order'}),
        isNull);
    expect(
        await rpc('prompts/get', params: {
          'name': 'jiemei-inventory',
          'arguments': {'sql': 'x'}
        }),
        isNull);
    await api.skills.setEnabled(JiemeiSkill.inventory, false);
    expect((await rpc('prompts/list'))['prompts'], hasLength(5));
    expect(
        await rpc('prompts/get', params: {'name': 'jiemei-inventory'}), isNull);
    await expectLater(api.call('skills.get', {'name': 'jiemei-inventory'}),
        throwsFormatException);
    final readNames = (await rpc('tools/list'))['tools'].map((e) => e['name']);
    expect(
        readNames,
        unorderedEquals([
          'system.get_context',
          'workspace.get_context',
          'inventory.query',
          'orders.query',
          'reports.query',
          'skills.get'
        ]));
    expect((await rpc('resources/list'))['resources'].length, 2);
    expect(
        (await rpc('tools/call', params: {
          'name': 'orders.prepare_create',
          'arguments': order
        }))['isError'],
        true);
    expect(
        (await rpc('tools/call', params: {
          'name': 'orders.commit_create',
          'arguments': {'draftId': 'test'}
        }))['isError'],
        true);
    expect(
        (await rpc('tools/call',
                params: {'name': 'inventory.query'}))['content']
            .first['text'],
        contains('B001'));
  });
}

class _Ocr implements WaybillPhotoOcrService {
  File? file;
  @override
  Future<WaybillOcrDraft> recognize(File image,
      {Iterable<String> merchantHistoryNames = const [],
      WaybillOcrProgressCallback? onProgress}) async {
    file = image;
    if (!image.existsSync()) throw StateError('missing image');
    return const WaybillOcrDraft(
        waybillNo: '000123',
        merchantName: '商家甲',
        orderDateText: '2026-12-31',
        totalBoxes: 5,
        rows: [
          WaybillOcrRow(
              productCode: 'P001',
              productName: '示例',
              actualBatch: 'B001',
              dateBatch: '2026.12.23',
              boxes: 5)
        ]);
  }
}

class _Store implements LicenseCredentialStore {
  String? value;
  @override
  String? read() => value;
  @override
  void write(String next) => value = next;
  @override
  void delete() => value = null;
}
