import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:qrscan_flutter/shared/utils/board_calculator.dart';

import '../app_database.dart';
import 'stock_dao.dart';

enum OrderSearchMode {
  waybill,
  merchant,
}

class OrderDao {
  OrderDao(this._database);

  final AppDatabase _database;
  static const List<String> defaultScannerGuns = ['1号', '3号', '4号'];
  static const String _scannerGunDefaultsInitialized =
      '__scanner_gun_defaults_initialized__';

  Future<int> createOrder({
    required String waybillNo,
    required String merchantName,
    required DateTime orderDate,
    String? remark,
  }) async {
    await _ensureWaybillNoAvailable(waybillNo: waybillNo);
    final normalizedDate = DateTime(
      orderDate.year,
      orderDate.month,
      orderDate.day,
    );
    final id = await _database.into(_database.orders).insert(
          OrdersCompanion.insert(
            waybillNo: waybillNo,
            merchantName: merchantName,
            orderDate: normalizedDate,
            remark: Value.absentIfNull(remark),
          ),
        );
    return id;
  }

  Future<int> addOrderItem({
    required int orderId,
    required int productId,
    required int batchId,
    required int boxes,
    required int boxesPerBoard,
    required int piecesPerBox,
  }) {
    return _database.into(_database.orderItems).insert(
          OrderItemsCompanion.insert(
            orderId: orderId,
            productId: productId,
            batchId: batchId,
            boxes: boxes,
            boxesPerBoard: boxesPerBoard,
            piecesPerBox: piecesPerBox,
          ),
        );
  }

  Future<int> createPendingWaybill({
    required String waybillNo,
    required String merchantName,
    required DateTime orderDate,
    required PendingOrderItemInput item,
  }) async {
    if (item.boxes <= 0 || item.boxes > 1000000000) {
      throw InvalidStockQuantityException(item.boxes);
    }
    final availableBoxes = await _availableBoxesForBatch(item.batchId);
    if (item.boxes > availableBoxes) {
      throw InsufficientStockException(
        batchId: item.batchId,
        requestedBoxes: item.boxes,
        availableBoxes: availableBoxes,
      );
    }

    return _database.transaction(() async {
      final orderId = await createOrder(
        waybillNo: waybillNo,
        merchantName: merchantName,
        orderDate: orderDate,
      );
      await addOrderItem(
        orderId: orderId,
        productId: item.productId,
        batchId: item.batchId,
        boxes: item.boxes,
        boxesPerBoard: item.boxesPerBoard,
        piecesPerBox: item.piecesPerBox,
      );
      return orderId;
    });
  }

  Future<void> setStatus(int orderId, OrderStatus status) async {
    await (_database.update(_database.orders)
          ..where((table) => table.id.equals(orderId)))
        .write(
      OrdersCompanion(
        status: Value(status),
        isUrgent: status == OrderStatus.done
            ? const Value(false)
            : const Value.absent(),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> setUrgent(int orderId, bool isUrgent) async {
    await (_database.update(_database.orders)
          ..where((table) =>
              table.id.equals(orderId) &
              (isUrgent
                  ? table.status.isNotValue(OrderStatus.done.index)
                  : const Constant(true))))
        .write(
      OrdersCompanion(
        isUrgent: Value(isUrgent),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<List<String>> scannerGunOptions() async {
    await _ensureScannerGunDefaults();
    final rows = await (_database.select(_database.scannerGuns)
          ..orderBy([(table) => OrderingTerm.asc(table.createdAt)]))
        .get();
    return rows
        .map((row) => row.label.trim())
        .where((label) => label.isNotEmpty)
        .where((label) => label != _scannerGunDefaultsInitialized)
        .toList(growable: false);
  }

  Future<void> addScannerGunOption(String label) async {
    await _ensureScannerGunDefaults();
    final normalized = label.trim();
    if (normalized.isEmpty || normalized == _scannerGunDefaultsInitialized) {
      return;
    }
    await _database.into(_database.scannerGuns).insert(
          ScannerGunsCompanion.insert(label: normalized),
          mode: InsertMode.insertOrIgnore,
        );
  }

  Future<void> deleteScannerGunOption(String label) async {
    await _ensureScannerGunDefaults();
    final normalized = label.trim();
    if (normalized.isEmpty || normalized == _scannerGunDefaultsInitialized) {
      return;
    }
    await (_database.delete(_database.scannerGuns)
          ..where((table) => table.label.equals(normalized)))
        .go();
  }

  Future<void> _ensureScannerGunDefaults() async {
    final sentinel = await (_database.select(_database.scannerGuns)
          ..where((table) => table.label.equals(_scannerGunDefaultsInitialized))
          ..limit(1))
        .getSingleOrNull();
    if (sentinel != null) {
      return;
    }
    await _database.transaction(() async {
      for (final label in defaultScannerGuns) {
        await _database.into(_database.scannerGuns).insert(
              ScannerGunsCompanion.insert(label: label),
              mode: InsertMode.insertOrIgnore,
            );
      }
      await _database.into(_database.scannerGuns).insert(
            ScannerGunsCompanion.insert(
              label: _scannerGunDefaultsInitialized,
            ),
            mode: InsertMode.insertOrIgnore,
          );
    });
  }

  Future<int> findOrCreateOpenOrder({
    required String waybillNo,
    required String merchantName,
    required DateTime orderDate,
  }) async {
    final normalizedDate = DateTime(
      orderDate.year,
      orderDate.month,
      orderDate.day,
    );
    final existing = await (_database.select(_database.orders)
          ..where((table) =>
              table.waybillNo.equals(waybillNo) &
              table.merchantName.equals(merchantName) &
              table.orderDate.equals(normalizedDate) &
              table.status.isNotValue(OrderStatus.done.index))
          ..orderBy([(table) => OrderingTerm.desc(table.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) {
      return existing.id;
    }
    return createOrder(
      waybillNo: waybillNo,
      merchantName: merchantName,
      orderDate: normalizedDate,
    );
  }

  Future<int?> findOpenOrderId({
    required String waybillNo,
    required String merchantName,
    required DateTime orderDate,
  }) async {
    final normalizedDate = DateTime(
      orderDate.year,
      orderDate.month,
      orderDate.day,
    );
    final existing = await (_database.select(_database.orders)
          ..where((table) =>
              table.waybillNo.equals(waybillNo) &
              table.merchantName.equals(merchantName) &
              table.orderDate.equals(normalizedDate) &
              table.status.isNotValue(OrderStatus.done.index))
          ..orderBy([(table) => OrderingTerm.desc(table.createdAt)])
          ..limit(1))
        .getSingleOrNull();
    return existing?.id;
  }

  Future<void> _ensureWaybillNoAvailable({
    required String waybillNo,
    int? excludeOrderId,
  }) async {
    final query = _database.select(_database.orders)
      ..where((table) => table.waybillNo.equals(waybillNo));
    if (excludeOrderId != null) {
      query.where((table) => table.id.isNotValue(excludeOrderId));
    }
    final duplicate = await (query..limit(1)).getSingleOrNull();
    if (duplicate != null) {
      throw DuplicateWaybillNoException(
        waybillNo: waybillNo,
        existingOrderId: duplicate.id,
      );
    }
  }

  Future<int> appendPendingWaybillItem({
    required String waybillNo,
    required String merchantName,
    required DateTime orderDate,
    required PendingOrderItemInput item,
  }) async {
    if (item.boxes <= 0 || item.boxes > 1000000000) {
      throw InvalidStockQuantityException(item.boxes);
    }
    final availableBoxes = await _availableBoxesForBatch(item.batchId);
    if (item.boxes > availableBoxes) {
      throw InsufficientStockException(
        batchId: item.batchId,
        requestedBoxes: item.boxes,
        availableBoxes: availableBoxes,
      );
    }
    return _database.transaction(() async {
      final orderId = await findOrCreateOpenOrder(
        waybillNo: waybillNo,
        merchantName: merchantName,
        orderDate: orderDate,
      );
      final duplicateItem = await (_database.select(_database.orderItems)
            ..where((table) =>
                table.orderId.equals(orderId) &
                table.productId.equals(item.productId) &
                table.batchId.equals(item.batchId))
            ..limit(1))
          .getSingleOrNull();
      if (duplicateItem != null) {
        throw DuplicateOrderItemException(
          orderId: orderId,
          itemId: duplicateItem.id,
          currentBoxes: duplicateItem.boxes,
          productId: item.productId,
          batchId: item.batchId,
        );
      }
      await addOrderItem(
        orderId: orderId,
        productId: item.productId,
        batchId: item.batchId,
        boxes: item.boxes,
        boxesPerBoard: item.boxesPerBoard,
        piecesPerBox: item.piecesPerBox,
      );
      return orderId;
    });
  }

  Future<void> appendItemToOrder({
    required int orderId,
    required PendingOrderItemInput item,
  }) async {
    if (item.boxes <= 0 || item.boxes > 1000000000) {
      throw InvalidStockQuantityException(item.boxes);
    }
    final availableBoxes = await _availableBoxesForBatch(item.batchId);
    if (item.boxes > availableBoxes) {
      throw InsufficientStockException(
        batchId: item.batchId,
        requestedBoxes: item.boxes,
        availableBoxes: availableBoxes,
      );
    }
    await _database.transaction(() async {
      final order = await (_database.select(_database.orders)
            ..where((table) => table.id.equals(orderId))
            ..limit(1))
          .getSingleOrNull();
      if (order == null) {
        return;
      }
      if (order.status == OrderStatus.done) {
        throw const OrderItemUpdateNotAllowedException();
      }
      final duplicateItem = await (_database.select(_database.orderItems)
            ..where((table) =>
                table.orderId.equals(orderId) &
                table.productId.equals(item.productId) &
                table.batchId.equals(item.batchId))
            ..limit(1))
          .getSingleOrNull();
      if (duplicateItem != null) {
        throw DuplicateOrderItemException(
          orderId: orderId,
          itemId: duplicateItem.id,
          currentBoxes: duplicateItem.boxes,
          productId: item.productId,
          batchId: item.batchId,
        );
      }
      await addOrderItem(
        orderId: orderId,
        productId: item.productId,
        batchId: item.batchId,
        boxes: item.boxes,
        boxesPerBoard: item.boxesPerBoard,
        piecesPerBox: item.piecesPerBox,
      );
      await (_database.update(_database.orders)
            ..where((table) => table.id.equals(orderId)))
          .write(OrdersCompanion(updatedAt: Value(DateTime.now())));
    });
  }

  Future<int> _availableBoxesForBatch(int batchId) async {
    final stockDao = StockDao(_database);
    final currentBoxes = await stockDao.currentBoxesForBatch(batchId);
    final batch = await (_database.select(_database.batches)
          ..where((table) => table.id.equals(batchId)))
        .getSingleOrNull();
    final frozenBoxes = batch?.frozenBoxes ?? 0;
    final pendingRow = await _database.customSelect(
      '''
      SELECT COALESCE(SUM(oi.boxes), 0) AS reserved_boxes
      FROM order_items oi
      INNER JOIN orders o ON o.id = oi.order_id
      WHERE oi.batch_id = ? AND o.status != ?
      ''',
      variables: [
        Variable.withInt(batchId),
        Variable.withInt(OrderStatus.done.index),
      ],
      readsFrom: {_database.orderItems, _database.orders},
    ).getSingleOrNull();
    final reserved = (pendingRow?.data['reserved_boxes'] as int?) ?? 0;
    final available = currentBoxes - frozenBoxes - reserved;
    return available < 0 ? 0 : available;
  }

  Future<int> availableBoxesForBatch(int batchId) {
    return _availableBoxesForBatch(batchId);
  }

  Future<int> _pickedUnfinishedBoxesForBatch(int batchId) async {
    final pickedRow = await _database.customSelect(
      '''
      SELECT COALESCE(SUM(oi.boxes), 0) AS picked_boxes
      FROM order_items oi
      INNER JOIN orders o ON o.id = oi.order_id
      WHERE oi.batch_id = ? AND oi.is_picked = 1 AND o.status != ?
      ''',
      variables: [
        Variable.withInt(batchId),
        Variable.withInt(OrderStatus.done.index),
      ],
      readsFrom: {_database.orderItems, _database.orders},
    ).getSingleOrNull();
    return (pickedRow?.data['picked_boxes'] as int?) ?? 0;
  }

  Future<int> _availableBoxesForBatchExcludingItem({
    required int batchId,
    required int excludeItemId,
  }) async {
    final stockDao = StockDao(_database);
    final currentBoxes = await stockDao.currentBoxesForBatch(batchId);
    final batch = await (_database.select(_database.batches)
          ..where((table) => table.id.equals(batchId)))
        .getSingleOrNull();
    final frozenBoxes = batch?.frozenBoxes ?? 0;
    final pendingRow = await _database.customSelect(
      '''
      SELECT COALESCE(SUM(oi.boxes), 0) AS reserved_boxes
      FROM order_items oi
      INNER JOIN orders o ON o.id = oi.order_id
      WHERE oi.batch_id = ? AND o.status != ? AND oi.id != ?
      ''',
      variables: [
        Variable.withInt(batchId),
        Variable.withInt(OrderStatus.done.index),
        Variable.withInt(excludeItemId),
      ],
      readsFrom: {_database.orderItems, _database.orders},
    ).getSingleOrNull();
    final reserved = (pendingRow?.data['reserved_boxes'] as int?) ?? 0;
    final available = currentBoxes - frozenBoxes - reserved;
    return available < 0 ? 0 : available;
  }

  Future<int> mergeDuplicateOrderItem({
    required int itemId,
    required int appendBoxes,
  }) async {
    final item = await (_database.select(_database.orderItems)
          ..where((table) => table.id.equals(itemId))
          ..limit(1))
        .getSingle();
    await (_database.update(_database.orderItems)
          ..where((table) => table.id.equals(itemId)))
        .write(
      OrderItemsCompanion(
        boxes: Value(item.boxes + appendBoxes),
      ),
    );
    return item.orderId;
  }

  Future<void> updateOrderBasic({
    required int orderId,
    required String waybillNo,
    required String merchantName,
    required DateTime orderDate,
    String? scannerGun,
  }) async {
    final normalizedDate = DateTime(
      orderDate.year,
      orderDate.month,
      orderDate.day,
    );
    await _ensureWaybillNoAvailable(
      waybillNo: waybillNo,
      excludeOrderId: orderId,
    );
    await (_database.update(_database.orders)
          ..where((table) => table.id.equals(orderId)))
        .write(
      OrdersCompanion(
        waybillNo: Value(waybillNo),
        merchantName: Value(merchantName),
        orderDate: Value(normalizedDate),
        scannerGun: Value(
            scannerGun?.trim().isEmpty == true ? null : scannerGun?.trim()),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> deleteOrder(int orderId) async {
    await _database.transaction(() async {
      await (_database.delete(_database.stockMovements)
            ..where((table) => table.orderId.equals(orderId)))
          .go();
      await (_database.delete(_database.orderItems)
            ..where((table) => table.orderId.equals(orderId)))
          .go();
      await (_database.delete(_database.orders)
            ..where((table) => table.id.equals(orderId)))
          .go();
    });
  }

  Future<void> deleteOrderItem({
    required int itemId,
  }) async {
    await _database.transaction(() async {
      final item = await (_database.select(_database.orderItems)
            ..where((table) => table.id.equals(itemId)))
          .getSingleOrNull();
      if (item == null) {
        return;
      }
      final order = await (_database.select(_database.orders)
            ..where((table) => table.id.equals(item.orderId)))
          .getSingleOrNull();
      if (order == null) {
        return;
      }
      if (order.status == OrderStatus.done) {
        throw const OrderItemDeleteNotAllowedException();
      }
      await (_database.delete(_database.orderItems)
            ..where((table) => table.id.equals(itemId)))
          .go();
      final hasRemaining = await (_database.select(_database.orderItems)
            ..where((table) => table.orderId.equals(order.id)))
          .getSingleOrNull();
      if (hasRemaining != null) {
        return;
      }
      await (_database.delete(_database.stockMovements)
            ..where((table) => table.orderId.equals(order.id)))
          .go();
      await (_database.delete(_database.orders)
            ..where((table) => table.id.equals(order.id)))
          .go();
    });
  }

  Future<void> updateOrderItem({
    required int itemId,
    required int batchId,
    required int boxes,
    required int boxesPerBoard,
    required int piecesPerBox,
  }) async {
    if (boxes <= 0 || boxes > 1000000000) {
      throw InvalidStockQuantityException(boxes);
    }
    await _database.transaction(() async {
      final item = await (_database.select(_database.orderItems)
            ..where((table) => table.id.equals(itemId))
            ..limit(1))
          .getSingleOrNull();
      if (item == null) {
        return;
      }
      final order = await (_database.select(_database.orders)
            ..where((table) => table.id.equals(item.orderId))
            ..limit(1))
          .getSingleOrNull();
      if (order == null) {
        return;
      }
      final canCorrectCompletedException =
          order.status == OrderStatus.done && item.isException;
      if (order.status == OrderStatus.done && !canCorrectCompletedException) {
        throw const OrderItemUpdateNotAllowedException();
      }
      final availableBoxes = canCorrectCompletedException
          ? await StockDao(_database).currentBoxesForBatch(batchId)
          : await _availableBoxesForBatchExcludingItem(
              batchId: batchId,
              excludeItemId: itemId,
            );
      if (boxes > availableBoxes) {
        throw InsufficientStockException(
          batchId: batchId,
          requestedBoxes: boxes,
          availableBoxes: availableBoxes,
        );
      }
      await (_database.update(_database.orderItems)
            ..where((table) => table.id.equals(itemId)))
          .write(
        OrderItemsCompanion(
          batchId: Value(batchId),
          boxes: Value(boxes),
          boxesPerBoard: Value(boxesPerBoard),
          piecesPerBox: Value(piecesPerBox),
          isException: const Value(false),
        ),
      );
      if (canCorrectCompletedException) {
        await (_database.update(_database.stockMovements)
              ..where((table) =>
                  table.orderId.equals(order.id) &
                  table.batchId.equals(item.batchId) &
                  table.type.equals(StockMovementType.orderOut.index)))
            .write(
          StockMovementsCompanion(
            batchId: Value(batchId),
            boxes: Value(boxes),
          ),
        );
      }
      await (_database.update(_database.orders)
            ..where((table) => table.id.equals(order.id)))
          .write(OrdersCompanion(updatedAt: Value(DateTime.now())));
    });
  }

  Future<void> updateOrderItemPicked({
    required int itemId,
    required bool isPicked,
  }) async {
    await _database.transaction(() async {
      final item = await (_database.select(_database.orderItems)
            ..where((table) => table.id.equals(itemId))
            ..limit(1))
          .getSingleOrNull();
      if (item == null) {
        return;
      }
      final order = await (_database.select(_database.orders)
            ..where((table) => table.id.equals(item.orderId))
            ..limit(1))
          .getSingleOrNull();
      if (order == null) {
        return;
      }
      if (order.status == OrderStatus.done) {
        throw const OrderItemUpdateNotAllowedException();
      }
      await (_database.update(_database.orderItems)
            ..where((table) => table.id.equals(itemId)))
          .write(OrderItemsCompanion(isPicked: Value(isPicked)));
      await (_database.update(_database.orders)
            ..where((table) => table.id.equals(order.id)))
          .write(OrdersCompanion(updatedAt: Value(DateTime.now())));
    });
  }

  Future<void> setOrderItemsPickedByOrder({
    required int orderId,
    required bool isPicked,
  }) async {
    await (_database.update(_database.orderItems)
          ..where((table) => table.orderId.equals(orderId)))
        .write(OrderItemsCompanion(isPicked: Value(isPicked)));
    await (_database.update(_database.orders)
          ..where((table) => table.id.equals(orderId)))
        .write(OrdersCompanion(updatedAt: Value(DateTime.now())));
  }

  Future<List<String>> recentMerchantNames({int limit = 10}) async {
    final rows = await _database.customSelect(
      '''
      SELECT merchant_name, COUNT(*) AS freq, MAX(created_at) AS latest
      FROM orders
      GROUP BY merchant_name
      ORDER BY freq DESC, latest DESC
      LIMIT ?
      ''',
      variables: [Variable.withInt(limit)],
      readsFrom: {_database.orders},
    ).get();
    return rows
        .map((row) => row.data['merchant_name'] as String?)
        .whereType<String>()
        .toList();
  }

  Future<List<OrderSummary>> orderSummaries({
    OrderStatus? status,
    DateTimeRange? dateRange,
  }) async {
    final page = await orderSummariesPage(
      status: status,
      dateRange: dateRange,
      offset: 0,
      limit: 1000000,
    );
    return page.orders;
  }

  Future<OrderStatusCounts> orderStatusCounts({
    DateTimeRange? dateRange,
  }) async {
    final rows = await _ordersInRange(dateRange).get();
    var done = 0;
    var unfinished = 0;
    var picked = 0;
    for (final order in rows) {
      if (order.status == OrderStatus.done) {
        done += 1;
      } else {
        unfinished += 1;
      }
      if (order.status == OrderStatus.picked) {
        picked += 1;
      }
    }
    return OrderStatusCounts(
        done: done, unfinished: unfinished, picked: picked);
  }

  Future<PagedOrderSummaries> searchCompletedOrderSummaries({
    required OrderSearchMode mode,
    required String query,
    required int offset,
    required int limit,
  }) async {
    final text = query.trim();
    if (text.isEmpty || limit <= 0) {
      return const PagedOrderSummaries(
        orders: <OrderSummary>[],
        total: 0,
      );
    }

    final orderTable = _database.orders;
    final likeText = '%$text%';
    final countExp = orderTable.id.count();
    final countQuery = _database.selectOnly(orderTable)..addColumns([countExp]);
    countQuery.where(orderTable.status.equals(OrderStatus.done.index));
    switch (mode) {
      case OrderSearchMode.waybill:
        countQuery.where(orderTable.waybillNo.like(likeText));
      case OrderSearchMode.merchant:
        countQuery.where(orderTable.merchantName.like(likeText));
    }
    final total = (await countQuery.getSingle()).read(countExp) ?? 0;
    if (total == 0) {
      return const PagedOrderSummaries(
        orders: <OrderSummary>[],
        total: 0,
      );
    }

    final orders = switch (mode) {
      OrderSearchMode.waybill => await _searchCompletedOrdersByWaybill(
          query: text,
          likeText: likeText,
          offset: offset,
          limit: limit,
        ),
      OrderSearchMode.merchant => await _searchCompletedOrdersByMerchant(
          likeText: likeText,
          offset: offset,
          limit: limit,
        ),
    };
    return _summariesForOrders(orders: orders, total: total);
  }

  Future<List<Order>> _searchCompletedOrdersByWaybill({
    required String query,
    required String likeText,
    required int offset,
    required int limit,
  }) async {
    final exactOrders = await (_database.select(_database.orders)
          ..where(
            (table) =>
                table.status.equals(OrderStatus.done.index) &
                table.waybillNo.equals(query),
          ))
        .get();
    final result = <Order>[];
    if (offset < exactOrders.length) {
      result.addAll(exactOrders.skip(offset).take(limit));
    }
    final remaining = limit - result.length;
    if (remaining <= 0) {
      return result;
    }
    final partialOffset =
        offset > exactOrders.length ? offset - exactOrders.length : 0;
    final partialQuery = _database.select(_database.orders)
      ..where(
        (table) =>
            table.status.equals(OrderStatus.done.index) &
            table.waybillNo.like(likeText) &
            table.waybillNo.isNotValue(query),
      )
      ..orderBy([
        (table) => OrderingTerm.desc(table.orderDate),
        (table) => OrderingTerm.desc(table.createdAt),
        (table) => OrderingTerm.asc(table.waybillNo),
      ])
      ..limit(remaining, offset: partialOffset);
    result.addAll(await partialQuery.get());
    return result;
  }

  Future<List<Order>> _searchCompletedOrdersByMerchant({
    required String likeText,
    required int offset,
    required int limit,
  }) {
    final query = _database.select(_database.orders)
      ..where(
        (table) =>
            table.status.equals(OrderStatus.done.index) &
            table.merchantName.like(likeText),
      )
      ..orderBy([
        (table) => OrderingTerm.desc(table.orderDate),
        (table) => OrderingTerm.desc(table.createdAt),
        (table) => OrderingTerm.asc(table.waybillNo),
      ])
      ..limit(limit, offset: offset);
    return query.get();
  }

  Future<PagedOrderSummaries> _summariesForOrders({
    required List<Order> orders,
    required int total,
  }) async {
    if (orders.isEmpty) {
      return PagedOrderSummaries(
        orders: const <OrderSummary>[],
        total: total,
      );
    }
    final orderIds = orders.map((order) => order.id).toList();
    final items = await (_database.select(_database.orderItems)
          ..where((table) => table.orderId.isIn(orderIds)))
        .get();
    final productIds = items.map((item) => item.productId).toSet().toList();
    final batchIds = items.map((item) => item.batchId).toSet().toList();
    final products = productIds.isEmpty
        ? const <Product>[]
        : await (_database.select(_database.products)
              ..where((table) => table.id.isIn(productIds)))
            .get();
    final productsById = {for (final product in products) product.id: product};
    final batches = batchIds.isEmpty
        ? const <BatchRecord>[]
        : await (_database.select(_database.batches)
              ..where((table) => table.id.isIn(batchIds)))
            .get();
    final batchById = {
      for (final batch in batches) batch.id: batch,
    };
    final statByOrderId = <int, _OrderItemStats>{};
    for (final item in items) {
      final batch = batchById[item.batchId];
      final tsRequired = batch?.tsRequired ?? false;
      final location = batch?.location;
      statByOrderId.update(
        item.orderId,
        (value) => value.add(
          item.boxes,
          tsRequired: tsRequired,
          isException: item.isException,
          isPicked: item.isPicked,
          location: location,
        ),
        ifAbsent: () => _OrderItemStats(
          item.boxes,
          tsRequired: tsRequired,
          isException: item.isException,
          isPicked: item.isPicked,
          location: location,
        ),
      );
    }
    final summaries = <OrderSummary>[];
    for (final order in orders) {
      final stats = statByOrderId[order.id];
      summaries.add(
        OrderSummary(
          id: order.id,
          waybillNo: order.waybillNo,
          merchantName: order.merchantName,
          orderDate: order.orderDate,
          status: order.status,
          isUrgent: order.isUrgent && order.status != OrderStatus.done,
          scannerGun: order.scannerGun,
          itemCount: stats?.count ?? 0,
          totalBoxes: stats?.totalBoxes ?? 0,
          pickedItemCount: stats?.pickedCount ?? 0,
          hasTsRequired: stats?.hasTsRequired ?? false,
          hasException: stats?.hasException ?? false,
          locationsText: stats?.locationsText ?? '',
          batchPickingProgress: _batchPickingProgress(
            orderItems:
                items.where((item) => item.orderId == order.id).toList(),
            productsById: productsById,
            batchesById: batchById,
            status: order.status,
          ),
          restockSummaryText: _restockSummaryText(
            orderItems:
                items.where((item) => item.orderId == order.id).toList(),
            productsById: productsById,
            batchesById: batchById,
          ),
        ),
      );
    }
    return PagedOrderSummaries(orders: summaries, total: total);
  }

  Future<List<OrderRestockAggregate>> orderRestockAggregates({
    OrderStatus? status,
    DateTimeRange? dateRange,
    bool unfinishedOnly = false,
    bool urgentOnly = false,
    bool pickedOnly = false,
    List<String> merchantNames = const <String>[],
  }) async {
    final where = <String>['oi.is_picked = ${pickedOnly ? 1 : 0}'];
    final vars = <Variable<Object>>[];
    if (unfinishedOnly) {
      where.add('o.status != ?');
      vars.add(Variable.withInt(OrderStatus.done.index));
    } else if (status != null) {
      where.add('o.status = ?');
      vars.add(Variable.withInt(status.index));
    }
    if (dateRange != null) {
      final start = DateTime(
        dateRange.start.year,
        dateRange.start.month,
        dateRange.start.day,
      );
      final end = DateTime(
        dateRange.end.year,
        dateRange.end.month,
        dateRange.end.day,
        23,
        59,
        59,
      );
      where.add('o.order_date BETWEEN ? AND ?');
      vars.add(Variable.withDateTime(start));
      vars.add(Variable.withDateTime(end));
    }
    if (urgentOnly) {
      where.add('o.is_urgent = 1 AND o.status != 2');
    }
    if (merchantNames.isNotEmpty) {
      where.add(
        'o.merchant_name IN (${List.filled(merchantNames.length, '?').join(', ')})',
      );
      vars.addAll(merchantNames.map(Variable.withString));
    }
    final whereSql = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final rows = await _database
        .customSelect(
          '''
      SELECT
        b.id AS batch_id,
        p.code AS product_code,
        b.actual_batch AS actual_batch,
        b.date_batch AS date_batch,
        b.location AS location,
        SUM(oi.boxes) AS total_boxes,
        MAX(b.boxes_per_layer) AS boxes_per_layer,
        MAX(b.boxes_per_board) AS boxes_per_board
      FROM order_items oi
      INNER JOIN orders o ON o.id = oi.order_id
      INNER JOIN products p ON p.id = oi.product_id
      INNER JOIN batches b ON b.id = oi.batch_id
      $whereSql
      GROUP BY b.id, p.code, b.actual_batch, b.date_batch
      ORDER BY p.code ASC, b.date_batch ASC, b.actual_batch ASC
      ''',
          variables: vars,
          readsFrom: {
            _database.orderItems,
            _database.orders,
            _database.products,
            _database.batches,
          },
        )
        .get();
    final variants = await _batchCodesByProductDate();
    final stockDao = StockDao(_database);
    final result = <OrderRestockAggregate>[];
    for (final row in rows) {
      final productCode = row.data['product_code'] as String? ?? '';
      final dateBatch = row.data['date_batch'] as String? ?? '';
      final batchId = row.data['batch_id'] as int? ?? 0;
      if (productCode.isEmpty) {
        continue;
      }
      final availableAfterReserveBoxes =
          batchId > 0 ? await _availableBoxesForBatch(batchId) : 0;
      final currentBoxes =
          batchId > 0 ? await stockDao.currentBoxesForBatch(batchId) : 0;
      final pickedUnfinishedBoxes =
          batchId > 0 ? await _pickedUnfinishedBoxesForBatch(batchId) : 0;
      final actualInventoryBoxes = currentBoxes > pickedUnfinishedBoxes
          ? currentBoxes - pickedUnfinishedBoxes
          : 0;
      result.add(
        OrderRestockAggregate(
          batchId: batchId,
          productCode: productCode,
          actualBatch: row.data['actual_batch'] as String? ?? '',
          dateBatch: dateBatch,
          location: row.data['location'] as String?,
          totalBoxes: (row.data['total_boxes'] as int?) ?? 0,
          boxesPerBoard: (row.data['boxes_per_board'] as int?) ?? 1,
          boxesPerLayer: row.data['boxes_per_layer'] as int?,
          batchCodeVariants:
              variants['$productCode|$dateBatch'] ?? const <String>[],
          availableAfterReserveBoxes: availableAfterReserveBoxes,
          actualInventoryBoxes: actualInventoryBoxes,
        ),
      );
    }
    return result;
  }

  Future<List<OrderRestockWaybillLine>> orderRestockWaybillLines({
    required String productCode,
    required String actualBatch,
    required String dateBatch,
    OrderStatus? status,
    DateTimeRange? dateRange,
    bool unfinishedOnly = false,
    bool urgentOnly = false,
    bool pickedOnly = false,
    List<String> merchantNames = const <String>[],
  }) async {
    final where = <String>[
      'p.code = ?',
      'b.actual_batch = ?',
      'b.date_batch = ?',
      'oi.is_picked = ${pickedOnly ? 1 : 0}',
    ];
    final vars = <Variable<Object>>[
      Variable.withString(productCode),
      Variable.withString(actualBatch),
      Variable.withString(dateBatch),
    ];
    if (unfinishedOnly) {
      where.add('o.status != ?');
      vars.add(Variable.withInt(OrderStatus.done.index));
    } else if (status != null) {
      where.add('o.status = ?');
      vars.add(Variable.withInt(status.index));
    }
    if (dateRange != null) {
      final start = DateTime(
        dateRange.start.year,
        dateRange.start.month,
        dateRange.start.day,
      );
      final end = DateTime(
        dateRange.end.year,
        dateRange.end.month,
        dateRange.end.day,
        23,
        59,
        59,
      );
      where.add('o.order_date BETWEEN ? AND ?');
      vars.add(Variable.withDateTime(start));
      vars.add(Variable.withDateTime(end));
    }
    if (urgentOnly) {
      where.add('o.is_urgent = 1 AND o.status != 2');
    }
    if (merchantNames.isNotEmpty) {
      where.add(
        'o.merchant_name IN (${List.filled(merchantNames.length, '?').join(', ')})',
      );
      vars.addAll(merchantNames.map(Variable.withString));
    }
    final rows = await _database
        .customSelect(
          '''
      SELECT
        o.id AS order_id,
        o.waybill_no,
        o.scanner_gun,
        o.merchant_name,
        o.order_date,
        o.status,
        (
          SELECT COUNT(DISTINCT all_oi.batch_id)
          FROM order_items all_oi
          WHERE all_oi.order_id = o.id
        ) AS batch_count,
        SUM(oi.boxes) AS total_boxes,
        MAX(b.boxes_per_layer) AS boxes_per_layer,
        MAX(b.boxes_per_board) AS boxes_per_board,
        SUM(CASE WHEN oi.is_picked = 1 THEN 1 ELSE 0 END) AS picked_line_count,
        COUNT(*) AS line_count
      FROM order_items oi
      INNER JOIN orders o ON o.id = oi.order_id
      INNER JOIN products p ON p.id = oi.product_id
      INNER JOIN batches b ON b.id = oi.batch_id
      WHERE ${where.join(' AND ')}
      GROUP BY b.id, o.id, o.waybill_no, o.scanner_gun, o.merchant_name, o.order_date, o.status
      ORDER BY o.order_date DESC, o.created_at DESC
      ''',
          variables: vars,
          readsFrom: {
            _database.orderItems,
            _database.orders,
            _database.products,
            _database.batches,
          },
        )
        .get();
    return rows
        .map(
          (row) => OrderRestockWaybillLine(
            orderId: row.data['order_id'] as int? ?? 0,
            waybillNo: row.data['waybill_no'] as String? ?? '',
            scannerGun: row.data['scanner_gun'] as String?,
            merchantName: row.data['merchant_name'] as String? ?? '',
            orderDate: _parseSqlDateTime(row.data['order_date']),
            status: OrderStatus.values[(row.data['status'] as int?) ?? 0],
            batchCount: (row.data['batch_count'] as int?) ?? 0,
            totalBoxes: (row.data['total_boxes'] as int?) ?? 0,
            boxesPerBoard: (row.data['boxes_per_board'] as int?) ?? 1,
            boxesPerLayer: row.data['boxes_per_layer'] as int?,
            pickedLineCount: (row.data['picked_line_count'] as int?) ?? 0,
            lineCount: (row.data['line_count'] as int?) ?? 0,
          ),
        )
        .where((row) => row.orderId > 0)
        .toList(growable: false);
  }

  Future<List<String>> orderRestockDuplicateMerchants({
    OrderStatus? status,
    DateTimeRange? dateRange,
    bool unfinishedOnly = false,
    bool urgentOnly = false,
  }) async {
    final where = <String>['oi.is_picked = 0'];
    final vars = <Variable<Object>>[];
    if (unfinishedOnly) {
      where.add('o.status != ?');
      vars.add(Variable.withInt(OrderStatus.done.index));
    } else if (status != null) {
      where.add('o.status = ?');
      vars.add(Variable.withInt(status.index));
    }
    if (dateRange != null) {
      final start = DateTime(
        dateRange.start.year,
        dateRange.start.month,
        dateRange.start.day,
      );
      final end = DateTime(
        dateRange.end.year,
        dateRange.end.month,
        dateRange.end.day,
        23,
        59,
        59,
      );
      where.add('o.order_date BETWEEN ? AND ?');
      vars.add(Variable.withDateTime(start));
      vars.add(Variable.withDateTime(end));
    }
    if (urgentOnly) {
      where.add('o.is_urgent = 1 AND o.status != 2');
    }
    final rows = await _database
        .customSelect(
          '''
      SELECT
        o.merchant_name AS merchant_name,
        COUNT(DISTINCT o.id) AS order_count
      FROM order_items oi
      INNER JOIN orders o ON o.id = oi.order_id
      WHERE ${where.join(' AND ')}
      GROUP BY o.merchant_name
      HAVING COUNT(DISTINCT o.id) > 1
      ORDER BY order_count DESC, o.merchant_name ASC
      ''',
          variables: vars,
          readsFrom: {
            _database.orderItems,
            _database.orders,
          },
        )
        .get();
    return rows
        .map((row) => row.data['merchant_name'] as String? ?? '')
        .where((merchant) => merchant.trim().isNotEmpty)
        .toList(growable: false);
  }

  Future<Map<String, List<String>>> _batchCodesByProductDate() async {
    final rows = await _database.customSelect(
      '''
      SELECT
        p.code AS product_code,
        b.date_batch AS date_batch,
        b.actual_batch AS actual_batch
      FROM batches b
      INNER JOIN products p ON p.id = b.product_id
      ORDER BY p.code ASC, b.date_batch ASC, b.actual_batch ASC
      ''',
      readsFrom: {
        _database.products,
        _database.batches,
      },
    ).get();
    final result = <String, List<String>>{};
    for (final row in rows) {
      final productCode = row.data['product_code'] as String? ?? '';
      final dateBatch = row.data['date_batch'] as String? ?? '';
      final actualBatch = row.data['actual_batch'] as String? ?? '';
      if (productCode.isEmpty || dateBatch.isEmpty || actualBatch.isEmpty) {
        continue;
      }
      result
          .putIfAbsent('$productCode|$dateBatch', () => <String>[])
          .add(actualBatch);
    }
    return result;
  }

  DateTime _parseSqlDateTime(Object? value) {
    if (value is DateTime) {
      return value;
    }
    if (value is int) {
      // Drift/customSelect may surface epoch time as seconds, milliseconds,
      // or microseconds depending on platform/driver. Normalize defensively.
      if (value > 1000000000000000) {
        return DateTime.fromMicrosecondsSinceEpoch(value);
      }
      if (value > 1000000000000) {
        return DateTime.fromMillisecondsSinceEpoch(value);
      }
      return DateTime.fromMillisecondsSinceEpoch(value * 1000);
    }
    if (value is String) {
      return DateTime.tryParse(value) ?? DateTime(1970);
    }
    return DateTime(1970);
  }

  Future<PagedOrderSummaries> orderSummariesPage({
    OrderStatus? status,
    DateTimeRange? dateRange,
    bool unfinishedOnly = false,
    bool exceptionOnly = false,
    bool urgentOnly = false,
    required int offset,
    required int limit,
  }) async {
    final exceptionOrderIds = exceptionOnly
        ? await _exceptionOrderIdsPage(
            status: status,
            dateRange: dateRange,
            unfinishedOnly: unfinishedOnly,
            urgentOnly: urgentOnly,
            offset: offset,
            limit: limit,
          )
        : null;
    if (exceptionOnly && exceptionOrderIds!.ids.isEmpty) {
      return PagedOrderSummaries(
        orders: const <OrderSummary>[],
        total: exceptionOrderIds.total,
      );
    }
    final orderTable = _database.orders;
    final countExp = orderTable.id.count();
    final countQuery = _database.selectOnly(orderTable)..addColumns([countExp]);
    if (unfinishedOnly) {
      countQuery.where(orderTable.status.isNotValue(OrderStatus.done.index));
    } else if (status != null) {
      countQuery.where(orderTable.status.equals(status.index));
    }
    if (dateRange != null) {
      final start = DateTime(
        dateRange.start.year,
        dateRange.start.month,
        dateRange.start.day,
      );
      final end = DateTime(
        dateRange.end.year,
        dateRange.end.month,
        dateRange.end.day,
        23,
        59,
        59,
      );
      countQuery.where(orderTable.orderDate.isBetweenValues(start, end));
    }
    if (urgentOnly) {
      countQuery.where(orderTable.isUrgent.equals(true) &
          orderTable.status.isNotValue(OrderStatus.done.index));
    }
    final total = exceptionOnly
        ? exceptionOrderIds!.total
        : (await countQuery.getSingle()).read(countExp) ?? 0;

    final query = _database.select(_database.orders);
    if (exceptionOnly) {
      query.where((table) => table.id.isIn(exceptionOrderIds!.ids));
    }
    if (unfinishedOnly) {
      query.where((table) => table.status.isNotValue(OrderStatus.done.index));
    } else if (status != null) {
      query.where((table) => table.status.equals(status.index));
    }
    if (dateRange != null) {
      final start = DateTime(
        dateRange.start.year,
        dateRange.start.month,
        dateRange.start.day,
      );
      final end = DateTime(
        dateRange.end.year,
        dateRange.end.month,
        dateRange.end.day,
        23,
        59,
        59,
      );
      query.where((table) => table.orderDate.isBetweenValues(start, end));
    }
    if (urgentOnly) {
      query.where((table) =>
          table.isUrgent.equals(true) &
          table.status.isNotValue(OrderStatus.done.index));
    }
    if (!exceptionOnly) {
      query.orderBy([
        (table) => OrderingTerm.desc(
            table.isUrgent & table.status.isNotValue(OrderStatus.done.index)),
        (table) => OrderingTerm.asc(table.status),
        (table) => OrderingTerm.desc(table.orderDate),
        (table) => OrderingTerm.desc(table.createdAt),
        (table) => OrderingTerm.asc(table.waybillNo),
      ]);
      query.limit(limit, offset: offset);
    }

    final orders = await query.get();
    if (exceptionOnly) {
      orders.sort(
        (a, b) =>
            exceptionOrderIds!.ids.indexOf(a.id) -
            exceptionOrderIds.ids.indexOf(b.id),
      );
    }
    if (orders.isEmpty) {
      return PagedOrderSummaries(
        orders: const <OrderSummary>[],
        total: total,
      );
    }
    final orderIds = orders.map((order) => order.id).toList();
    final items = await (_database.select(_database.orderItems)
          ..where((table) => table.orderId.isIn(orderIds)))
        .get();
    final productIds = items.map((item) => item.productId).toSet().toList();
    final batchIds = items.map((item) => item.batchId).toSet().toList();
    final products = productIds.isEmpty
        ? const <Product>[]
        : await (_database.select(_database.products)
              ..where((table) => table.id.isIn(productIds)))
            .get();
    final productsById = {for (final product in products) product.id: product};
    final batches = batchIds.isEmpty
        ? const <BatchRecord>[]
        : await (_database.select(_database.batches)
              ..where((table) => table.id.isIn(batchIds)))
            .get();
    final batchById = {
      for (final batch in batches) batch.id: batch,
    };
    final statByOrderId = <int, _OrderItemStats>{};
    for (final item in items) {
      final batch = batchById[item.batchId];
      final tsRequired = batch?.tsRequired ?? false;
      final location = batch?.location;
      statByOrderId.update(
        item.orderId,
        (value) => value.add(
          item.boxes,
          tsRequired: tsRequired,
          isException: item.isException,
          isPicked: item.isPicked,
          location: location,
        ),
        ifAbsent: () => _OrderItemStats(
          item.boxes,
          tsRequired: tsRequired,
          isException: item.isException,
          isPicked: item.isPicked,
          location: location,
        ),
      );
    }
    final summaries = <OrderSummary>[];
    for (final order in orders) {
      final stats = statByOrderId[order.id];
      summaries.add(
        OrderSummary(
          id: order.id,
          waybillNo: order.waybillNo,
          merchantName: order.merchantName,
          orderDate: order.orderDate,
          status: order.status,
          isUrgent: order.isUrgent && order.status != OrderStatus.done,
          scannerGun: order.scannerGun,
          itemCount: stats?.count ?? 0,
          totalBoxes: stats?.totalBoxes ?? 0,
          pickedItemCount: stats?.pickedCount ?? 0,
          hasTsRequired: stats?.hasTsRequired ?? false,
          hasException: stats?.hasException ?? false,
          locationsText: stats?.locationsText ?? '',
          batchPickingProgress: _batchPickingProgress(
            orderItems:
                items.where((item) => item.orderId == order.id).toList(),
            productsById: productsById,
            batchesById: batchById,
            status: order.status,
          ),
          restockSummaryText: _restockSummaryText(
            orderItems:
                items.where((item) => item.orderId == order.id).toList(),
            productsById: productsById,
            batchesById: batchById,
          ),
        ),
      );
    }
    return PagedOrderSummaries(orders: summaries, total: total);
  }

  Future<_ExceptionOrderIdsPage> _exceptionOrderIdsPage({
    OrderStatus? status,
    DateTimeRange? dateRange,
    bool unfinishedOnly = false,
    bool urgentOnly = false,
    required int offset,
    required int limit,
  }) async {
    final where = <String>[
      'oi.is_exception = 1',
      if (urgentOnly) 'o.is_urgent=1 AND o.status!=2'
    ];
    final vars = <Variable<Object>>[];
    if (unfinishedOnly) {
      where.add('o.status != ?');
      vars.add(Variable.withInt(OrderStatus.done.index));
    } else if (status != null) {
      where.add('o.status = ?');
      vars.add(Variable.withInt(status.index));
    }
    if (dateRange != null) {
      final start = DateTime(
        dateRange.start.year,
        dateRange.start.month,
        dateRange.start.day,
      );
      final end = DateTime(
        dateRange.end.year,
        dateRange.end.month,
        dateRange.end.day,
        23,
        59,
        59,
      );
      where.add('o.order_date BETWEEN ? AND ?');
      vars.add(Variable.withDateTime(start));
      vars.add(Variable.withDateTime(end));
    }
    final whereSql = where.join(' AND ');
    final totalRow = await _database
        .customSelect(
          '''
      SELECT COUNT(DISTINCT o.id) AS total
      FROM orders o
      INNER JOIN order_items oi ON oi.order_id = o.id
      WHERE $whereSql
      ''',
          variables: vars,
          readsFrom: {_database.orders, _database.orderItems},
        )
        .getSingle();
    final rows = await _database.customSelect(
      '''
      SELECT DISTINCT o.id AS order_id, o.order_date, o.created_at
      FROM orders o
      INNER JOIN order_items oi ON oi.order_id = o.id
      WHERE $whereSql
      ORDER BY CASE WHEN o.is_urgent=1 AND o.status!=2 THEN 0 ELSE 1 END ASC, o.order_date DESC, o.created_at DESC
      LIMIT ? OFFSET ?
      ''',
      variables: [
        ...vars,
        Variable.withInt(limit),
        Variable.withInt(offset),
      ],
      readsFrom: {_database.orders, _database.orderItems},
    ).get();
    return _ExceptionOrderIdsPage(
      ids: rows
          .map((row) => row.data['order_id'] as int?)
          .whereType<int>()
          .toList(growable: false),
      total: (totalRow.data['total'] as int?) ?? 0,
    );
  }

  Future<OrderDetail> orderDetail(int orderId) async {
    final order = await (_database.select(_database.orders)
          ..where((table) => table.id.equals(orderId)))
        .getSingle();
    final items = await (_database.select(_database.orderItems)
          ..where((table) => table.orderId.equals(orderId)))
        .get();
    if (items.isEmpty) {
      return OrderDetail(order: order, lines: const <OrderDetailLine>[]);
    }
    final productIds = items.map((item) => item.productId).toSet().toList();
    final batchIds = items.map((item) => item.batchId).toSet().toList();
    final products = await (_database.select(_database.products)
          ..where((table) => table.id.isIn(productIds)))
        .get();
    final batches = await (_database.select(_database.batches)
          ..where((table) => table.id.isIn(batchIds)))
        .get();
    final productsById = {for (final product in products) product.id: product};
    final batchesById = {for (final batch in batches) batch.id: batch};
    final lines = <OrderDetailLine>[];

    for (final item in items) {
      final product = productsById[item.productId];
      final batch = batchesById[item.batchId];
      if (product == null || batch == null) {
        continue;
      }
      lines.add(
        OrderDetailLine(
          item: item,
          product: product,
          batch: batch,
          availableAfterReserveBoxes:
              await _availableBoxesForBatch(item.batchId),
        ),
      );
    }

    return OrderDetail(order: order, lines: lines);
  }

  SimpleSelectStatement<$OrdersTable, Order> _ordersInRange(
    DateTimeRange? dateRange,
  ) {
    final query = _database.select(_database.orders);
    if (dateRange != null) {
      final start = DateTime(
        dateRange.start.year,
        dateRange.start.month,
        dateRange.start.day,
      );
      final end = DateTime(
        dateRange.end.year,
        dateRange.end.month,
        dateRange.end.day,
        23,
        59,
        59,
      );
      query.where((table) => table.orderDate.isBetweenValues(start, end));
    }
    return query;
  }

  List<OrderBatchPickingProgress> _batchPickingProgress({
    required List<OrderItem> orderItems,
    required Map<int, Product> productsById,
    required Map<int, BatchRecord> batchesById,
    required OrderStatus status,
  }) {
    final grouped = <int, List<OrderItem>>{};
    final sorted = orderItems.toList()..sort((a, b) => a.id.compareTo(b.id));
    for (final item in sorted) {
      (grouped[item.batchId] ??= []).add(item);
    }
    final complete = status == OrderStatus.done || status == OrderStatus.picked;
    return [
      for (final entry in grouped.entries)
        if (batchesById[entry.key] != null &&
            productsById[entry.value.first.productId] != null)
          OrderBatchPickingProgress(
            batchId: entry.key,
            productCode: productsById[entry.value.first.productId]!.code,
            actualBatch: batchesById[entry.key]!.actualBatch,
            dateBatch: batchesById[entry.key]!.dateBatch,
            requiresTs: batchesById[entry.key]!.tsRequired,
            totalItems: entry.value.length,
            boxes: entry.value.fold<int>(0, (sum, item) => sum + item.boxes),
            boxesPerBoard:
                entry.value.map((item) => item.boxesPerBoard).toSet().length ==
                        1
                    ? entry.value.first.boxesPerBoard
                    : null,
            pickedItems: complete
                ? entry.value.length
                : entry.value.where((item) => item.isPicked).length,
          ),
    ];
  }

  String _restockSummaryText({
    required List<OrderItem> orderItems,
    required Map<int, Product> productsById,
    required Map<int, BatchRecord> batchesById,
  }) {
    final boxesByProductDate = <String, _RestockBoxesAccumulator>{};
    for (final item in orderItems) {
      final product = productsById[item.productId];
      final batch = batchesById[item.batchId];
      if (product == null || batch == null || item.boxesPerBoard <= 0) {
        continue;
      }
      final key = '${product.code}|${batch.dateBatch}|${batch.id}';
      boxesByProductDate.update(
        key,
        (value) => value.add(boxes: item.boxes),
        ifAbsent: () => _RestockBoxesAccumulator(
          totalBoxes: item.boxes,
          boxesPerBoard: item.boxesPerBoard,
          boxesPerLayer: batch.boxesPerLayer,
        ),
      );
    }
    if (boxesByProductDate.isEmpty) {
      return '';
    }
    final entries = boxesByProductDate.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((entry) {
      final parts = entry.key.split('|');
      final code = parts.first;
      final dateBatch = parts.length > 1 ? parts[1] : '';
      final text = BoardCalculator.format(
        boxes: entry.value.totalBoxes,
        boxesPerBoard: entry.value.boxesPerBoard,
        boxesPerLayer: entry.value.boxesPerLayer,
      );
      return '$code $dateBatch 需$text';
    }).join(' / ');
  }
}

class PendingOrderItemInput {
  const PendingOrderItemInput({
    required this.productId,
    required this.batchId,
    required this.boxes,
    required this.boxesPerBoard,
    required this.piecesPerBox,
  });

  final int productId;
  final int batchId;
  final int boxes;
  final int boxesPerBoard;
  final int piecesPerBox;
}

class OrderItemDeleteNotAllowedException implements Exception {
  const OrderItemDeleteNotAllowedException();

  @override
  String toString() => 'OrderItemDeleteNotAllowedException';
}

class OrderItemUpdateNotAllowedException implements Exception {
  const OrderItemUpdateNotAllowedException();

  @override
  String toString() => 'OrderItemUpdateNotAllowedException';
}

class DuplicateOrderItemException implements Exception {
  const DuplicateOrderItemException({
    required this.orderId,
    required this.itemId,
    required this.currentBoxes,
    required this.productId,
    required this.batchId,
  });

  final int orderId;
  final int itemId;
  final int currentBoxes;
  final int productId;
  final int batchId;

  @override
  String toString() {
    return 'DuplicateOrderItemException(orderId: $orderId, itemId: $itemId, currentBoxes: $currentBoxes, productId: $productId, batchId: $batchId)';
  }
}

class DuplicateWaybillNoException implements Exception {
  const DuplicateWaybillNoException({
    required this.waybillNo,
    required this.existingOrderId,
  });

  final String waybillNo;
  final int existingOrderId;

  @override
  String toString() {
    return 'DuplicateWaybillNoException(waybillNo: $waybillNo, existingOrderId: $existingOrderId)';
  }
}

class OrderBatchPickingProgress {
  const OrderBatchPickingProgress({
    required this.batchId,
    required this.productCode,
    required this.actualBatch,
    required this.requiresTs,
    required this.pickedItems,
    required this.totalItems,
    this.boxes = 0,
    this.boxesPerBoard,
    this.dateBatch = '',
  });
  final int batchId, pickedItems, totalItems;
  final int boxes;
  final int? boxesPerBoard;
  final String productCode, actualBatch, dateBatch;
  final bool requiresTs;
  String get boardLabel {
    final size = boxesPerBoard;
    if (size == null || size <= 0 || boxes < size) return '';
    final rest = boxes % size;
    return '${boxes ~/ size}板${rest == 0 ? '' : '+$rest箱'}';
  }

  double get fraction => totalItems == 0 ? 0 : pickedItems / totalItems;
}

class OrderSummary {
  const OrderSummary({
    required this.id,
    required this.waybillNo,
    required this.merchantName,
    required this.orderDate,
    required this.status,
    required this.scannerGun,
    required this.itemCount,
    required this.totalBoxes,
    required this.pickedItemCount,
    required this.hasTsRequired,
    required this.hasException,
    required this.locationsText,
    required this.restockSummaryText,
    this.batchPickingProgress = const [],
    this.isUrgent = false,
  });

  final int id;
  final String waybillNo;
  final String merchantName;
  final DateTime orderDate;
  final OrderStatus status;
  final bool isUrgent;
  bool get needsTodayShipping => isUrgent && status != OrderStatus.done;
  final String? scannerGun;
  final int itemCount;
  final int totalBoxes;
  final int pickedItemCount;
  final bool hasTsRequired;
  final bool hasException;
  final String locationsText;
  final String restockSummaryText;
  final List<OrderBatchPickingProgress> batchPickingProgress;

  String get dateText =>
      '${orderDate.year}.${orderDate.month}.${orderDate.day}';
}

class PagedOrderSummaries {
  const PagedOrderSummaries({
    required this.orders,
    required this.total,
  });

  final List<OrderSummary> orders;
  final int total;
}

class OrderStatusCounts {
  const OrderStatusCounts({
    required this.done,
    required this.unfinished,
    required this.picked,
  });

  final int done;
  final int unfinished;
  final int picked;
}

class OrderRestockAggregate {
  const OrderRestockAggregate({
    required this.batchId,
    required this.productCode,
    required this.actualBatch,
    required this.dateBatch,
    required this.location,
    required this.totalBoxes,
    required this.boxesPerBoard,
    this.boxesPerLayer,
    required this.batchCodeVariants,
    required this.availableAfterReserveBoxes,
    required this.actualInventoryBoxes,
  });

  final int batchId;
  final String productCode;
  final String actualBatch;
  final String dateBatch;
  final String? location;
  final int totalBoxes;
  final int boxesPerBoard;
  final int? boxesPerLayer;
  final List<String> batchCodeVariants;
  final int availableAfterReserveBoxes;
  final int actualInventoryBoxes;
}

class OrderRestockWaybillLine {
  const OrderRestockWaybillLine({
    required this.orderId,
    required this.waybillNo,
    required this.scannerGun,
    required this.merchantName,
    required this.orderDate,
    required this.status,
    required this.batchCount,
    required this.totalBoxes,
    required this.boxesPerBoard,
    this.boxesPerLayer,
    required this.pickedLineCount,
    required this.lineCount,
  });

  final int orderId;
  final String waybillNo;
  final String? scannerGun;
  final String merchantName;
  final DateTime orderDate;
  final OrderStatus status;
  final int batchCount;
  final int totalBoxes;
  final int boxesPerBoard;
  final int? boxesPerLayer;
  final int pickedLineCount;
  final int lineCount;

  bool get isFullyPicked =>
      lineCount > 0 && pickedLineCount > 0 && pickedLineCount == lineCount;

  bool get isPartiallyPicked =>
      pickedLineCount > 0 && pickedLineCount < lineCount;
}

class _ExceptionOrderIdsPage {
  const _ExceptionOrderIdsPage({
    required this.ids,
    required this.total,
  });

  final List<int> ids;
  final int total;
}

class _RestockBoxesAccumulator {
  const _RestockBoxesAccumulator({
    required this.totalBoxes,
    required this.boxesPerBoard,
    this.boxesPerLayer,
  });

  final int totalBoxes;
  final int boxesPerBoard;
  final int? boxesPerLayer;

  _RestockBoxesAccumulator add({required int boxes}) {
    return _RestockBoxesAccumulator(
      totalBoxes: totalBoxes + boxes,
      boxesPerBoard: boxesPerBoard,
      boxesPerLayer: boxesPerLayer,
    );
  }
}

class OrderDetail {
  const OrderDetail({
    required this.order,
    required this.lines,
  });

  final Order order;
  final List<OrderDetailLine> lines;
}

class OrderDetailLine {
  const OrderDetailLine({
    required this.item,
    required this.product,
    required this.batch,
    required this.availableAfterReserveBoxes,
  });

  final OrderItem item;
  final Product product;
  final BatchRecord batch;
  final int availableAfterReserveBoxes;
}

class _OrderItemStats {
  _OrderItemStats(
    this.totalBoxes, {
    required bool tsRequired,
    required bool isException,
    required bool isPicked,
    String? location,
  })  : hasTsRequired = tsRequired,
        hasException = isException,
        pickedCount = isPicked ? 1 : 0 {
    if (location != null && location.isNotEmpty) {
      _locations.add(location);
    }
  }

  int count = 1;
  int totalBoxes;
  int pickedCount;
  bool hasTsRequired;
  bool hasException;
  final Set<String> _locations = <String>{};

  String get locationsText {
    if (_locations.isEmpty) {
      return '';
    }
    final locations = _locations.toList()..sort();
    if (locations.length <= 2) {
      return locations.join(' / ');
    }
    return '${locations.take(2).join(' / ')} 等${locations.length}个库位';
  }

  _OrderItemStats add(
    int boxes, {
    required bool tsRequired,
    required bool isException,
    required bool isPicked,
    String? location,
  }) {
    count += 1;
    totalBoxes += boxes;
    if (isPicked) {
      pickedCount += 1;
    }
    hasTsRequired = hasTsRequired || tsRequired;
    hasException = hasException || isException;
    if (location != null && location.isNotEmpty) {
      _locations.add(location);
    }
    return this;
  }
}
