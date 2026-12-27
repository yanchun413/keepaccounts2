import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';
import 'book.dart';
import 'store.dart';

bool needsReminder(
  int installed,
  int latest,
  int reminded, {
  bool manual = false,
}) => latest > installed && (manual || latest > reminded);

String packageSize(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

enum Transfer { downloading, verifying, ready, installing, failed }

class DownloadTask extends ChangeNotifier {
  final Json release;
  DownloadTask(this.release);
  int received = 0;
  int get size => release['size'];
  String get version => release['version'];
  double get ratio => received / size;
  Transfer phase = Transfer.downloading;
  String? problem;
  bool _running = false;
  Future<void> watch({bool restore = false}) async {
    var tries = 0;
    while (true) {
      final info = await Upgrade.channel.invokeMapMethod<String, dynamic>(
        'progress',
      );
      if (info == null) return;
      progress(info['bytes'] as int);
      if (info['state'] == 'ready') {
        received = size;
        phase = Transfer.ready;
        notifyListeners();
        return;
      }
      if (info['state'] == 'failed' ||
          (info['state'] == 'starting' && (restore || tries++ > 12))) {
        problem = info['state'] == 'failed' ? info['message'] : '下载暂停，请继续下载';
        phase = Transfer.failed;
        notifyListeners();
        return;
      }
      await Future.delayed(const Duration(milliseconds: 650));
    }
  }

  String get status => switch (phase) {
    Transfer.downloading => '正在下载 · ${(100 * ratio).floor()}%',
    Transfer.verifying => '正在校验安装包',
    Transfer.ready => '下载完成，可以安装',
    Transfer.installing => '正在打开安装程序',
    Transfer.failed => problem ?? '下载或校验失败，请重试',
  };
  void progress(int bytes) {
    if (phase != Transfer.downloading || bytes < received || bytes > size)
      return;
    received = bytes;
    if (bytes == size) phase = Transfer.verifying;
    notifyListeners();
  }

  Future<void> run() async {
    if (_running) return;
    _running = true;
    final install = phase == Transfer.ready;
    problem = null;
    if (!install) received = 0;
    phase = install ? Transfer.installing : Transfer.downloading;
    notifyListeners();

    try {
      final result = await Upgrade.channel.invokeMethod<String>(
        install ? 'install' : 'download',
        release,
      );
      if (result == 'active') {
        await watch();
        return;
      }
      received = size;
      phase = Transfer.ready;
    } on PlatformException catch (e) {
      problem = e.message;
      phase = Transfer.failed;
    } catch (_) {
      phase = Transfer.failed;
    } finally {
      _running = false;
      notifyListeners();
    }
  }
}

class DownloadPage extends StatelessWidget {
  final DownloadTask task;
  const DownloadPage(this.task, {super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('版本更新')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: task,
        builder: (ctx, _) {
          final ready = task.phase == Transfer.ready;
          final failed = task.phase == Transfer.failed;
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: LinearGradient(
                    colors: [
                      Theme.of(context).colorScheme.primaryContainer,
                      Theme.of(context).colorScheme.surfaceContainerLow,
                    ],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: Colors.white,
                          child: Icon(
                            ready
                                ? Icons.check_rounded
                                : Icons.system_update_rounded,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '小蓝记账 ${task.version}',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 26),
                    Text(
                      task.status,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                    SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: task.ratio,
                      minHeight: 10,
                      borderRadius: BorderRadius.circular(8),
                      backgroundColor: Colors.white,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    SizedBox(height: 10),
                    Text(
                      '已下载 ${packageSize(task.received)} / ${packageSize(task.size)}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 22),
              Text(
                '本次更新',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
              ),
              SizedBox(height: 8),
              Text(task.release['notes'], style: TextStyle(height: 1.7)),
              SizedBox(height: 26),
              if (ready || failed)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 50),
                    backgroundColor: Color.lerp(
                      Theme.of(context).colorScheme.primaryContainer,
                      Theme.of(context).colorScheme.primary,
                      .16,
                    )!,
                    foregroundColor: Theme.of(context).colorScheme.onSurface,
                  ),
                  onPressed: task.run,
                  icon: Icon(ready ? Icons.install_mobile : Icons.refresh),
                  label: Text(
                    ready
                        ? '立即安装'
                        : task.received > 0 && task.received < task.size
                        ? '继续下载'
                        : '重新下载',
                  ),
                ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('返回继续使用'),
              ),
              Text(
                '离开此页后仍会下载。在「我的」查看进度，下载完成后由你选择安装时间。',
                style: TextStyle(color: Colors.blueGrey, height: 1.6),
              ),
            ],
          );
        },
      ),
    ),
  );
}

class Upgrade extends ChangeNotifier {
  DownloadTask? task;
  void open(BuildContext context) {
    final current = task;
    if (current != null)
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => DownloadPage(current)));
  }

  static const channel = MethodChannel('space.example.xiaolan/upgrades');
  bool busy = false;
  Future<void> check(
    BuildContext context,
    Store s, {
    bool manual = false,
  }) async {
    if (manual && task != null) {
      open(context);
      return;
    }
    if (!Platform.isAndroid || busy || !s.seen) return;
    busy = true;
    void notice(String message) {
      if (context.mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
    }

    try {
      final current = await channel.invokeMapMethod<String, dynamic>('version');
      if (current == null) return;
      channel.setMethodCallHandler((call) async {
        if (call.method == 'openUpdate' && context.mounted) open(context);
      });
      final saved = await channel.invokeMapMethod<String, dynamic>('saved');
      if (saved?['release'] != null && task == null) {
        final data = jsonDecode(saved!['release']) as Json;
        if (data['build'] > current['build']) {
          task = DownloadTask(data);
          notifyListeners();
          unawaited(task!.watch(restore: true));
          if ((manual || saved['open'] == true) && context.mounted)
            open(context);
          return;
        }
      }
      final response = await http
          .get(Uri.parse('$site/download/latest.json'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) throw const FormatException();
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Json;
      final build = data['build'] as int, installed = current['build'] as int;
      final settings = await s.db.query(
        'settings',
        where: 'key=?',
        whereArgs: ['upgradeNotice'],
      );
      final last = settings.isEmpty
          ? 0
          : int.tryParse(settings.first['value'].toString()) ?? 0;
      if (!needsReminder(installed, build, last, manual: manual)) {
        if (manual) notice("已是最新版本 ${current['name']}");
        return;
      }
      if (!context.mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
      final version = data['version'] as String;
      final sha = data['sha256'] as String;
      final notes = data['notes'] as String;
      final size = data['size'] as int;
      if (size < 1 || size > 157286400) throw const FormatException();
      if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha))
        throw const FormatException();
      final choice = showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          icon: const Icon(
            Icons.system_update_rounded,
            color: Color(0xff078ac8),
            size: 36,
          ),
          title: Text('发现新版本 $version'),
          content: Text(
            '安装包 ${packageSize(size)}\n\n$notes\n\n每个版本只提醒一次，稍后可在「我的」检查更新。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('更新'),
            ),
          ],
        ),
      );
      await s.db.insert('settings', {
        'key': 'upgradeNotice',
        'value': '$build',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (await choice != true || !context.mounted) return;
      final download = DownloadTask(data);
      task = download;
      notifyListeners();
      open(context);
      unawaited(download.run());
    } catch (_) {
      if (manual) notice('暂时无法检查更新，请稍后重试。');
    } finally {
      busy = false;
    }
  }
}
