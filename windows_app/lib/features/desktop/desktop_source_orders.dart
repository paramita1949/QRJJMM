import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'package:qrscan_windows/shared/widgets/location_photos.dart';
import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'desktop_data.dart';
import 'desktop_dates.dart';
import 'desktop_status_badge.dart';

/// Keep source quantities readable; photos use only the adjacent spare space.
class DesktopPickingSourceDetails extends StatelessWidget {
  const DesktopPickingSourceDetails(
      {super.key,
      required this.row,
      required this.picked,
      required this.showLayers,
      this.onOpenOrder,
      this.onOpenBatch});
  final DesktopPickingRow row;
  final bool picked, showLayers;
  final ValueChanged<int>? onOpenOrder;
  final VoidCallback? onOpenBatch;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, bounds) {
        final source = DesktopInlineSourceOrders(
            key: const ValueKey('desktop-source-orders'),
            row: row,
            picked: picked,
            showLayers: showLayers,
            onOpenOrder: onOpenOrder,
            onOpenBatch: onOpenBatch);
        if (row.locationPhotos.isEmpty) return source;
        final photos = SizedBox(
            width: math.min(280, bounds.maxWidth),
            child: LocationPhotoPreview(
                key: ValueKey(row.key),
                images: row.locationPhotos,
                swipeable: true,
                showThumbnails: false));
        final sourceMinimum =
            math.min(640.0, MediaQuery.textScalerOf(context).scale(560));
        final sideBySide = bounds.maxWidth >= sourceMinimum + 12 + 280;
        // Keep the same children when reflowing so the current photo survives.
        return Flex(
            direction: sideBySide ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                  width: math.min(640,
                      sideBySide ? bounds.maxWidth - 292 : bounds.maxWidth),
                  child: source),
              SizedBox(width: sideBySide ? 12 : 0, height: sideBySide ? 0 : 12),
              photos,
            ]);
      });
}

class DesktopInlineSourceOrders extends StatelessWidget {
  const DesktopInlineSourceOrders(
      {super.key,
      required this.row,
      required this.picked,
      required this.showLayers,
      this.onOpenOrder,
      this.onOpenBatch});

  final DesktopPickingRow row;
  final bool picked, showLayers;
  final ValueChanged<int>? onOpenOrder;
  final VoidCallback? onOpenBatch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall;
    final scaler = MediaQuery.textScalerOf(context);
    var scannerTextWidth = 0.0;
    for (final gun in [
      '4号',
      ...row.sources.map((s) => s.scannerGun?.trim() ?? '')
    ]) {
      final painter = TextPainter(
          text: TextSpan(text: gun, style: secondary),
          textDirection: Directionality.of(context),
          textScaler: scaler)
        ..layout();
      scannerTextWidth = math.max(scannerTextWidth, painter.width);
      painter.dispose();
    }
    final scannerSize = Size(
        19 + scannerTextWidth,
        math.max(
            20,
            scaler.scale(
                (secondary?.fontSize ?? 14) * (secondary?.height ?? 1.4))));
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
              spacing: 12,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(row.productCode, style: theme.textTheme.labelLarge),
                Text('库位：${row.location ?? '未填写'}',
                    style: theme.textTheme.bodySmall),
                if (onOpenBatch != null)
                  TextButton(onPressed: onOpenBatch, child: const Text('查看库存')),
              ]),
          for (final source in row.sources) ...[
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              minVerticalPadding: 8,
              onTap: onOpenOrder == null
                  ? null
                  : () => onOpenOrder!(source.orderId),
              title: _SourceLine(
                  source: source,
                  picked: picked,
                  showLayers: showLayers,
                  scannerSize: scannerSize),
            ),
          ],
          if (row.sources.isEmpty) const Text('当前查询范围内没有来源订单'),
        ]),
      ),
    );
  }
}

class _SourceLine extends StatelessWidget {
  const _SourceLine(
      {required this.source,
      required this.picked,
      required this.showLayers,
      required this.scannerSize});

  final DesktopPickingSource source;
  final Size scannerSize;
  final bool picked, showLayers;

  String _breakdown() {
    final perBoard = source.boxesPerBoard;
    if (perBoard == null || perBoard <= 0 || source.boxes <= 0) return '';
    final boards = source.boxes ~/ perBoard;
    final loose = source.boxes % perBoard;
    final perLayer = showLayers ? source.boxesPerLayer : null;
    final layerSize = perLayer != null && perLayer > 0 && perLayer <= perBoard
        ? perLayer
        : null;
    if (boards == 0 && (layerSize == null || loose < layerSize)) return '';
    if (loose == 0) return '$boards板';
    final remainder =
        BoardCalculator.formatLoose(boxes: loose, boxesPerLayer: layerSize);
    return boards == 0 ? remainder : '$boards板＋$remainder';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final gun = source.scannerGun?.trim() ?? '';
    final breakdown = _breakdown();
    final secondary =
        theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    final merchant = Tooltip(
        message: source.merchant,
        child: Text(source.merchant,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)));
    final quantity = Text('${source.boxes} 箱',
        key: ValueKey('desktop-source-quantity-${source.orderId}'),
        semanticsLabel: '${picked ? '已拣' : '待拣'} ${source.boxes} 箱',
        style: theme.textTheme.titleLarge
            ?.copyWith(color: colors.primary, fontWeight: FontWeight.w800));
    final detail = Text(breakdown, style: theme.textTheme.bodyMedium);
    final meta = Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(source.waybill, style: secondary),
          Text(desktopDate(source.date), style: secondary),
          SizedBox.fromSize(
              size: scannerSize,
              // Preserve the scanner column without inventing a missing gun.
              child: gun.isEmpty
                  ? null
                  : Tooltip(
                      message: '扫码枪 $gun',
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.qr_code_scanner_rounded,
                            size: 15, color: colors.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Flexible(child: Text(gun, style: secondary)),
                      ]))),
          DesktopStatusBadge(status: source.status),
        ]);
    return LayoutBuilder(builder: (context, bounds) {
      final twoColumns =
          bounds.maxWidth >= MediaQuery.textScalerOf(context).scale(320);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (twoColumns)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                flex: 3,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [merchant, const SizedBox(height: 4), meta])),
            const SizedBox(width: 12),
            Expanded(
                flex: 2,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      quantity,
                      if (breakdown.isNotEmpty) detail,
                    ])),
          ])
        else ...[
          merchant,
          const SizedBox(height: 4),
          Wrap(
              spacing: 12,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [quantity, if (breakdown.isNotEmpty) detail]),
          const SizedBox(height: 4),
          meta,
        ],
      ]);
    });
  }
}
