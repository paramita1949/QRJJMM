import 'package:flutter/material.dart';

/// Shared compact segment style for inventory and receipt-ledger filters.
ButtonStyle desktopFilterButtonStyle(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return ButtonStyle(
    visualDensity: VisualDensity.compact,
    side: WidgetStateProperty.resolveWith((states) => BorderSide(
        color: states.contains(WidgetState.focused)
            ? colors.primary
            : colors.outlineVariant)),
    backgroundColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected)
            ? colors.primary
            : colors.surfaceContainerLow),
    foregroundColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected)
            ? colors.onPrimary
            : colors.onSurface),
    textStyle: WidgetStatePropertyAll(Theme.of(context)
        .textTheme
        .labelLarge!
        .copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
    padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12, vertical: 7)),
    shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))),
  );
}

class DesktopSelect<T> extends StatelessWidget {
  const DesktopSelect(
      {super.key,
      required this.value,
      required this.options,
      required this.label,
      required this.onChanged});
  final T value;
  final Map<T, String> options;
  final String label;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MenuAnchor(
        alignmentOffset: const Offset(0, 6),
        style: MenuStyle(
            alignment: AlignmentDirectional.bottomStart,
            backgroundColor: WidgetStatePropertyAll(colors.surfaceContainerLow),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            elevation: const WidgetStatePropertyAll(4),
            padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12))),
            side: WidgetStatePropertyAll(
                BorderSide(color: colors.outlineVariant))),
        menuChildren: [
          for (final e in options.entries)
            MenuItemButton(
                leadingIcon: Icon(
                    e.key == value
                        ? Icons.check_circle_outline
                        : Icons.circle_outlined,
                    size: 18),
                onPressed: () => onChanged(e.key),
                style: ButtonStyle(
                    minimumSize: const WidgetStatePropertyAll(Size(200, 44)),
                    backgroundColor: e.key == value
                        ? WidgetStatePropertyAll(colors.primaryContainer)
                        : null,
                    shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)))),
                child: Text(e.value))
        ],
        builder: (context, controller, child) => Tooltip(
            message: label,
            child: OutlinedButton(
                onPressed: () =>
                    controller.isOpen ? controller.close() : controller.open(),
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8))),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                      child: Text(options[value] ?? label,
                          maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 8),
                  const Icon(Icons.keyboard_arrow_down, size: 18)
                ]))));
  }
}
