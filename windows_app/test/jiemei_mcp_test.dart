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
  test('全库只读：实际表结构、关联字段、日期、分页、长字段与权限', () async {
    await expectLater(tools.call('database.schema', {}), throwsFormatException);
    await expectLater(tools.call('database.query', {'table': 'orders'}),
        throwsFormatException);
    final reader = JiemeiTools(db,
        canReadDatabase: true,
        canCreate: false,
        workspace: () => {},
        confirm: (_) async => false);
    addTearDown(reader.invalidate);
    await db.customStatement(
        'CREATE TABLE qr_extra(id INTEGER PRIMARY KEY, note TEXT, photo BLOB)');
    await db.customStatement(
        "INSERT INTO qr_extra VALUES (1,?,X'0102')", ['中' * 1200]);
    for (final id in [310, 311]) {
      await db.into(db.orders).insert(OrdersCompanion.insert(
          id: Value(id),
          waybillNo: 'WB-$id',
          merchantName: '示例',
          orderDate: DateTime(2026, 7, 4, 23, 59, 59)));
    }
    final schema = await reader.call('database.schema', {});
    final tables = {for (final t in schema['tables']) t['table']: t};
    expect(
        tables.keys,
        containsAll(
            ['qr_extra', 'orders', 'stock_movements', 'batches', 'products']));
    expect(tables['order_items']['foreignKeys'], isNotEmpty);
    expect(schema['enums']['orders.status'].values, contains('done'));
    for (final name in tables.keys) {
      await reader.call('database.query', {'table': name, 'limit': 1});
    }
    final query = {
      'table': 'orders',
      'columns': ['id', 'waybill_no'],
      'orderBy': 'id',
      'direction': 'desc',
      'limit': 1,
      'filters': [
        {'column': 'order_date', 'op': 'fromDay', 'value': '2026-07-04'},
        {'column': 'order_date', 'op': 'throughDay', 'value': '2026-07-04'},
        {'column': 'waybill_no', 'op': 'contains', 'value': 'WB-'}
      ]
    };
    final first = await reader.call('database.query', query);
    expect(first['rows'].single, {'id': 311, 'waybill_no': 'WB-311'});
    expect(first['hasMore'], true);
    expect(
        (await reader.call('database.query',
                {...query, 'offset': first['nextOffset']}))['rows']
            .single['id'],
        310);
    final page = await reader.call('database.query', {'table': 'qr_extra'});
    expect(page['rows'].single['note'], '中' * 1024);
    expect(page['rows'].single['photo'], 'AQI=');
    final tail = await reader.call('database.query', {
      'table': 'qr_extra',
      'columns': ['note'],
      'cellOffset': page['chunks'].first['nextCellOffset']
    });
    expect(tail['rows'].single['note'], '中' * 176);
    for (final bad in <Json>[
      {'table': 'sqlite_master'},
      {'table': 'orders; DELETE FROM orders'},
      {
        'table': 'orders',
        'columns': ['invalid']
      },
      {'table': 'orders', 'orderBy': '1 DESC'},
      {'table': 'orders', 'sql': 'DELETE FROM orders'},
      {
        'table': 'orders',
        'filters': [
          {'column': 'id', 'op': 'eq'}
        ]
      },
      {
        'table': 'orders',
        'columns': [1]
      }
    ]) {
      await expectLater(
          reader.call('database.query', bad), throwsFormatException);
    }
    expect(await db.select(db.orders).get(), hasLength(2));
  });
  test('7月4日两单93箱：按真实流水核对，库存按当地日末重建', () async {
    final product = await db.select(db.products).getSingle();
    final july = DateTime(2026, 7, 4);
    await (db.update(db.batches)..where((b) => b.id.equals(batch))).write(
        BatchesCompanion(
            receivedAt: Value(DateTime(2026, 7, 1)),
            createdAt: Value(DateTime(2026, 7, 9))));
    for (final pair in {310: 48, 311: 45}.entries) {
      await db.into(db.orders).insert(OrdersCompanion.insert(
          id: Value(pair.key),
          waybillNo: 'WB-${pair.key}',
          merchantName: '测试商家',
          orderDate: july,
          status: const Value(OrderStatus.done)));
      await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
          orderId: pair.key,
          productId: product.id,
          batchId: batch,
          boxes: pair.value,
          boxesPerBoard: 20,
          piecesPerBox: 12));
      await StockDao(db).addMovement(
          batchId: batch,
          movementDate: DateTime(2026, 7, 6),
          type: StockMovementType.orderOut,
          boxes: pair.value,
          orderId: Value(pair.key));
    }
    const query = {'asOf': '2026-07-04'};
    expect(
        (await tools
            .call('reports.query', {'start': '2026-07-04'}))['totalBoxes'],
        0);
    expect(
        (await tools.call('movements.query', {'start': '2026-07-04'}))['rows'],
        isEmpty);
    final evidence = await tools
        .call('movements.query', {'orderId': 311, 'type': 'orderOut'});
    expect(evidence['rows'].single['movementDate'], '2026-07-06');
    expect(evidence['rows'].single['boxes'], 45);
    expect(evidence['rows'].single['waybillNo'], 'WB-311');
    expect(
        (await tools.call('inventory.query', {}))['rows']
            .single['currentBoxes'],
        0);
    final result = await tools.call('inventory.query', query);
    expect(result['totalBoxes'], 100);
    expect(result['rows'].single['currentBoxes'], 100);
    expect(result['rows'].single.containsKey('availableBoxes'), false);
    expect(
        (await tools
            .call('inventory.query', {...query, 'basis': 'created'}))['total'],
        0);
    expect(
        (await tools
            .call('inventory.query', {'asOf': '2026-07-06'}))['totalBoxes'],
        7);
    await expectLater(tools.call('inventory.query', {'asOf': '2026-02-30'}),
        throwsFormatException);
  });
  test('旧批次缺入库日期标注来源，日末含最后一秒，分页不改变全量合计', () async {
    final product = await db.select(db.products).getSingle();
    await db.update(db.batches).write(BatchesCompanion(
        receivedAt: const Value(null),
        createdAt: Value(DateTime(2026, 6, 30))));
    await ProductDao(db).createBatch(
        productId: product.id,
        actualBatch: 'B002',
        dateBatch: '2028.1.1',
        initialBoxes: 10,
        receivedAt: DateTime(2026, 7, 4));
    await StockDao(db).addMovement(
        batchId: batch,
        movementDate: DateTime(2026, 7, 4, 23, 59, 59),
        type: StockMovementType.inAdjust,
        boxes: 4);
    await StockDao(db).addMovement(
        batchId: batch,
        movementDate: DateTime(2026, 7, 5),
        type: StockMovementType.lossOut,
        boxes: 3);
    final r =
        await tools.call('inventory.query', {'asOf': '2026-07-04', 'limit': 1});
    expect(r['total'], 2);
    expect(r['totalBoxes'], 114);
    expect(r['fallbackBatches'], 1);
    expect(r['rows'].single['currentBoxes'], 104);
    expect(
        (await tools.call('inventory.query',
            {'asOf': '2026-07-04', 'search': 'B002'}))['totalBoxes'],
        10);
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
        (enabled, skills, database) => active = JiemeiTools(db,
            canReadDatabase: database,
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
    final config = c.connectionConfig;
    expect(config.contains('Streamable HTTP'), isTrue);
    expect(config.contains('system.get_context'), isTrue);
    final server =
        jsonDecode(config.substring(config.indexOf('\n') + 1))['mcpServers']
            ['JIEMEI'];
    expect(server['url'], c.url);
    expect(server['type'], 'http');
    expect(server['headers']['Authorization'] == 'Bearer $token', isTrue);
    expect(config.contains('<JIEMEI_TOKEN>'), isFalse);
    module = 'inventory';
    final workspace = await active.call('workspace.get_context', {});
    expect(workspace['module'], module);
    expect(workspace['widgets'].single['value'], 0);
    expect(workspace['trend'].single['ordersCreated'], 0);
    await c.configure(create: true);
    expect(active.definitions.length, 10);
    expect(c.allowDatabase, false);
    await c.configure(database: true);
    expect(jsonDecode(store.value!)['database'], true);
    expect(active.definitions.length, 12);
    final privileged = active;
    await c.configure(database: false);
    await expectLater(
        privileged.call('database.schema', {}), throwsFormatException);
    await expectLater(
        active.call('database.schema', {}), throwsFormatException);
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
    expect(c.connectionConfig.contains(token), isFalse);
    expect(
        c.connectionConfig
            .contains('Bearer ${jsonDecode(store.value!)['token']}'),
        isTrue);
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
        _Store(), (_, skills, database) => throw StateError('unused'),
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
    expect(init['instructions'], contains('jiemei-inventory'));
    expect(init['instructions'], contains('asOf'));
    expect(init['instructions'], isNot(contains('orders.commit_create')));
    expect(init['instructions'], isNot(contains(token)));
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
          'movements.query',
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
