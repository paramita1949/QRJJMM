import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/orders/ocr/configured_waybill_ocr_service.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_photo_ocr_service.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_ocr_matcher.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_ocr_models.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_ocr_review_screen.dart';
import 'package:qrscan_windows/features/orders/ocr/windows_clipboard_image.dart';
import 'package:qrscan_windows/shared/camera/ai_document_image_picker.dart';
import 'package:qrscan_windows/shared/camera/ai_ocr_image_preparer.dart';
import 'desktop_dates.dart';
import 'desktop_feedback.dart';
import 'desktop_workspaces.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';

class DesktopOrderOcrDraft {
  const DesktopOrderOcrDraft(this.matched, this.imagePath, this.history,
      {this.imageBytes});
  final MatchedWaybillOcrDraft matched;
  final String? imagePath;
  final List<String> history;
  final Uint8List? imageBytes;
}

typedef _OrderModel = ({String provider, String model, String label});

class DesktopNewOrderWorkspace extends StatefulWidget {
  const DesktopNewOrderWorkspace(
      {super.key,
      required this.database,
      required this.task,
      required this.onCreated,
      this.imagePicker,
      this.ocrService,
      this.readClipboardImage = readWindowsClipboardImage,
      this.configStore = const FileAiConfigStore()});
  final AppDatabase database;
  final DesktopTaskContext task;
  final ValueChanged<int> onCreated;
  final Future<File?> Function(ImageSource)? imagePicker;
  final WaybillPhotoOcrService? ocrService;
  final Future<Uint8List?> Function() readClipboardImage;
  final FileAiConfigStore configStore;
  @override
  State<DesktopNewOrderWorkspace> createState() =>
      _DesktopNewOrderWorkspaceState();
}

class _DesktopNewOrderWorkspaceState extends State<DesktopNewOrderWorkspace> {
  final _number = TextEditingController(),
      _merchant = TextEditingController(),
      _note = TextEditingController();
  final _numberFocus = FocusNode(), _merchantFocus = FocusNode();
  final _previewKey = GlobalKey();
  DateTime _date = desktopDay(DateTime.now());
  int _ticket = 0;
  bool _saving = false, _recognizing = false;
  String? _error, _progress;
  String? _imageError;
  bool _readingImage = false;
  Uint8List? _imageBytes;
  File? _pickedImage;
  Future<AiOcrConfig>? _loadingModels;
  _OrderModel? _selectedModel;
  bool get _imageBusy => _saving || _recognizing || _readingImage;
  List<String> _history = [];
  final _pieces = TextEditingController(),
      _productSearch = TextEditingController();
  int? _orderId, _chosenBatch;
  List<InventoryDetailRow> _candidates = [];
  List<OrderDetailLine> _savedLines = [];
  String? _savedMessage;
  late final int _generation;
  DesktopOrderOcrDraft? get _ocr =>
      widget.task.drafts['new-order-ocr'] as DesktopOrderOcrDraft?;
  @override
  void initState() {
    super.initState();
    _generation = widget.task.databaseGeneration;
    _loadingModels = widget.configStore.load();
    final savedModel = widget.task.drafts['new-order-model'];
    if (savedModel is Map) {
      _selectedModel = (
        provider: savedModel['provider'] as String? ?? '',
        model: savedModel['model'] as String? ?? '',
        label: savedModel['label'] as String? ?? ''
      );
    }
    final d = widget.task.drafts['new-order'] as Map<String, Object?>?;
    if (d != null) {
      _number.text = d['number'] as String? ?? '';
      _merchant.text = d['merchant'] as String? ?? '';
      _note.text = d['note'] as String? ?? '';
      _date = d['date'] as DateTime? ?? _date;
      _orderId = d['orderId'] as int?;
      _chosenBatch = d['batch'] as int?;
      _pieces.text = d['pieces'] as String? ?? '';
      _productSearch.text = d['search'] as String? ?? '';
    }
    for (final c in [_number, _merchant, _note, _pieces, _productSearch]) {
      c.addListener(_remember);
    }
    _loadProducts();
    OrderDao(widget.database).recentMerchantNames().then((v) {
      if (mounted) setState(() => _history = v);
    });
  }

  void _remember() {
    if (widget.task.databaseGeneration != _generation) return;
    widget.task.drafts['new-order'] = <String, Object?>{
      'number': _number.text,
      'merchant': _merchant.text,
      'note': _note.text,
      'date': _date,
      'orderId': _orderId,
      'batch': _chosenBatch,
      'pieces': _pieces.text,
      'search': _productSearch.text
    };
  }

  @override
  void dispose() {
    _ticket++;
    for (final c in [_number, _merchant, _note, _pieces, _productSearch]) {
      c.dispose();
    }
    _numberFocus.dispose();
    _merchantFocus.dispose();
    super.dispose();
  }

  Future<void> _loadProducts() async {
    try {
      final rows = <InventoryDetailRow>[];
      final products = ProductDao(widget.database);
      for (final product in await products.allProducts()) {
        for (final b in await products.availableBatchesForProduct(product.id,
            excludeOrderId: _orderId)) {
          rows.add(InventoryDetailRow(
              product: product,
              batch: b.batch,
              currentBoxes: b.currentBoxes,
              reservedBoxes: b.reservedBoxes,
              frozenBoxes: b.frozenBoxes));
        }
      }
      final lines = _orderId == null
          ? <OrderDetailLine>[]
          : (await OrderDao(widget.database).orderDetail(_orderId!)).lines;
      if (mounted && widget.task.databaseGeneration == _generation) {
        setState(() {
          _candidates = rows;
          _savedLines = lines;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '产品批号读取失败，请返回重试；当前输入保留');
    }
  }

  Future<void> _save({bool nextOrder = true}) async {
    if (_imageBusy || widget.task.databaseGeneration != _generation) {
      return;
    }
    if (_number.text.trim().isEmpty) {
      setState(() => _error = '请填写运单号');
      _numberFocus.requestFocus();
      return;
    }
    if (_merchant.text.trim().isEmpty) {
      setState(() => _error = '请填写商家');
      _merchantFocus.requestFocus();
      return;
    }
    final selected =
        _candidates.where((r) => r.batch.id == _chosenBatch).firstOrNull;
    final pieces = int.tryParse(_pieces.text);
    if (selected == null &&
        (_savedLines.isEmpty || !nextOrder || _pieces.text.trim().isNotEmpty)) {
      setState(() => _error = '请选择产品批号并填写件数');
      return;
    }
    if (selected != null &&
        (pieces == null ||
            pieces <= 0 ||
            pieces > 1000000000 ||
            selected.product.piecesPerBox <= 0 ||
            pieces % selected.product.piecesPerBox != 0)) {
      setState(() => _error = '件数须为每箱件数的正整数倍');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    widget.task.businessSaving = true;
    try {
      final id = await widget.database.transaction(() async {
        final dao = OrderDao(widget.database);
        final id = _orderId ??
            await dao.createOrder(
                waybillNo: _number.text.trim(),
                merchantName: _merchant.text.trim(),
                orderDate: _date,
                remark: _note.text.trim());
        final detail = await dao.orderDetail(id);
        if (detail.order.status != OrderStatus.pending) {
          throw StateError('订单状态已变化');
        }
        if (selected != null) {
          final old = detail.lines
              .where((l) => l.batch.id == selected.batch.id)
              .firstOrNull;
          final unit = old?.item.piecesPerBox ?? selected.product.piecesPerBox;
          if (pieces! % unit != 0) throw StateError('每箱件数已变化');
          final boxes = (old?.item.boxes ?? 0) + pieces ~/ unit;
          final available = await ProductDao(widget.database)
              .availableBatchesForProduct(selected.product.id,
                  excludeOrderId: id);
          if (!available.any((r) =>
              r.batch.id == selected.batch.id && r.availableBoxes >= boxes)) {
            throw StateError('库存不足');
          }
          if (old == null) {
            await dao.addOrderItem(
                orderId: id,
                productId: selected.product.id,
                batchId: selected.batch.id,
                boxes: boxes,
                boxesPerBoard: selected.batch.boxesPerBoard,
                piecesPerBox: unit);
          } else {
            await dao.updateOrderItem(
                itemId: old.item.id,
                batchId: old.batch.id,
                boxes: boxes,
                boxesPerBoard: old.item.boxesPerBoard,
                piecesPerBox: unit);
          }
        }
        return id;
      });
      if (!mounted || widget.task.databaseGeneration != _generation) return;
      setState(() {
        _orderId = nextOrder ? null : id;
        _chosenBatch = null;
        _pieces.clear();
        _productSearch.clear();
        if (nextOrder) {
          _imageBytes = null;
          _pickedImage = null;
          _imageError = null;
          _number.clear();
          _merchant.clear();
          _note.clear();
          _date = desktopDay(DateTime.now());
          _savedLines = [];
          widget.task.drafts.remove('new-order');
          _savedMessage = '订单已保存，可填写下一单';
        } else {
          _remember();
          _savedMessage = '商品已添加，继续为当前订单添加';
        }
      });
      await _loadProducts();
      final names = await OrderDao(widget.database).recentMerchantNames();
      if (mounted) setState(() => _history = names);
      if (nextOrder) _numberFocus.requestFocus();
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败：库存不足、运单号重复或订单已变化；当前输入保留，可重试');
    } finally {
      widget.task.businessSaving = false;
      if (mounted) setState(() => _saving = false);
    }
  }

  bool get _isCurrent =>
      mounted && widget.task.databaseGeneration == _generation;

  Future<void> _readImage(
      {bool allowFile = false, VoidCallback? pasteText}) async {
    if (_imageBusy || !_isCurrent) {
      pasteText?.call();
      return;
    }
    setState(() => _readingImage = true);
    try {
      final session = VaultSession.active;
      final generation = session?.generation;
      final clipboard = await widget.readClipboardImage();
      if (!_isCurrent) return;
      if (clipboard == null && !allowFile) {
        pasteText?.call();
        if (pasteText == null) {
          setState(() => _imageError = '剪贴板没有图片，请复制截图后重试');
        }
        return;
      }
      final picked = clipboard == null
          ? await (widget.imagePicker ??
              pickAiDocumentImage)(ImageSource.gallery)
          : null;
      if (!_isCurrent || (clipboard == null && picked == null)) return;
      final bytes = clipboard ?? await SecurityFiles.readBytes(picked!);
      if (!_isCurrent ||
          !identical(session, VaultSession.active) ||
          generation != session?.generation ||
          session?.isUnlocked == false) {
        return;
      }
      if (bytes.isEmpty) throw StateError('Empty image');
      setState(() {
        _imageBytes = bytes;
        _pickedImage = picked;
        _imageError = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final preview = _previewKey.currentContext;
        if (_isCurrent && preview != null) {
          Scrollable.ensureVisible(preview,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
        }
      });
    } catch (_) {
      if (_isCurrent) setState(() => _imageError = '未能读取图片，请重新复制或打开图片');
    } finally {
      if (mounted) setState(() => _readingImage = false);
    }
  }

  KeyEventResult _handleImagePaste(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent ||
        !HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isShiftPressed ||
        event.logicalKey != LogicalKeyboardKey.keyV) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    final pasteAction = focus?.context == null
        ? null
        : Actions.maybeFind<PasteTextIntent>(focus!.context!);
    _readImage(
        pasteText: pasteAction == null
            ? null
            : () {
                final context = focus?.context;
                if (context != null &&
                    context.mounted &&
                    focus!.hasPrimaryFocus) {
                  Actions.maybeInvoke<PasteTextIntent>(context,
                      const PasteTextIntent(SelectionChangedCause.keyboard));
                }
              });
    return KeyEventResult.handled;
  }

  List<_OrderModel> _availableModels(AiOcrConfig config) => [
        if (config.hasGeminiKey)
          for (final model in {
            config.geminiModel,
            ...config.geminiModelPresets
          })
            (provider: AiOcrConfig.defaultProvider, model: model, label: model),
        if (config.hasModelScopeCredential)
          for (final model in {
            config.modelscopeModel,
            ...config.modelScopeModelPresets
          }.where((m) => m.isNotEmpty))
            (
              provider: AiOcrConfig.modelscopeProvider,
              model: model,
              label: '魔搭 · $model'
            ),
        if (config.hasPaddleOcrCredential)
          for (final model in {
            config.paddleOcrModel,
            ...config.paddleOcrModelPresets
          })
            (
              provider: AiOcrConfig.paddleOcrProvider,
              model: model,
              label: model
            ),
      ];

  Future<void> _recognize() async {
    final bytes = _imageBytes;
    if (_imageBusy || !_isCurrent || bytes == null) return;
    final picked = _pickedImage;
    final selected = _selectedModel;
    final ticket = ++_ticket, generation = widget.task.databaseGeneration;
    bool valid() =>
        mounted &&
        ticket == _ticket &&
        generation == widget.task.databaseGeneration;
    setState(() {
      _recognizing = true;
      _imageError = null;
      _progress = '准备订单图片…';
    });
    try {
      const preparer = AiOcrImagePreparer();
      final prepared = await (picked == null
          ? preparer.prepareClipboardImage(bytes)
          : preparer.prepare(picked));
      WaybillOcrDraft draft;
      try {
        if (!valid()) return;
        final override = selected == null || widget.ocrService != null
            ? null
            : (await widget.configStore.load()).copyWith(
                provider: selected.provider,
                geminiModel: selected.provider == AiOcrConfig.defaultProvider
                    ? selected.model
                    : null,
                modelscopeModel:
                    selected.provider == AiOcrConfig.modelscopeProvider
                        ? selected.model
                        : null,
                paddleOcrModel:
                    selected.provider == AiOcrConfig.paddleOcrProvider
                        ? selected.model
                        : null,
              );
        if (!valid()) return;
        draft = await (widget.ocrService ??
                ConfiguredWaybillOcrService(
                    configStore: widget.configStore, configOverride: override))
            .recognize(prepared.file, merchantHistoryNames: _history,
                onProgress: (message) {
          if (valid()) setState(() => _progress = message);
        });
      } finally {
        await prepared.dispose();
      }
      if (!valid()) return;
      setState(() => _progress = '匹配产品、批号与可用库存…');
      final matched =
          await WaybillOcrMatcher(ProductDao(widget.database)).match(draft);
      if (!valid()) return;
      setState(() => widget.task.drafts['new-order-ocr'] = DesktopOrderOcrDraft(
          matched, picked?.path, _history,
          imageBytes: picked == null ? bytes : null));
    } catch (_) {
      if (valid()) setState(() => _imageError = '识别未完成，请检查网络和识别模型后重试；尚未写入订单');
    } finally {
      if (mounted && ticket == _ticket) {
        setState(() {
          _recognizing = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _discardOcr() async {
    if (_saving) return;
    final yes = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                    title: const Text('放弃识别复核？'),
                    content: const Text('尚未录入订单，仅清除当前识别草稿。手工订单草稿保持不变。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('继续复核')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('放弃草稿'))
                    ])) ??
        false;
    if (yes && mounted) {
      setState(() {
        widget.task.drafts.remove('new-order-ocr');
        widget.task.drafts.remove('order-ocr-review-input');
      });
    }
  }

  Future<void> _ocrSaved(String merchant) async {
    final draft = _ocr!;
    final raw = draft.matched.source.waybillNo.trim();
    final normalized = raw.replaceFirst(RegExp(r'^0+'), '');
    final rows = await (widget.database.select(widget.database.orders)
          ..where(
              (o) => o.waybillNo.equals(normalized.isEmpty ? '0' : normalized)))
        .get();
    widget.task.drafts.remove('new-order-ocr');
    widget.task.drafts.remove('order-ocr-review-input');
    if (mounted && rows.isNotEmpty) widget.onCreated(rows.last.id);
  }

  @override
  Widget build(BuildContext context) {
    final ocr = _ocr;
    if (ocr != null) {
      return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            Row(children: [
              TextButton.icon(
                  onPressed: widget.task.businessSaving ? null : _discardOcr,
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('返回手工录入')),
              const Spacer(),
              Text('识别完成 · 复核后录入', style: Theme.of(context).textTheme.bodySmall)
            ]),
            const SizedBox(height: 8),
            Expanded(
                child: WaybillOcrReviewScreen(
                    desktop: true,
                    database: widget.database,
                    task: widget.task,
                    orderDao: OrderDao(widget.database),
                    matched: ocr.matched,
                    merchantHistoryNames: ocr.history,
                    sourceImagePath: ocr.imagePath,
                    sourceImageBytes: ocr.imageBytes,
                    onSaved: _ocrSaved))
          ]));
    }
    final form = Card(
        key: const ValueKey('desktop-new-order'),
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const Icon(Icons.receipt_long_outlined),
                    const SizedBox(width: 12),
                    Text('新建订单', style: Theme.of(context).textTheme.titleLarge)
                  ]),
                  const SizedBox(height: 16),
                  Text('订单信息', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 16),
                  TextField(
                      key: const ValueKey('new-order-number'),
                      enabled: _orderId == null && !_saving,
                      controller: _number,
                      focusNode: _numberFocus,
                      autofocus: true,
                      decoration: const InputDecoration(
                          labelText: '运单号', prefixIcon: Icon(Icons.tag))),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                      builder: (context, constraints) => DropdownMenu<String>(
                          key: const ValueKey('new-order-merchant'),
                          controller: _merchant,
                          focusNode: _merchantFocus,
                          enabled: _orderId == null && !_saving,
                          width: constraints.maxWidth,
                          menuHeight: 240,
                          requestFocusOnTap: true,
                          enableFilter: true,
                          enableSearch: true,
                          label: const Text('商家'),
                          leadingIcon: const Icon(Icons.storefront_outlined),
                          dropdownMenuEntries: [
                            for (final name in _history)
                              DropdownMenuEntry(value: name, label: name)
                          ],
                          onSelected: (_) => _remember())),
                  const SizedBox(height: 16),
                  AbsorbPointer(
                      absorbing: _orderId != null || _saving,
                      child: DesktopDateControl(
                          value: DateTimeRange(start: _date, end: _date),
                          label: '运单日期',
                          onChanged: (r) {
                            if (r != null) {
                              setState(() => _date = r.start);
                              _remember();
                            }
                          })),
                  const SizedBox(height: 16),
                  TextField(
                      controller: _note,
                      enabled: _orderId == null && !_saving,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: '备注（可选）')),
                  const SizedBox(height: 16),
                  if (_error != null)
                    DesktopFeedback(
                        message: _error!, kind: DesktopFeedbackKind.error),
                  const SizedBox(height: 16),
                  if (_savedMessage != null) Text(_savedMessage!),
                ])));
    final products = Card(
        key: const ValueKey('desktop-new-order-products'),
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('产品明细', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  for (final line in _savedLines)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                            '${line.product.code} · ${line.batch.actualBatch} · ${line.batch.dateBatch}    ${BoardCalculator.formatQuantity(boxes: line.item.boxes, boxesPerBoard: line.item.boxesPerBoard, boxesPerLayer: line.batch.boxesPerLayer)}')),
                  TextField(
                      key: const ValueKey('new-order-product-search'),
                      controller: _productSearch,
                      enabled: !_saving,
                      decoration: const InputDecoration(
                          labelText: '搜索产品码、品名、批号、日期',
                          prefixIcon: Icon(Icons.search)),
                      onChanged: (_) => setState(() {})),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                      key: const ValueKey('new-order-batch'),
                      initialValue:
                          _candidates.any((r) => r.batch.id == _chosenBatch)
                              ? _chosenBatch
                              : null,
                      isExpanded: true,
                      menuMaxHeight: 300,
                      decoration:
                          const InputDecoration(labelText: '产品 / 批号 / 日期'),
                      items: [
                        for (final row in _candidates.where((r) =>
                            r.batch.id == _chosenBatch ||
                            '${r.product.code} ${r.product.name} ${r.batch.actualBatch} ${r.batch.dateBatch}'
                                .contains(_productSearch.text.trim())))
                          DropdownMenuItem(
                            value: row.batch.id,
                            child: BatchCodeText(
                                database: widget.database,
                                productCode: row.product.code,
                                dateBatch: row.batch.dateBatch,
                                batch: row.batch.actualBatch,
                                prefix: '${row.product.code} · ',
                                suffix: ' · ${row.batch.dateBatch}'),
                          )
                      ],
                      onChanged: _saving
                          ? null
                          : (id) => setState(() {
                                _chosenBatch = id;
                                _remember();
                              })),
                  const SizedBox(height: 12),
                  TextField(
                      key: const ValueKey('new-order-pieces'),
                      controller: _pieces,
                      enabled: !_saving,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '件数'),
                      onChanged: (_) => setState(() {})),
                  if (_candidates
                          .where((r) => r.batch.id == _chosenBatch)
                          .firstOrNull
                      case final row?)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                            '${row.product.name} · 每箱 ${row.product.piecesPerBox} 件 · 拣货准备：${BoardCalculator.formatQuantity(boxes: (int.tryParse(_pieces.text) ?? 0) ~/ row.product.piecesPerBox, boxesPerBoard: row.batch.boxesPerBoard, boxesPerLayer: row.batch.boxesPerLayer)}')),
                  const SizedBox(height: 16),
                  Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        OutlinedButton.icon(
                            key: const ValueKey('new-order-continue'),
                            onPressed: _saving || _recognizing
                                ? null
                                : () => _save(nextOrder: false),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('继续添加')),
                        FilledButton.icon(
                            key: const ValueKey('new-order-save'),
                            onPressed:
                                _saving || _recognizing ? null : () => _save(),
                            icon: const Icon(Icons.skip_next, size: 18),
                            label: Text(_saving ? '保存中…' : '下一单'))
                      ])
                ])));
    final tools = Card(
        key: const ValueKey('desktop-new-order-context'),
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('从图片录入', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  KeyedSubtree(
                      key: _previewKey,
                      child: _imageBytes == null
                          ? OutlinedButton(
                              key: const ValueKey('new-order-image-add'),
                              onPressed: _imageBusy
                                  ? null
                                  : () => _readImage(allowFile: true),
                              style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 112),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8))),
                              child: const Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.add, size: 26),
                                    SizedBox(height: 4),
                                    Text('Ctrl+V 粘贴图片',
                                        textAlign: TextAlign.center),
                                  ]))
                          : Stack(alignment: Alignment.topRight, children: [
                              SizedBox(
                                  width: double.infinity,
                                  height: 128,
                                  child: Image.memory(_imageBytes!,
                                      key: const ValueKey(
                                          'new-order-image-preview'),
                                      semanticLabel: '订单图片预览',
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) =>
                                          const Center(
                                              child: Text('无法预览此图片')))),
                              IconButton.filledTonal(
                                  tooltip: '移除图片',
                                  onPressed: _imageBusy
                                      ? null
                                      : () => setState(() {
                                            _imageBytes = null;
                                            _pickedImage = null;
                                            _imageError = null;
                                          }),
                                  icon: const Icon(Icons.close, size: 18)),
                            ])),
                  const SizedBox(height: 8),
                  FutureBuilder<AiOcrConfig>(
                      future: _loadingModels,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Text('正在读取识别模型…');
                        }
                        final config = snapshot.data;
                        if (config == null || snapshot.hasError) {
                          return const Text('识别配置读取失败，请收起后重试');
                        }
                        final models = _availableModels(config);
                        if (models.isEmpty) return const Text('暂无已配置的识别模型');
                        final saved = _selectedModel ??
                            (widget.task.drafts['new-order-model'] is Map
                                ? (() {
                                    final value = widget
                                        .task.drafts['new-order-model'] as Map;
                                    return (
                                      provider:
                                          value['provider'] as String? ?? '',
                                      model: value['model'] as String? ?? '',
                                      label: value['label'] as String? ?? ''
                                    );
                                  })()
                                : null);
                        final selected = models
                            .where((model) =>
                                model.provider == saved?.provider &&
                                model.model == saved?.model)
                            .firstOrNull;
                        return InputDecorator(
                            decoration:
                                const InputDecoration(labelText: '识别模型'),
                            child: DropdownButtonHideUnderline(
                                child: DropdownButton<_OrderModel>(
                              key: const ValueKey('new-order-model'),
                              isDense: true,
                              isExpanded: true,
                              menuMaxHeight: 280,
                              value:
                                  models.contains(selected) ? selected : null,
                              hint: const Text('使用默认模型'),
                              items: [
                                for (final model in models)
                                  DropdownMenuItem(
                                      value: model,
                                      child: Tooltip(
                                          message: model.label,
                                          child: Text(model.label,
                                              maxLines: 1,
                                              overflow:
                                                  TextOverflow.ellipsis))),
                              ],
                              onChanged: _imageBusy
                                  ? null
                                  : (model) => setState(() {
                                        _selectedModel = model;
                                        widget.task.drafts['new-order-model'] =
                                            model == null
                                                ? null
                                                : {
                                                    'provider': model.provider,
                                                    'model': model.model,
                                                    'label': model.label,
                                                  };
                                      }),
                            )));
                      }),
                  if (_imageBytes != null && !_recognizing)
                    Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: FilledButton(
                            key: const ValueKey('new-order-ocr'),
                            onPressed: _imageBusy ? null : _recognize,
                            child: const Text('开始识别'))),
                  if (_imageError != null)
                    DesktopFeedback(
                        message: _imageError!, kind: DesktopFeedbackKind.error),
                  if (_recognizing)
                    DesktopFeedback(
                        message: _progress ?? '识别中…',
                        kind: DesktopFeedbackKind.progress,
                        actionLabel: '取消',
                        onAction: () {
                          _ticket++;
                          setState(() {
                            _recognizing = false;
                            _progress = null;
                          });
                        }),
                ])));
    return Focus(
        canRequestFocus: false,
        onKeyEvent: _handleImagePaste,
        child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.keyS, control: true):
                  _save
            },
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: LayoutBuilder(
                    builder: (c, b) => SingleChildScrollView(
                        child: Align(
                            alignment: Alignment.topLeft,
                            child: SizedBox(
                                width: b.maxWidth >= 856
                                    ? b.maxWidth.clamp(0, 936)
                                    : b.maxWidth.clamp(0, 640),
                                child: b.maxWidth >= 856
                                    ? Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                            SizedBox(
                                                width: b.maxWidth >= 936
                                                    ? 640
                                                    : b.maxWidth - 296,
                                                child: Column(children: [
                                                  form,
                                                  const SizedBox(height: 16),
                                                  products
                                                ])),
                                            const SizedBox(width: 16),
                                            SizedBox(width: 280, child: tools)
                                          ])
                                    : Column(children: [
                                        form,
                                        const SizedBox(height: 16),
                                        products,
                                        const SizedBox(height: 16),
                                        Align(
                                            alignment: Alignment.centerLeft,
                                            child: SizedBox(
                                                width: 280, child: tools))
                                      ]))))))));
  }
}
