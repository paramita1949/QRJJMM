part of 'jiemei_tools.dart';

class _Draft {
  _Draft(this.input, this.preview)
      : expires = DateTime.now().add(const Duration(minutes: 10));
  final Json input, preview;
  final DateTime expires;
  Json? receipt;

  void check() {
    if (!DateTime.now().isBefore(expires)) {
      throw const FormatException('草稿已过期，请重新预览');
    }
  }
}

extension _OrderDrafts on JiemeiTools {
  Future<Json> _recognize(String encoded) async {
    if (_recognizing) throw const FormatException('正在识别其他截图，请稍后重试');
    _recognizing = true;
    try {
      final bytes = base64Decode(encoded);
      final decoder = img.findDecoderForData(bytes);
      if (decoder is! img.PngDecoder && decoder is! img.JpegDecoder) {
        throw const FormatException();
      }
      final info = decoder?.startDecode(bytes);
      if (info == null ||
          info.width * info.height > 20000000 ||
          info.numFrames != 1) {
        throw const FormatException();
      }
      final prepared =
          await const AiOcrImagePreparer().prepareClipboardImage(bytes);
      try {
        _check();
        final history = await OrderDao(db).recentMerchantNames();
        _check();
        final source = await (ocr ?? const ConfiguredWaybillOcrService())
            .recognize(prepared.file, merchantHistoryNames: history);
        _check();
        final match = await WaybillOcrMatcher(ProductDao(db)).match(source);
        final fields = {
          'waybillNo': source.waybillNo,
          'merchantName': source.merchantName,
          'orderDate': match.orderDate == null
              ? source.orderDateText
              : dayText(match.orderDate!),
          if (source.totalBoxes > 0) 'totalBoxes': source.totalBoxes,
          'rows': [
            for (final r in source.rows)
              {
                'productCode': r.productCode,
                'actualBatch': r.actualBatch,
                if (r.dateBatch.isNotEmpty) 'dateBatch': r.dateBatch,
                'boxes': r.boxes
              }
          ],
        };
        return {
          'prepareArguments': fields,
          'warnings': source.warnings,
          'sourceProductNames': [for (final r in source.rows) r.productName],
          'suggestions': [
            for (final l in match.lines)
              {
                'status': l.resolvedStatus.name,
                'productCode': l.product?.code,
                'batchId': l.batch?.id,
                'actualBatch': l.batch?.actualBatch,
                'dateBatch': l.batch?.dateBatch,
                'boxes': l.boxes,
                'messages': [...l.messages, ...l.reasons],
                'candidates': [
                  for (final b in l.candidateBatches.take(10))
                    {
                      'batchId': b.id,
                      'actualBatch': b.actualBatch,
                      'dateBatch': b.dateBatch
                    }
                ]
              }
          ]
        };
      } finally {
        await prepared.dispose();
      }
    } catch (_) {
      throw const FormatException(
          '截图识别失败，请检查单帧 PNG/JPEG（最多 6 MiB、2000 万像素）及 AI 设置，或由客户端识别后预览。');
    } finally {
      _recognizing = false;
    }
  }

  Future<Json> _prepare(Json args) async {
    final input = jsonDecode(jsonEncode(args)) as Json;
    final preview = await db.transaction(() => _resolve(input));
    _check();
    _drafts.removeWhere((_, d) => !DateTime.now().isBefore(d.expires));
    if (_drafts.length >= 100) throw const FormatException('短时间内预览过多，请稍后重试');
    final id = randomKey();
    final draft = _Draft(input, preview);
    _drafts[id] = draft;
    return {
      'draftId': id,
      'expiresAt': draft.expires.toUtc().toIso8601String(),
      ...preview
    };
  }

  // Match exact identities only. OCR approximations are suggestions, not inventory keys.
  Future<Json> _resolve(Json args) async {
    final raw =
        (args['waybillNo'] as String).trim().replaceFirst(RegExp(r'^0+'), '');
    final number = raw.isEmpty ? '0' : raw;
    final date = _date(args['orderDate']);
    final existing = await (db.select(db.orders)
          ..where((o) => o.waybillNo.equals(number))
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) throw const FormatException('运单号已存在，请查询原单');
    final lines = <int, Json>{};
    var total = 0;
    for (final Json item in args['rows']) {
      final String code = item['productCode'].trim(),
          actual = item['actualBatch'].trim();
      final int boxes = item['boxes'];
      final product = await (db.select(db.products)
            ..where((p) => p.code.equals(code)))
          .getSingleOrNull();
      if (product == null) throw FormatException('产品 $code 不存在，请查询库存核对');
      final found = await (db.select(db.batches)
            ..where((b) =>
                b.productId.equals(product.id) & b.actualBatch.equals(actual)))
          .get();
      final matches = found.where((b) =>
          (item['batchId'] == null || b.id == item['batchId']) &&
          (item['dateBatch'] == null || b.dateBatch == item['dateBatch']));
      if (matches.length != 1) {
        throw FormatException(
            '$code · $actual 批次不匹配或不唯一，请用 inventory.query 核对并指定 batchId');
      }
      final batch = matches.single;
      if (batch.boxesPerBoard <= 0 || product.piecesPerBox <= 0) {
        throw FormatException('$code 包装信息不完整');
      }
      final line = lines[batch.id] ??= {
        'productId': product.id,
        'productCode': product.code,
        'productName': product.name,
        'batchId': batch.id,
        'actualBatch': batch.actualBatch,
        'dateBatch': batch.dateBatch,
        'boxesPerBoard': batch.boxesPerBoard,
        'piecesPerBox': product.piecesPerBox,
        'boxes': 0,
        'availableBoxes': await OrderDao(db).availableBoxesForBatch(batch.id)
      };
      line['boxes'] += boxes;
      total += boxes;
      if (line['boxes'] > line['availableBoxes']) {
        throw FormatException(
            '$code · $actual 可用库存不足，当前 ${line['availableBoxes']} 箱');
      }
    }
    if (args['totalBoxes'] != null && args['totalBoxes'] != total) {
      throw const FormatException('截图总箱数与明细不一致，请核对');
    }
    return {
      'waybillNo': number,
      'merchantName': args['merchantName'].trim(),
      'orderDate': dayText(date),
      'rows': lines.values.toList(),
      'totalBoxes': total
    };
  }

  Future<Json> _commit(String id) async {
    final draft = _drafts[id];
    if (draft == null) throw const FormatException('草稿不存在，请重新预览');
    draft.check();
    if (draft.receipt != null) return draft.receipt!;
    if (_confirming) throw const FormatException('已有建单请求正在复核，请稍后再试');
    _confirming = true;
    try {
      final approved = await confirm(draft.preview);
      _check();
      if (!approved) return {'status': 'cancelled'};
      final dao = OrderDao(db);
      final result = await db.transaction(() async {
        final fresh = await _resolve(draft.input);
        if (jsonEncode(fresh) != jsonEncode(draft.preview)) {
          throw const FormatException('库存或包装已变化，请重新预览');
        }
        draft.check();
        _check();
        final orderId = await dao.createOrder(
            waybillNo: fresh['waybillNo'],
            merchantName: fresh['merchantName'],
            orderDate: _date(fresh['orderDate']));
        for (final Json line in fresh['rows']) {
          await dao.addOrderItem(
              orderId: orderId,
              productId: line['productId'],
              batchId: line['batchId'],
              boxes: line['boxes'],
              boxesPerBoard: line['boxesPerBoard'],
              piecesPerBox: line['piecesPerBox']);
        }
        final saved = await dao.orderDetail(orderId);
        _check();
        return <String, dynamic>{
          'orderId': saved.order.id,
          'waybillNo': saved.order.waybillNo,
          'status': saved.order.status.name,
          'totalBoxes': saved.lines.fold<int>(0, (s, l) => s + l.item.boxes)
        };
      });
      draft.receipt = result;
      return result;
    } on DuplicateWaybillNoException {
      throw const FormatException('运单号已存在，请查询原单');
    } finally {
      _confirming = false;
    }
  }
}
