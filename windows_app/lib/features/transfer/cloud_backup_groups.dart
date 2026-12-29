import 'package:flutter/material.dart';
import 'cloud_backup_service.dart';

class CloudBackupGroups extends StatefulWidget {
  const CloudBackupGroups(
      {super.key,
      required this.backups,
      required this.busy,
      required this.onRestore,
      this.scroll = true,
      this.onSelectGroup});
  final List<CloudBackupRemoteBackup> backups;
  final bool busy;
  final ValueChanged<CloudBackupRemoteBackup>? onRestore;
  final bool scroll;
  final ValueChanged<String>? onSelectGroup;
  @override
  State<CloudBackupGroups> createState() => _CloudBackupGroupsState();
}

class _CloudBackupGroupsState extends State<CloudBackupGroups> {
  String? _selected;
  String _shortName(CloudBackupRemoteBackup b) {
    final prefix = '${b.accountLabel} ';
    final text = b.displayName.startsWith(prefix)
        ? b.displayName.substring(prefix.length)
        : b.displayName;
    return text.replaceFirst(' ', ' · ');
  }

  Widget _row(BuildContext context, CloudBackupRemoteBackup b,
      {required double titleWidth,
      required double timeWidth,
      required double sizeWidth,
      required double actionWidth}) {
    final colors = Theme.of(context).colorScheme;
    final time =
        '${b.createdAt.toLocal().hour.toString().padLeft(2, '0')}:${b.createdAt.toLocal().minute.toString().padLeft(2, '0')}';
    final size = '${((b.sizeBytes ?? 0) / 1024).toStringAsFixed(0)} KB';
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Container(
      key: ValueKey('backup-row:${b.objectPath}'),
      height: 49,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
          border: Border(
              bottom: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.55)))),
      child: LayoutBuilder(builder: (context, c) {
        final showTime = c.maxWidth >= 240 * scale;
        final showSize = c.maxWidth >= 310 * scale;
        // Size the desktop record from its text, not the remaining screen.
        final contentWidth = titleWidth +
            actionWidth +
            8 +
            (showTime ? timeWidth + 8 : 0) +
            (showSize ? sizeWidth + 10 : 0);
        return Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
                width: contentWidth.clamp(0.0, c.maxWidth),
                child: Tooltip(
                    message: '${b.displayName} · $time · $size',
                    child: Row(children: [
                      Expanded(
                          child: Text(_shortName(b),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  fontFeatures: [
                                    FontFeature.tabularFigures()
                                  ]))),
                      if (showTime) ...[
                        const SizedBox(width: 8),
                        SizedBox(
                            width: timeWidth,
                            child: Text(time,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: colors.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ])))
                      ],
                      if (showSize) ...[
                        const SizedBox(width: 10),
                        SizedBox(
                            width: sizeWidth,
                            child: Text(size,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: colors.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ])))
                      ],
                      const SizedBox(width: 8),
                      SizedBox(
                          width: actionWidth,
                          child: TextButton(
                              key: ValueKey('restore:${b.objectPath}'),
                              onPressed: widget.busy || widget.onRestore == null
                                  ? null
                                  : () => widget.onRestore!(b),
                              style: TextButton.styleFrom(
                                  minimumSize: const Size(44, 44),
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 4),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.standard,
                                  textStyle: Theme.of(context)
                                      .textTheme
                                      .labelLarge
                                      ?.copyWith(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(6))),
                              child: const Text('恢复'))),
                    ]))));
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.backups.map((b) => b.accountLabel).toSet().toList();
    if (groups.isEmpty) {
      return const Padding(padding: EdgeInsets.all(12), child: Text('暂无云端备份'));
    }
    final selected = groups.contains(_selected) ? _selected : groups.first;
    final records =
        widget.backups.where((b) => b.accountLabel == selected).toList();
    final colors = Theme.of(context).colorScheme;
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
          text: TextSpan(
              text: text,
              style: DefaultTextStyle.of(context).style.merge(style)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1)
        ..layout();
      final width = painter.width.ceilToDouble();
      painter.dispose();
      return width;
    }

    double widest(Iterable<String> values, TextStyle style) => values
        .map((v) => measure(v, style))
        .fold<double>(0, (a, b) => a > b ? a : b);
    final titleWidth = widest(
        records.map(_shortName),
        const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            fontFeatures: [FontFeature.tabularFigures()]));
    final timeWidth = widest(
        records.map((b) =>
            '${b.createdAt.toLocal().hour.toString().padLeft(2, '0')}:${b.createdAt.toLocal().minute.toString().padLeft(2, '0')}'),
        const TextStyle(
            fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]));
    final sizeWidth = widest(
        records
            .map((b) => '${((b.sizeBytes ?? 0) / 1024).toStringAsFixed(0)} KB'),
        const TextStyle(
            fontSize: 11, fontFeatures: [FontFeature.tabularFigures()]));
    final actionTextWidth = measure(
            '恢复',
            Theme.of(context)
                .textTheme
                .labelLarge!
                .copyWith(fontSize: 13, fontWeight: FontWeight.w600)) +
        8;
    final actionWidth = actionTextWidth < 44 ? 44.0 : actionTextWidth;
    Widget row(CloudBackupRemoteBackup b) => _row(context, b,
        titleWidth: titleWidth,
        timeWidth: timeWidth,
        sizeWidth: sizeWidth,
        actionWidth: actionWidth);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
              height: 44,
              child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: groups.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final group = groups[i];
                    final isCurrent = widget.backups.any((b) =>
                        b.accountLabel == group &&
                        b.isCurrentAccount &&
                        b.objectPath.startsWith('accounts/'));
                    final label = isCurrent ? '本机' : group;
                    final active = group == selected;
                    return TextButton(
                        onPressed: widget.busy
                            ? null
                            : () => setState(() {
                                  _selected = group;
                                  widget.onSelectGroup?.call(group);
                                }),
                        style: TextButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                    fontSize: 13,
                                    fontWeight: active
                                        ? FontWeight.w600
                                        : FontWeight.w400),
                            foregroundColor: active
                                ? colors.primary
                                : colors.onSurfaceVariant,
                            backgroundColor: active
                                ? colors.primary.withValues(alpha: 0.08)
                                : Colors.transparent,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6))),
                        child: Tooltip(message: group, child: Text(label)));
                  })),
          if (widget.scroll)
            Expanded(
                child: ListView.builder(
                    itemCount: records.length,
                    itemBuilder: (_, i) => row(records[i])))
          else
            ...records.map(row),
        ]);
  }
}
