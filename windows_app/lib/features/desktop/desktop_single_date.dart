import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'desktop_dates.dart';

/// A single date anchored below its field, not a range or modal dialog.
class DesktopSingleDateControl extends StatelessWidget {
  const DesktopSingleDateControl(
      {super.key,
      required this.value,
      required this.onChanged,
      this.label = '运单日期',
      this.showLabel = false,
      this.fullWidth = false,
      this.anchorBuilder,
      this.lastDate,
      this.onCleared,
      this.emptyText = '未填写',
      this.buttonKey = const ValueKey('new-order-date'),
      this.enabled = true});
  final DateTime? value;
  final ValueChanged<DateTime> onChanged;
  final VoidCallback? onCleared;
  final String emptyText;
  final String label;
  final bool showLabel, fullWidth;
  final Key buttonKey;
  final DateTime? lastDate;
  final bool enabled;
  final Widget Function(BuildContext context, VoidCallback? onPressed)?
      anchorBuilder;
  @override
  Widget build(BuildContext context) {
    final controller = MenuController();
    BuildContext? anchorContext;
    final colors = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = math.min(size.width - 24, 320.0 * math.min(scale, 1.15));
    final today = desktopDay(DateTime.now());
    final text = value == null ? emptyText : desktopDate(value!);
    return Align(
        alignment: Alignment.centerLeft,
        child: PrimaryScrollController.none(
            child: MenuAnchor(
          controller: controller,
          alignmentOffset: const Offset(0, 6),
          style: MenuStyle(
              alignment: Alignment.bottomLeft,
              padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              backgroundColor: WidgetStatePropertyAll(colors.surface),
              elevation: const WidgetStatePropertyAll(2),
              shadowColor:
                  WidgetStatePropertyAll(colors.shadow.withValues(alpha: 0.15)),
              shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8))),
              side: WidgetStatePropertyAll(
                  BorderSide(color: colors.outlineVariant))),
          menuChildren: [
            Builder(builder: (context) {
              final anchor = anchorContext?.findRenderObject();
              final bottom = anchor is RenderBox && anchor.hasSize
                  ? anchor.localToGlobal(Offset(0, anchor.size.height)).dy
                  : 0.0;
              final available = anchorBuilder == null
                  ? double.infinity
                  : math.max(120.0, size.height - bottom - 18);
              return SizedBox(
                  key: const ValueKey('desktop-single-date-popup'),
                  width: width,
                  child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: available),
                      child: SingleChildScrollView(
                          primary: false,
                          child: PrimaryScrollController.none(
                              child: Localizations.override(
                                  context: context,
                                  locale: const Locale('zh', 'CN'),
                                  delegates:
                                      GlobalMaterialLocalizations.delegates,
                                  child: Focus(
                                      autofocus: true,
                                      onKeyEvent: (_, event) {
                                        if (event is KeyDownEvent &&
                                            event.logicalKey ==
                                                LogicalKeyboardKey.escape) {
                                          controller.close();
                                          return KeyEventResult.handled;
                                        }
                                        return KeyEventResult.ignored;
                                      },
                                      child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            CalendarDatePicker(
                                                key: ValueKey(value),
                                                initialDate: value == null
                                                    ? today
                                                    : desktopDay(value!),
                                                firstDate: DateTime(1900),
                                                lastDate: lastDate ??
                                                    DateTime(2200, 12, 31),
                                                onDateChanged: (date) {
                                                  controller.close();
                                                  onChanged(desktopDay(date));
                                                }),
                                            Align(
                                                alignment:
                                                    Alignment.centerRight,
                                                child: Padding(
                                                    padding: const EdgeInsets
                                                        .fromLTRB(8, 0, 8, 6),
                                                    child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          if (onCleared != null)
                                                            TextButton(
                                                                onPressed: () {
                                                                  controller
                                                                      .close();
                                                                  onCleared!();
                                                                },
                                                                child:
                                                                    const Text(
                                                                        '全部')),
                                                          TextButton(
                                                              onPressed: () {
                                                                controller
                                                                    .close();
                                                                onChanged(
                                                                    today);
                                                              },
                                                              child: const Text(
                                                                  '今天'))
                                                        ]))),
                                          ])))))));
            })
          ],
          builder: (context, menu, child) {
            void toggle() {
              if (menu.isOpen) {
                menu.close();
              } else {
                menu.open();
              }
            }

            if (anchorBuilder != null) {
              return Builder(builder: (context) {
                anchorContext = context;
                return anchorBuilder!(context, enabled ? toggle : null);
              });
            }
            return SizedBox(
                width: fullWidth ? double.infinity : null,
                child: Tooltip(
                    message: '$label：$text',
                    child: OutlinedButton.icon(
                      key: buttonKey,
                      onPressed: enabled ? toggle : null,
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8))),
                      icon: const Icon(Icons.calendar_today_outlined, size: 18),
                      label:
                          Text(showLabel ? '$label：$text' : text, maxLines: 1),
                    )));
          },
        )));
  }
}
