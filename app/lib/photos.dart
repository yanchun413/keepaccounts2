import 'dart:typed_data';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'book.dart';

const photos = MethodChannel('space.example.xiaolan/photos');

class Shot {
  final int id;
  final String album;
  Shot(this.id, this.album);
  Future<Uint8List> load([int? limit]) async =>
      (await photos.invokeMethod<Uint8List>(limit == null ? 'thumb' : 'jpeg', {
        'id': id,
        'limit': ?limit,
      }))!;
}

class TilePhoto extends StatefulWidget {
  final Shot file;
  final bool full;
  const TilePhoto(this.file, {this.full = false, super.key});
  @override
  State<TilePhoto> createState() => _TilePhoto();
}

class _TilePhoto extends State<TilePhoto> {
  late Future<Uint8List> data;
  void load() => data = widget.file.load(widget.full ? 2500000 : null);
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(TilePhoto old) {
    super.didUpdateWidget(old);
    if (old.file.id != widget.file.id || old.full != widget.full) load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: data,
    builder: (_, snap) {
      if (snap.hasError)
        return const Center(child: Icon(Icons.broken_image_outlined));
      if (!snap.hasData)
        return ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
        );
      return Image.memory(
        snap.data!,
        fit: widget.full ? BoxFit.contain : BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        filterQuality: FilterQuality.medium,
      );
    },
  );
}

Future<void> viewShots(
  BuildContext context,
  List<Shot> list,
  int index, {
  List<Shot>? selection,
  VoidCallback? refresh,
}) async {
  final controller = PageController(initialPage: index);

  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => StatefulBuilder(
        builder: (ctx, set) {
          final shot = list[index];
          return Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: Text('${index + 1} / ${list.length}'),
              actions: [
                if (selection != null)
                  IconButton(
                    icon: Icon(
                      selection.any((s) => s.id == shot.id)
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                    ),
                    onPressed: () {
                      if (!selection.any((s) => s.id == shot.id) &&
                          selection.length >= 50) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('每次最多选择 50 张图片')),
                        );
                        return;
                      }
                      set(() {
                        if (!selection.removeWhereId(shot.id))
                          selection.add(shot);
                      });
                      refresh?.call();
                    },
                  ),
              ],
            ),
            body: PageView.builder(
              controller: controller,
              itemCount: list.length,
              onPageChanged: (i) => set(() {
                index = i;
              }),
              itemBuilder: (_, i) => InteractiveViewer(
                maxScale: 7,
                child: TilePhoto(list[i], full: true),
              ),
            ),
          );
        },
      ),
    ),
  );
}

extension on List<Shot> {
  bool removeWhereId(int id) {
    final n = length;
    removeWhere((s) => s.id == id);
    return n != length;
  }
}

class Album extends StatefulWidget {
  final List<Shot> initial;
  final bool single;
  const Album({this.initial = const [], this.single = false, super.key});
  @override
  State<Album> createState() => _Album();
}

class _Album extends State<Album> {
  late final selected = List<Shot>.of(widget.initial);
  List<Shot> all = [], visible = [];
  String? album;
  String? error;
  bool loading = true;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load([bool again = false]) async {
    try {
      if (await photos.invokeMethod<bool>('permission', again) != true) {
        error = '请允许访问照片，或仅授权要使用的照片。';
      } else {
        final data = await photos.invokeListMethod('list');
        all = [for (final r in data!) Shot(r['id'], r['album'])];
        visible = all;
        album = null;
        error = all.isEmpty ? '没有可显示的照片，请检查照片访问权限。' : null;
      }
    } catch (_) {
      error = '无法读取相册，请重新授权。';
    }
    if (mounted) setState(() => loading = false);
  }

  void pick(Shot f) {
    if (widget.single) {
      Navigator.pop(context, [f]);
      return;
    }
    setState(() {
      if (!selected.removeWhereId(f.id)) {
        if (selected.length >= 50) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('每轮最多选择 50 张')));
          return;
        }
        selected.add(f);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: PopupMenuButton<String>(
        onSelected: (name) => setState(() {
          album = name.isEmpty ? null : name;
          visible = album == null
              ? all
              : all.where((r) => r.album == album).toList();
        }),
        itemBuilder: (_) => [
          for (final name in {'', ...all.map((f) => f.album)})
            PopupMenuItem(
              value: name,
              child: Text(name.isEmpty ? '全部照片' : name),
            ),
        ],
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(album ?? '全部照片', overflow: TextOverflow.ellipsis),
            ),
            const Icon(Icons.expand_more),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => load(true), child: const Text('授权照片')),
      ],
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : error != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(error!),
                TextButton(
                  onPressed: () => photos.invokeMethod('settings'),
                  child: const Text('打开设置'),
                ),
                TextButton(onPressed: load, child: const Text('重新读取')),
              ],
            ),
          )
        : GridView.builder(
            key: ValueKey(album),
            padding: const EdgeInsets.all(5),
            itemCount: visible.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
            ),
            itemBuilder: (_, i) {
              final f = visible[i],
                  n = selected.indexWhere((s) => s.id == f.id);
              return Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onTap: () => widget.single
                        ? pick(f)
                        : viewShots(
                            context,
                            visible,
                            i,
                            selection: selected,
                            refresh: () {
                              if (mounted) setState(() {});
                            },
                          ),
                    child: TilePhoto(f),
                  ),
                  if (!widget.single)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => pick(f),
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: CircleAvatar(
                            backgroundColor: n < 0
                                ? Colors.black38
                                : Theme.of(context).colorScheme.primary,
                            radius: 14,
                            child: n < 0
                                ? const Icon(
                                    Icons.circle_outlined,
                                    color: Colors.white,
                                    size: 28,
                                  )
                                : Text(
                                    '${n + 1}',
                                    style: const TextStyle(color: Colors.white),
                                  ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
    bottomNavigationBar: widget.single
        ? null
        : SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: Row(
                children: [
                  TextButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () => viewShots(
                            context,
                            List.of(selected),
                            0,
                            selection: selected,
                            refresh: () {
                              if (mounted) setState(() {});
                            },
                          ),
                    child: const Text('预览'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, selected),
                    child: Text('完成（${selected.length}/50）'),
                  ),
                ],
              ),
            ),
          ),
  );
}

Widget portrait(Book b, {double radius = 26}) {
  final src = b.prefs['avatar'];
  return CircleAvatar(
    radius: radius,
    foregroundImage: src is String && src.isNotEmpty
        ? MemoryImage(base64Decode(src))
        : null,
    child: Text(b.nickname.characters.first),
  );
}

Future<String?> cropAvatar(BuildContext context, Shot shot) async {
  final key = GlobalKey();
  final data = await shot.load(1600000);
  if (!context.mounted) return null;
  final img = MemoryImage(data);
  await precacheImage(img, context);
  if (!context.mounted) return null;
  return Navigator.push<String>(
    context,
    MaterialPageRoute(
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: const Text('调整头像')),
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('拖动或双指缩放，调整头像范围'),
                const SizedBox(height: 22),
                ClipOval(
                  child: RepaintBoundary(
                    key: key,
                    child: SizedBox.square(
                      dimension: 256,
                      child: InteractiveViewer(
                        maxScale: 6,
                        child: Image(image: img, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                FilledButton(
                  onPressed: () async {
                    final box =
                        key.currentContext!.findRenderObject()
                            as RenderRepaintBoundary;
                    final frame = await box.toImage(pixelRatio: .625);
                    final png = await frame.toByteData(
                      format: ui.ImageByteFormat.png,
                    );
                    frame.dispose();
                    if (ctx.mounted && png != null)
                      Navigator.pop(
                        ctx,
                        base64Encode(png.buffer.asUint8List()),
                      );
                  },
                  child: const Text('使用头像'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
