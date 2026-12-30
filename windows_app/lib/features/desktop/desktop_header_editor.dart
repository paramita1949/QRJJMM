import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'desktop_dates.dart';
import 'desktop_single_date.dart';
import 'desktop_workspaces.dart';
import 'desktop_scanner_manager.dart';

class DesktopOrderHeaderEditor extends StatefulWidget {
  const DesktopOrderHeaderEditor(
      {super.key,
      required this.database,
      required this.order,
      required this.onSaved,
      required this.onCancel,
      this.task});
  final AppDatabase database;
  final Order order;
  final DesktopTaskContext? task;
  final VoidCallback onSaved, onCancel;
  @override
  State<DesktopOrderHeaderEditor> createState() =>
      _DesktopOrderHeaderEditorState();
}

class _DesktopOrderHeaderEditorState extends State<DesktopOrderHeaderEditor> {
  late final TextEditingController _number, _merchant, _note, _date;
  late String _scanner;
  late bool _urgent;
  bool _saving = false;
  String? _error;
  String get _key => 'order-header-${widget.order.id}';
  @override
  void initState() {
    super.initState();
    final draft = widget.task?.drafts[_key];
    final data = draft is Map ? draft : {};
    _scanner = data['scanner'] as String? ?? widget.order.scannerGun ?? '';
    _urgent = (data['urgent'] as bool? ?? widget.order.isUrgent) &&
        widget.order.status != OrderStatus.done;
    _number =
        TextEditingController(text: data['number'] ?? widget.order.waybillNo);
    _merchant = TextEditingController(
        text: data['merchant'] ?? widget.order.merchantName);
    _note =
        TextEditingController(text: data['note'] ?? widget.order.remark ?? '');
    _date = TextEditingController(
        text: data['date'] ?? desktopDate(widget.order.orderDate));
    for (final controller in [_number, _merchant, _note, _date]) {
      controller.addListener(_remember);
    }
    _remember();
  }

  void _remember() {
    widget.task?.drafts[_key] = {
      'number': _number.text,
      'merchant': _merchant.text,
      'note': _note.text,
      'date': _date.text,
      'scanner': _scanner,
      'urgent': _urgent
    };
  }

  @override
  void dispose() {
    for (final c in [_number, _merchant, _note, _date]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final date = parseDesktopDate(_date.text);
    if (_number.text.trim().isEmpty ||
        _merchant.text.trim().isEmpty ||
        date == null) {
      setState(() => _error = '填写运单号、商家和有效运单日期');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    widget.task?.businessSaving = true;
    try {
      await widget.database.transaction(() async {
        await OrderDao(widget.database).updateOrderBasic(
            orderId: widget.order.id,
            waybillNo: _number.text.trim(),
            merchantName: _merchant.text.trim(),
            orderDate: date,
            scannerGun: _scanner.isEmpty ? null : _scanner);
        await OrderDao(widget.database).setUrgent(widget.order.id, _urgent);
        await (widget.database.update(widget.database.orders)
              ..where((o) => o.id.equals(widget.order.id)))
            .write(OrdersCompanion(remark: Value(_note.text.trim())));
      });
      widget.task?.drafts.remove(_key);
      if (mounted) widget.onSaved();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '运单号可能重复或保存失败，输入仍保留，请修正后重试';
        });
      }
    } finally {
      widget.task?.businessSaving = false;
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: [
                  const Text('编辑运单主信息',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  TextButton(
                      onPressed: _saving
                          ? null
                          : () {
                              widget.task?.drafts.remove(_key);
                              widget.onCancel();
                            },
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? '保存中…' : '保存'))
                ]),
            Wrap(spacing: 8, runSpacing: 4, children: [
              FilterChip(
                  key: const ValueKey('desktop-header-urgent'),
                  label: Text('今日出货',
                      style: TextStyle(
                          color: _urgent ? Colors.red.shade700 : null)),
                  selected: _urgent,
                  showCheckmark: false,
                  onSelected: _saving || widget.order.status == OrderStatus.done
                      ? null
                      : (v) {
                          setState(() => _urgent = v);
                          _remember();
                        }),
              DesktopScannerDropdown(
                  key: const ValueKey('desktop-header-scanner'),
                  database: widget.database,
                  selected: _scanner,
                  enabled: !_saving,
                  onChanged: (value) {
                    setState(() => _scanner = value);
                    _remember();
                  }),
            ]),
            const SizedBox(height: 8),
            TextField(
                key: const ValueKey('desktop-header-number'),
                controller: _number,
                decoration: const InputDecoration(labelText: '运单号（手动）')),
            const SizedBox(height: 12),
            TextField(
                key: const ValueKey('desktop-header-merchant'),
                controller: _merchant,
                decoration: const InputDecoration(labelText: '商家')),
            const SizedBox(height: 12),
            DesktopSingleDateControl(
                value: parseDesktopDate(_date.text),
                enabled: !_saving,
                onChanged: (date) =>
                    setState(() => _date.text = desktopDate(date)),
                anchorBuilder: (context, open) => TextField(
                    key: const ValueKey('desktop-header-date'),
                    controller: _date,
                    enabled: !_saving,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                        labelText: '运单日期 YYYY-MM-DD',
                        suffixIcon: IconButton(
                            key: const ValueKey('desktop-header-date-picker'),
                            tooltip: '选择运单日期',
                            onPressed: open,
                            icon: const Icon(Icons.calendar_today_outlined,
                                size: 18))))),
            const SizedBox(height: 12),
            TextField(
                key: const ValueKey('desktop-header-note'),
                controller: _note,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(labelText: '备注')),
            if (_error != null)
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Semantics(
                      liveRegion: true,
                      child: Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)))),
          ]));
}
