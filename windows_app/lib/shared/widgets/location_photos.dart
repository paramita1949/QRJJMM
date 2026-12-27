import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

/// 库位多图缩略图：可编辑时追加/逐张删除，只读时点击放大查看。
class LocationPhotos extends StatefulWidget {
  const LocationPhotos(
      {super.key,
      required this.images,
      this.onChanged,
      this.enabled = true,
      this.onBusyChanged,
      this.pickImages});
  final List<String> images;
  final ValueChanged<List<String>>? onChanged;
  final bool enabled;
  final ValueChanged<bool>? onBusyChanged;
  final Future<List<Uint8List>> Function(bool camera)? pickImages;
  @override
  State<LocationPhotos> createState() => _LocationPhotosState();
}

class _LocationPhotosState extends State<LocationPhotos> {
  bool _busy = false;
  bool get _mobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  bool get _editable => widget.onChanged != null;
  static const _maxSourceBytes = 20 * 1024 * 1024;

  Future<List<Uint8List>> _pick(bool camera) async {
    if (widget.pickImages != null) return widget.pickImages!(camera);
    final bytes = <Uint8List>[];
    if (_mobile) {
      final picker = ImagePicker();
      final List<XFile> files;
      if (camera) {
        final photo = await picker.pickImage(source: ImageSource.camera);
        files = photo == null ? [] : [photo];
      } else {
        files = await picker.pickMultiImage();
      }
      for (final file in files) {
        if (await file.length() > _maxSourceBytes) {
          throw const FormatException('单张图片不能超过20MB');
        }
        bytes.add(await file.readAsBytes());
      }
    } else {
      final result = await FilePicker.platform
          .pickFiles(type: FileType.image, allowMultiple: true);
      for (final file in result?.files ?? <PlatformFile>[]) {
        if (file.size > _maxSourceBytes) {
          throw const FormatException('单张图片不能超过20MB');
        }
        if (file.bytes != null) {
          bytes.add(file.bytes!);
        } else if (file.path != null) {
          final source = File(file.path!);
          if (await source.length() > _maxSourceBytes) {
            throw const FormatException('单张图片不能超过20MB');
          }
          bytes.add(await source.readAsBytes());
        } else {
          throw const FormatException('图片文件不可读取');
        }
      }
    }
    return bytes;
  }

  Future<void> _add(bool camera) async {
    setState(() => _busy = true);
    widget.onBusyChanged?.call(true);
    try {
      final picked = await _pick(camera);
      final encoded = <String>[];
      for (final bytes in picked) {
        if (bytes.length > _maxSourceBytes) {
          throw const FormatException('单张图片不能超过20MB');
        }
        encoded.add(await compute(_prepareLocationPhoto, bytes));
      }
      if (!mounted || encoded.isEmpty) return;
      widget.onChanged!({...widget.images, ...encoded}.toList());
    } catch (error) {
      if (!mounted) return;
      DesktopNotice.of(context).showSnackBar(SnackBar(
          content: Text(
              error is FormatException ? error.message : '图片读取失败，请重新选择。')));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusyChanged?.call(false);
      }
    }
  }

  Future<void> _remove(int index) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) =>
            AlertDialog(title: const Text('删除这张库位图片？'), actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('删除')),
            ]));
    if (confirmed == true && mounted && widget.enabled && !_busy) {
      final next = [...widget.images]..removeAt(index);
      widget.onChanged!(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_editable && widget.images.isEmpty) return const SizedBox.shrink();
    if (!_editable) {
      return TextButton.icon(
          key: const ValueKey('location-photos-view'),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => _LocationPhotoViewer(
                  images: List.of(widget.images), initial: 0))),
          icon: const Icon(Icons.photo_library_outlined, size: 20),
          label: Text('库位图片（${widget.images.length}）'));
    }
    final enabled = widget.enabled && !_busy;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_editable)
        Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('库位图片'),
              TextButton.icon(
                  key: const ValueKey('location-photos-add'),
                  onPressed: enabled ? () => _add(false) : null,
                  icon:
                      const Icon(Icons.add_photo_alternate_outlined, size: 20),
                  label: Text(_busy ? '处理中…' : '添加图片')),
              if (_mobile)
                TextButton.icon(
                    key: const ValueKey('location-photos-camera'),
                    onPressed: enabled ? () => _add(true) : null,
                    icon: const Icon(Icons.photo_camera_outlined, size: 20),
                    label: const Text('拍照')),
            ]),
      if (widget.images.isNotEmpty)
        SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (var i = 0; i < widget.images.length; i++)
                Padding(
                    padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
                    child: SizedBox(
                        width: 88,
                        child: Column(children: [
                          Material(
                              clipBehavior: Clip.antiAlias,
                              borderRadius: BorderRadius.circular(8),
                              child: InkWell(
                                  key: ValueKey('location-photo-$i'),
                                  onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                          builder: (_) => _LocationPhotoViewer(
                                              images: List.of(widget.images),
                                              initial: i))),
                                  child: _photo(widget.images[i],
                                      thumbnail: true, index: i))),
                          if (_editable)
                            SizedBox(
                                height: 40,
                                child: IconButton(
                                    key: ValueKey('location-photo-delete-$i'),
                                    tooltip: '删除第${i + 1}张图片',
                                    onPressed:
                                        enabled ? () => _remove(i) : null,
                                    icon: const Icon(Icons.delete_outline,
                                        size: 20))),
                        ]))),
            ])),
    ]);
  }
}

Widget _photo(String encoded, {bool thumbnail = false, required int index}) {
  Widget error() => SizedBox(
      width: thumbnail ? 88 : null,
      height: thumbnail ? 68 : null,
      child: const Center(
          child: Icon(Icons.broken_image_outlined, semanticLabel: '图片无法显示')));
  try {
    return Image.memory(base64Decode(encoded),
        width: thumbnail ? 88 : null,
        height: thumbnail ? 68 : null,
        fit: thumbnail ? BoxFit.cover : BoxFit.contain,
        cacheWidth: thumbnail ? 176 : null,
        semanticLabel: '库位图片${index + 1}',
        errorBuilder: (_, __, ___) => error());
  } on FormatException {
    return error();
  }
}

/// Desktop inventory shows existing photos directly; editing screens retain
/// their existing add/delete controls and other read-only screens their button.
class LocationPhotoPreview extends StatefulWidget {
  const LocationPhotoPreview(
      {super.key,
      required this.images,
      this.swipeable = false,
      this.showThumbnails = true});
  final List<String> images;
  final bool swipeable, showThumbnails;
  @override
  State<LocationPhotoPreview> createState() => _LocationPhotoPreviewState();
}

class _LocationPhotoPreviewState extends State<LocationPhotoPreview> {
  int _index = 0;
  final _pages = PageController();
  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int index) {
    if (widget.swipeable) {
      _pages.animateToPage(index,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 150),
          curve: Curves.easeOut);
    } else {
      setState(() => _index = index);
    }
  }

  @override
  void didUpdateWidget(LocationPhotoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.images, widget.images)) {
      _index = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients) _pages.jumpToPage(0);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.images.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    Widget mainPhoto(int index) => Material(
        color: colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
            key: index == _index
                ? const ValueKey('location-preview-main')
                : null,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => _LocationPhotoViewer(
                    images: List.of(widget.images), initial: index))),
            child: Tooltip(
                message: '放大第${index + 1}张图片',
                child: SizedBox(
                    height: 210,
                    child: Center(
                        child: _photo(widget.images[index], index: index))))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.swipeable)
        SizedBox(
            height: 210,
            child: ScrollConfiguration(
                behavior:
                    ScrollConfiguration.of(context).copyWith(dragDevices: {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.mouse,
                  PointerDeviceKind.stylus,
                  PointerDeviceKind.invertedStylus,
                  PointerDeviceKind.trackpad,
                }),
                child: PageView.builder(
                    key: const ValueKey('location-preview-pages'),
                    dragStartBehavior: DragStartBehavior.down,
                    controller: _pages,
                    itemCount: widget.images.length,
                    onPageChanged: (index) => setState(() => _index = index),
                    itemBuilder: (_, index) => mainPhoto(index))))
      else
        mainPhoto(_index),
      if (widget.images.length > 1) ...[
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                  tooltip: '上一张预览',
                  onPressed: _index > 0 ? () => _go(_index - 1) : null,
                  icon: const Icon(Icons.chevron_left)),
              Text('${_index + 1} / ${widget.images.length}'),
              IconButton(
                  tooltip: '下一张预览',
                  onPressed: _index + 1 < widget.images.length
                      ? () => _go(_index + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right)),
            ])),
        if (widget.showThumbnails)
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (var i = 0; i < widget.images.length; i++)
                  Padding(
                      padding: const EdgeInsets.only(right: 6, bottom: 8),
                      child: Semantics(
                          selected: i == _index,
                          child: Material(
                              clipBehavior: Clip.antiAlias,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  side: BorderSide(
                                      color: i == _index
                                          ? colors.primary
                                          : colors.outlineVariant,
                                      width: 2)),
                              child: InkWell(
                                  key: ValueKey('location-preview-thumb-$i'),
                                  onTap: () => _go(i),
                                  child: Tooltip(
                                      message: '第${i + 1}张图片',
                                      child: _photo(widget.images[i],
                                          thumbnail: true, index: i))))))
              ])),
      ],
    ]);
  }
}

class _LocationPhotoViewer extends StatefulWidget {
  const _LocationPhotoViewer({required this.images, required this.initial});
  final List<String> images;
  final int initial;
  @override
  State<_LocationPhotoViewer> createState() => _LocationPhotoViewerState();
}

class _LocationPhotoViewerState extends State<_LocationPhotoViewer> {
  late final _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int page) => _pages.animateToPage(page,
      duration: const Duration(milliseconds: 150), curve: Curves.easeOut);
  @override
  Widget build(BuildContext context) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop()
          },
          child: Focus(
              autofocus: true,
              child: Scaffold(
                  appBar: AppBar(
                      title:
                          Text('库位图片 ${_index + 1}/${widget.images.length}')),
                  body: Column(children: [
                    Expanded(
                        child: PageView.builder(
                            controller: _pages,
                            itemCount: widget.images.length,
                            onPageChanged: (index) =>
                                setState(() => _index = index),
                            itemBuilder: (_, index) => InteractiveViewer(
                                minScale: 1,
                                maxScale: 5,
                                child: Center(
                                    child: _photo(widget.images[index],
                                        index: index))))),
                    SafeArea(
                        top: false,
                        child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                  tooltip: '上一张',
                                  onPressed:
                                      _index > 0 ? () => _go(_index - 1) : null,
                                  icon: const Icon(Icons.chevron_left)),
                              Text('${_index + 1}/${widget.images.length}'),
                              IconButton(
                                  tooltip: '下一张',
                                  onPressed: _index + 1 < widget.images.length
                                      ? () => _go(_index + 1)
                                      : null,
                                  icon: const Icon(Icons.chevron_right)),
                            ])),
                  ]))));
}

/// 后台缩小过大的现场照片，避免把相机原图反复加载到列表中。
String _prepareLocationPhoto(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('不是可读取的图片，请重新选择。');
  final oriented = img.bakeOrientation(decoded);
  final resized = oriented.width > 1920 || oriented.height > 1920
      ? img.copyResize(oriented,
          width: oriented.width >= oriented.height ? 1920 : null,
          height: oriented.height > oriented.width ? 1920 : null)
      : oriented;
  return base64Encode(img.encodeJpg(resized, quality: 85));
}
