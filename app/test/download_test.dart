import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiaolan/upgrade.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const mb = 1024 * 1024;
  DownloadTask task() =>
      DownloadTask({'version': '1.0.8', 'size': 56 * mb, 'notes': '更新说明'});
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(Upgrade.channel, null));
  testWidgets('退出下载页后进度继续，校验结束后手动安装', (t) async {
    final job = task();
    final wait = Completer<void>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(Upgrade.channel, (call) async {
      calls.add(call.method);
      if (call.method == 'download') await wait.future;
      return null;
    });
    final upgrade = Upgrade()..task = job;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => upgrade.open(ctx),
              child: const Text('我的'),
            ),
          ),
        ),
      ),
    );
    final running = job.run();
    await job.run();
    await t.tap(find.text('我的'));
    await t.pumpAndSettle();
    job.progress(14 * mb);
    await t.pumpAndSettle();
    expect(find.text('正在下载 · 25%'), findsOneWidget);
    expect(find.text('已下载 14.0 MB / 56.0 MB'), findsOneWidget);
    await t.tap(find.text('返回继续使用'));
    await t.pumpAndSettle();
    job.progress(42 * mb);
    job.progress(12 * mb);
    await t.tap(find.text('我的'));
    await t.pumpAndSettle();
    expect(find.text('正在下载 · 75%'), findsOneWidget);
    job.progress(56 * mb);
    await t.pumpAndSettle();
    expect(find.text('正在校验安装包'), findsOneWidget);
    expect(find.text('立即安装'), findsNothing);
    wait.complete();
    await t.pumpAndSettle();
    await running;
    expect(calls, ['download']);
    await t.tap(find.text('立即安装'));
    await t.pumpAndSettle();
    expect(calls, ['download', 'install']);
  });
  test('下载失败可重新下载', () async {
    final job = task();
    var attempts = 0;
    messenger.setMockMethodCallHandler(Upgrade.channel, (call) async {
      if (attempts++ == 0) throw StateError('offline');
      return null;
    });
    await job.run();
    expect(job.phase, Transfer.failed);
    await job.run();
    expect(job.phase, Transfer.ready);
    expect(job.ratio, 1);
  });
}
