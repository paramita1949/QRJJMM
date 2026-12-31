import 'dart:math' as math;
import 'package:flutter/painting.dart';

/// Logical coordinates are independent of window/DPI scale; never business data.
class DesktopGeometry {
  static const double width = 1120;
  static const double maximumWidth = 16000;
  static const double maxHeight = 12000;
  static Size minimum(String type) => switch (type) {
        'date-range' => const Size(320, 560),
        'summary' ||
        'inventory' ||
        'inventory-change' ||
        'pending-orders' ||
        'picked-orders' ||
        'new-orders' ||
        'done-orders' =>
          const Size(192, 160),
        'order-workbench' => const Size(224, 208),
        'daily-report' => const Size(248, 208),
        'monthly-report' => const Size(320, 360),
        'merchant-ranking' || 'product-ranking' => const Size(320, 320),
        'time-tools' => const Size(224, 96),
        'shortcuts' => const Size(280, 180),
        _ => const Size(280, 240),
      };
  static Rect initial(String type, int index) => switch (type) {
        'date-range' => const Rect.fromLTWH(24, 24, 384, 580),
        'summary' => const Rect.fromLTWH(24, 24, 344, 272),
        'order-workbench' => const Rect.fromLTWH(392, 24, 344, 272),
        'daily-report' => const Rect.fromLTWH(760, 24, 336, 272),
        'monthly-report' => const Rect.fromLTWH(24, 1168, 1072, 560),
        'merchant-ranking' || 'product-ranking' =>
          const Rect.fromLTWH(24, 24, 480, 560),
        'order-trend' => const Rect.fromLTWH(736, 192, 360, 256),
        'month-total' => const Rect.fromLTWH(736, 472, 360, 256),
        'flow-trend' => const Rect.fromLTWH(24, 528, 688, 240),
        'shortcuts' => const Rect.fromLTWH(736, 752, 360, 248),
        _ => Rect.fromLTWH(24, 1168 + index * 288.0, 480, 264),
      };
  static Rect clamp(Rect rect, String type, {double canvasWidth = width}) {
    canvasWidth = canvasWidth.clamp(width, maximumWidth).toDouble();
    final min = minimum(type);
    final w = rect.width.clamp(min.width, canvasWidth).toDouble();
    final h = rect.height
        .clamp(min.height, type == 'monthly-report' ? maxHeight : 2000)
        .toDouble();
    return Rect.fromLTWH(rect.left.clamp(0, canvasWidth - w).toDouble(),
        rect.top.clamp(0, maxHeight - h).toDouble(), w, h);
  }

  static bool overlaps(Rect a, Rect b) => a.deflate(.5).overlaps(b.deflate(.5));
  static CanvasSnap snap(Rect rect, String type, Iterable<Rect> peers,
      {double scale = 1,
      double canvasWidth = width,
      double? horizontalScale,
      bool bypass = false,
      bool resizing = false}) {
    if (bypass) return CanvasSnap(clamp(rect, type, canvasWidth: canvasWidth));
    double? gx, gy;
    var x = rect.left, y = rect.top, w = rect.width, h = rect.height;
    for (var axis = 0; axis < 2; axis++) {
      final start = axis == 0 ? x : y, size = axis == 0 ? w : h;
      final anchors =
          resizing ? [start + size] : [start, start + size / 2, start + size];
      var best =
          6 / (axis == 0 ? horizontalScale ?? scale : scale).clamp(.25, 4);
      double? line;
      var delta = 0.0;
      for (final p in peers) {
        final s = axis == 0 ? p.left : p.top,
            z = axis == 0 ? p.width : p.height;
        for (final target in [s, s + z / 2, s + z]) {
          for (final anchor in anchors) {
            final distance = (target - anchor).abs();
            if (distance <= best) {
              best = distance;
              delta = target - anchor;
              line = target;
            }
          }
        }
      }
      if (axis == 0) {
        if (line != null) {
          if (resizing) {
            w += delta;
          } else {
            x += delta;
          }
          gx = line;
        } else if (resizing) {
          w = (w / 8).round() * 8.0;
        } else {
          x = (x / 8).round() * 8.0;
        }
      } else {
        if (line != null) {
          if (resizing) {
            h += delta;
          } else {
            y += delta;
          }
          gy = line;
        } else if (resizing) {
          h = (h / 8).round() * 8.0;
        } else {
          y = (y / 8).round() * 8.0;
        }
      }
    }
    final result =
        clamp(Rect.fromLTWH(x, y, w, h), type, canvasWidth: canvasWidth);
    if (gx != null &&
        ![result.left, result.center.dx, result.right].contains(gx)) {
      gx = null;
    }
    if (gy != null &&
        ![result.top, result.center.dy, result.bottom].contains(gy)) {
      gy = null;
    }
    return CanvasSnap(result, x: gx, y: gy);
  }

  static Rect vacant(Rect wanted, String type, Iterable<Rect> occupied,
      {double canvasWidth = width}) {
    final peers = occupied.toList();
    bool free(Rect r) => !peers.any((p) => overlaps(r, p));
    final candidate = clamp(wanted, type, canvasWidth: canvasWidth);
    if (free(candidate)) return candidate;
    // Test natural shelf boundaries, then append. No operator coordinates needed.
    final ys = {24.0, ...peers.map((p) => p.bottom + 24)}.toList()..sort();
    for (final y in ys) {
      for (double x = 24; x + candidate.width <= canvasWidth - 24; x += 8) {
        final r = Rect.fromLTWH(x, y, candidate.width, candidate.height);
        if (r.bottom <= maxHeight && free(r)) return r;
      }
    }
    final bottom = peers.fold<double>(24, (v, p) => math.max(v, p.bottom + 24));
    if (bottom + candidate.height > maxHeight) {
      throw StateError('画布已满，请移除不用的组件');
    }
    return Rect.fromLTWH(24, bottom, candidate.width, candidate.height);
  }
}

class CanvasSnap {
  const CanvasSnap(this.rect, {this.x, this.y});
  final Rect rect;
  final double? x, y;
}
