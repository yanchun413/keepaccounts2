import 'dart:async';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'book.dart';
import 'store.dart';

class AccessKeyDialog extends StatefulWidget {
  final Store store;
  final String owner;
  const AccessKeyDialog(this.store, this.owner, {super.key});
  @override
  State<AccessKeyDialog> createState() => _AccessKeyDialogState();
}

class _AccessKeyDialogState extends State<AccessKeyDialog> {
  late final AppLifecycleListener lifecycle;
  Timer? timer;
  String? secret, error;
  int? expires;
  int generation = 0;
  bool busy = false, loaded = false;
  bool get valid =>
      mounted && widget.store.book.id == widget.owner && !widget.store.retired;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onInactive: hide,
      onResume: () => load('status'),
    );
    widget.store.addListener(checkOwner);
    load('status');
  }

  void checkOwner() {
    if (!valid && mounted) {
      secret = null;
      generation++;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true)
          Navigator.pop(context);
      });
    }
  }

  void hide() {
    if (!mounted) return;
    timer?.cancel();
    setState(() {
      secret = null;
      generation++;
      busy = false;
    });
  }

  @override
  void dispose() {
    lifecycle.dispose();
    widget.store.removeListener(checkOwner);
    timer?.cancel();
    super.dispose();
  }

  Future<void> load(String action) async {
    if (!valid) return;
    final attempt = ++generation;
    timer?.cancel();
    setState(() {
      busy = true;
      secret = null;
      error = null;
    });
    try {
      final s = widget.store;
      final token = await s.secrets.read(key: 'cloud.${widget.owner}');
      if (!valid || attempt != generation) return;
      if (token == null) throw ApiFailure('请重新登录云账号', 401);
      final info = await s.request('key/$action', {}, token);
      if (!valid || attempt != generation) return;
      loaded = true;
      expires = info['expires'];
      secret = info['key'];
      if (secret != null)
        timer = Timer(
          Duration(seconds: (info['remaining'] as int).clamp(1, 60)),
          hide,
        );
    } catch (e) {
      if (valid && attempt == generation) {
        loaded = false;
        error = e is ApiFailure ? e.message : '请求失败，请检查网络后重试';
      }
    } finally {
      if (valid && attempt == generation) setState(() => busy = false);
    }
  }

  Future<void> confirm(String action) async {
    final revoke = action == 'revoke';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          revoke
              ? '撤销密钥？'
              : expires == null
              ? '生成操作密钥？'
              : '刷新操作密钥？',
        ),
        content: Text(
          revoke ? '所有使用这把密钥的工具将立即失去访问权限。' : '新密钥可读写当前云账本，有效期 7 天。原密钥立即失效。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (ok == true && valid) await load(action);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('账本操作 API')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('云账号 · ${widget.store.book.name}'),
            const SizedBox(height: 10),
            const Text('持有密钥的工具可查询、导入、修改、删除这个云账号的账单，并修改分类和关键词。请仅交给可信工具。'),
            const SizedBox(height: 10),
            const SelectableText('$site/api/v1/ledger'),
            const SizedBox(height: 10),
            if (busy) const LinearProgressIndicator(),
            if (error != null) Text(error!),
            if (loaded && !busy)
              Text(
                expires == null
                    ? '暂无有效密钥'
                    : '到期时间 ${timestamp(DateTime.fromMillisecondsSinceEpoch(expires! * 1000))}',
              ),
            if (secret != null) ...[
              SelectableText(secret!),
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: secret!));
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制，请留意剪贴板隐私')),
                    );
                },
                child: const Text('复制密钥'),
              ),
            ],
            if (!busy)
              Wrap(
                children: [
                  if (!loaded)
                    TextButton(
                      onPressed: () => load('status'),
                      child: const Text('重试'),
                    ),
                  if (loaded && expires != null)
                    TextButton(
                      onPressed: secret == null ? () => load('show') : hide,
                      child: Text(secret == null ? '查看密钥' : '隐藏密钥'),
                    ),
                  if (loaded)
                    TextButton(
                      onPressed: () => confirm('rotate'),
                      child: Text(expires == null ? '生成密钥' : '刷新密钥'),
                    ),
                  if (loaded && expires != null)
                    TextButton(
                      onPressed: () => confirm('revoke'),
                      child: const Text('撤销密钥'),
                    ),
                ],
              ),
          ],
        ),
      ),
    ),
  );
}
