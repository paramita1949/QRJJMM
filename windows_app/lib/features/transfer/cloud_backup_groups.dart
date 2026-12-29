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
  @override
  Widget build(BuildContext context) {
    final groups = widget.backups.map((b) => b.accountLabel).toSet().toList();
    if (groups.isEmpty) return const Center(child: Text('暂无云端备份'));
    final selected = groups.contains(_selected) ? _selected : groups.first;
    final records =
        widget.backups.where((b) => b.accountLabel == selected).toList();
    Widget row(CloudBackupRemoteBackup b) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: LayoutBuilder(builder: (context, constraints) {
            final title =
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(b.displayName),
              Text(
                  '${b.createdAt.toLocal().hour.toString().padLeft(2, '0')}:${b.createdAt.toLocal().minute.toString().padLeft(2, '0')} · ${((b.sizeBytes ?? 0) / 1024).toStringAsFixed(0)} KB',
                  style: Theme.of(context).textTheme.bodySmall),
            ]);
            final restore = OutlinedButton(
                onPressed: widget.busy || widget.onRestore == null
                    ? null
                    : () => widget.onRestore!(b),
                child: const Text('恢复'));
            return constraints.maxWidth < 420
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                        title,
                        Align(alignment: Alignment.centerRight, child: restore)
                      ])
                : Row(children: [
                    Expanded(child: title),
                    const SizedBox(width: 12),
                    restore
                  ]);
          }),
        );
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                for (final group in groups)
                  ChoiceChip(
                      label: Text(group),
                      selected: group == selected,
                      onSelected: widget.busy
                          ? null
                          : (_) => setState(() {
                                _selected = group;
                                widget.onSelectGroup?.call(group);
                              })),
              ])),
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
