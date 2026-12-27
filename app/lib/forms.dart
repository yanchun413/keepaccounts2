import 'package:material_ui/material_ui.dart';
import 'book.dart';
import 'welcome.dart';
import 'ledger_ui.dart';
import 'store.dart';

Future<bool> editor(
  BuildContext context,
  String title,
  List<Widget> Function(StateSetter) fields,
  Future<void> Function() save, {
  String label = '保存',
  Future<void> Function()? remove,
}) async {
  String error = '';
  bool busy = false;
  if (!title.endsWith('？') && !title.startsWith('授权直连') && title != '确认操作？') {
    return await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => StatefulBuilder(
              builder: (ctx, set) {
                Future<void> submit(Future<void> Function() fn) async {
                  if (busy) return;
                  set(() {
                    busy = true;
                    error = '';
                  });
                  try {
                    await fn();
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    if (!ctx.mounted) return;
                    set(() {
                      busy = false;
                      error = e is ApiFailure
                          ? e.message
                          : '暂时无法保存，请检查网络或手机存储空间后重试';
                    });
                    ScaffoldMessenger.of(ctx)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(error),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                  }
                }

                return PopScope(
                  canPop: !busy,
                  child: Scaffold(
                    appBar: AppBar(
                      title: Text(title),
                      actions: [
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => Navigator.pop(ctx, false),
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                    body: SafeArea(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final field in fields(set))
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: field,
                              ),
                            if (error.isNotEmpty)
                              Text(
                                error,
                                style: TextStyle(
                                  color: Theme.of(ctx).colorScheme.error,
                                ),
                              ),
                            if (remove != null)
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () async {
                                        if (await editor(
                                              ctx,
                                              '删除规则？',
                                              (_) => [
                                                const Text('删除后会重新匹配所有账单。'),
                                              ],
                                              () async {},
                                              label: '删除',
                                            ) &&
                                            ctx.mounted)
                                          await submit(remove);
                                      },
                                child: const Text('删除规则'),
                              ),
                          ],
                        ),
                      ),
                    ),
                    bottomNavigationBar: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: FilledButton(
                          onPressed: busy ? null : () => submit(save),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 50),
                          ),
                          child: Text(busy ? '正在处理…' : label),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ) ??
        false;
  }
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (c, set) {
            Future<void> submit(Future<void> Function() action) async {
              if (busy) return;
              set(() {
                busy = true;
                error = '';
              });
              try {
                await action();
                if (c.mounted) Navigator.pop(c, true);
              } catch (e) {
                if (c.mounted)
                  set(() {
                    busy = false;
                    error = e is ApiFailure ? e.message : '操作未完成，请检查网络或存储空间';
                  });
              }
            }

            return PopScope(
              canPop: !busy,
              child: AlertDialog(
                insetPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 28,
                ),
                title: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge!.copyWith(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xff123552),
                  ),
                ),
                scrollable: true,
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final field in fields(set))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: field,
                      ),
                    if (error.isNotEmpty)
                      Text(error, style: const TextStyle(color: Colors.red)),
                  ],
                ),
                actions: [
                  if (remove != null)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () async {
                              final yes = await showDialog<bool>(
                                context: c,
                                builder: (d) => AlertDialog(
                                  title: const Text('确认删除？'),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(d, false),
                                      child: const Text('取消'),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.pop(d, true),
                                      child: const Text('删除'),
                                    ),
                                  ],
                                ),
                              );
                              if (yes == true && c.mounted)
                                await submit(remove);
                            },
                      child: const Text(
                        '删除',
                        style: TextStyle(color: Colors.red),
                      ),
                    ),
                  TextButton(
                    onPressed: busy ? null : () => Navigator.pop(c, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: busy ? null : () => submit(save),
                    child: Text(busy ? '处理中…' : label),
                  ),
                ],
              ),
            );
          },
        ),
      ) ??
      false;
}

Widget input(
  String label,
  ValueChanged<String> change, {
  String value = '',
  bool secret = false,
  bool numeric = false,
  int max = 40,
}) => TextFormField(
  initialValue: value,
  maxLength: max,
  decoration: InputDecoration(labelText: label, counterText: ''),
  obscureText: secret,
  keyboardType: numeric
      ? const TextInputType.numberWithOptions(decimal: true)
      : TextInputType.text,
  onChanged: change,
);
Widget choice(
  String title,
  List<String> options,
  String selected,
  ValueChanged<String> update,
) => DropdownButtonFormField<String>(
  isExpanded: true,
  decoration: InputDecoration(labelText: title),
  initialValue: selected,
  items: [for (final v in options) DropdownMenuItem(value: v, child: Text(v))],
  onChanged: (v) {
    if (v != null) update(v);
  },
);

Future<void> entryForm(BuildContext context, Store store, Json? old) async {
  final b = store.book;
  var kind = old?['kind'] as String? ?? '支出',
      note = old?['note'] as String? ?? '';
  var text = old == null ? '' : money(old['cents']);
  var when = old == null
      ? timestamp(DateTime.now())
      : old['time'] as String? ?? '';
  bool resetAi = false;
  var selected = old?['manual'] as String? ?? '未分类';
  final labels = {'未分类', ...b.categories, selected}.toList();
  var busy = false, error = '';
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (page) => StatefulBuilder(
        builder: (ctx, set) {
          Future<void> submit({bool remove = false}) async {
            if (busy) return;
            if (remove &&
                !await editor(
                  ctx,
                  '删除这笔账单？',
                  (_) => [Text('删除后无法恢复。')],
                  () async {},
                  label: '确认删除',
                ))
              return;
            if (!ctx.mounted) return;
            set(() {
              busy = true;
              error = '';
            });
            try {
              if (remove) {
                await store.change(
                  b.id,
                  (next) => next.save({'id': old!['id'], 'deleted': true}),
                );
              } else {
                final cents = amount(text);
                if (cents == null || cents <= 0)
                  throw ApiFailure('请输入大于零且最多两位小数的金额', 0);
                final date = DateTime.tryParse(when);
                if (when.isNotEmpty &&
                    (date == null || timestamp(date) != when))
                  throw ApiFailure('格式示例 2026-12-24 12:30:00', 0);
                await store.change(
                  b.id,
                  (next) => next.save({
                    if (old != null) 'id': old['id'],
                    'kind': kind,
                    'cents': cents,
                    'note': note.trim(),
                    'time': when.isEmpty ? null : when,
                    'manual': selected == '未分类' ? null : selected,
                    if (selected == '未分类' && resetAi) 'ai': null,
                  }),
                );
              }
              if (ctx.mounted) Navigator.pop(ctx);
            } catch (e) {
              if (ctx.mounted)
                set(() {
                  busy = false;
                  error = e is ApiFailure ? e.message : '未能保存，请重试';
                });
            }
          }

          final preview = <String, dynamic>{
            ...?old,
            'manual': selected == '未分类' ? null : selected,
            if (selected == '未分类' && resetAi) 'ai': null,
            'note': note,
          };
          b.classify(preview);
          final icons = b.icons;
          return Scaffold(
            appBar: AppBar(
              title: Text(old == null ? '记一笔' : '编辑账单'),
              actions: [
                if (old != null)
                  IconButton(
                    tooltip: '删除',
                    onPressed: () => submit(remove: true),
                    icon: Icon(Icons.delete_outline),
                  ),
              ],
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 22),
                children: [
                  Row(
                    children: [
                      for (final k in kinds)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: ChoiceChip(
                              showCheckmark: false,
                              label: Center(child: Text(k)),
                              selected: kind == k,
                              onSelected: (_) => set(() => kind = k),
                            ),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: 12),
                  TextFormField(
                    initialValue: text,
                    onChanged: (v) => text = v,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
                    decoration: InputDecoration(
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      hintStyle: TextStyle(
                        color: Color(0xff8296a5),
                        fontWeight: FontWeight.w400,
                      ),
                      labelText: '金额（元）',
                      prefixText: '¥ ',
                      hintText: '0.00',
                      filled: true,
                      fillColor: Theme.of(context).colorScheme.primaryContainer,
                    ),
                  ),
                  SizedBox(height: 12),
                  TextFormField(
                    initialValue: note,
                    onChanged: (v) => set(() => note = v),
                    maxLength: 500,
                    minLines: 2,
                    maxLines: 5,
                    style: TextStyle(
                      fontSize: 19,
                      height: 1.5,
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: InputDecoration(
                      labelText: '备注',
                      hintText: '写下这笔钱的用途',
                      counterText: '',
                    ),
                  ),
                  SizedBox(height: 14),
                  Material(
                    color: Theme.of(ctx).colorScheme.surface,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        ListTile(
                          leading: CategoryMark(
                            Book.category(preview),
                            mark: icons[Book.category(preview)],
                          ),
                          title: Text(Book.category(preview)),
                          trailing: Icon(Icons.chevron_right),
                          onTap: () async {
                            final picked = await showModalBottomSheet<String>(
                              context: ctx,
                              isScrollControlled: true,
                              useSafeArea: true,
                              showDragHandle: true,
                              builder: (sheet) => SizedBox(
                                height: MediaQuery.sizeOf(sheet).height * .56,
                                child: Column(
                                  children: [
                                    Text(
                                      '选择分类',
                                      style: Theme.of(
                                        sheet,
                                      ).textTheme.titleMedium,
                                    ),
                                    Expanded(
                                      child: GridView.builder(
                                        padding: EdgeInsets.all(14),
                                        itemCount: labels.length,
                                        gridDelegate:
                                            SliverGridDelegateWithFixedCrossAxisCount(
                                              crossAxisCount: 4,
                                              mainAxisExtent: 102,
                                              crossAxisSpacing: 6,
                                              mainAxisSpacing: 6,
                                            ),
                                        itemBuilder: (_, i) {
                                          final c = labels[i];
                                          return Material(
                                            color: c == Book.category(preview)
                                                ? Theme.of(
                                                    sheet,
                                                  ).colorScheme.primaryContainer
                                                : Colors.transparent,
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                            child: InkWell(
                                              onTap: () =>
                                                  Navigator.pop(sheet, c),
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  CategoryMark(
                                                    c,
                                                    mark: icons[c],
                                                  ),
                                                  SizedBox(height: 6),
                                                  Text(
                                                    c,
                                                    textAlign: TextAlign.center,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                            if (picked != null && ctx.mounted)
                              set(() {
                                selected = picked;
                                resetAi = picked == '未分类';
                              });
                          },
                        ),
                        Divider(height: 1, indent: 16, endIndent: 16),
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: BillTime(when, (v) => set(() => when = v)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (error.isNotEmpty)
                      Text(error, style: TextStyle(color: Colors.red)),
                    FilledButton(
                      onPressed: busy ? null : submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: Color.lerp(
                          Theme.of(context).colorScheme.primaryContainer,
                          Theme.of(context).colorScheme.primary,
                          .16,
                        )!,
                        foregroundColor: Theme.of(
                          context,
                        ).colorScheme.onSurface,
                        minimumSize: const Size(0, 48),
                      ),
                      child: Text('保存'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

Future<void> newCategory(BuildContext context, Store s) async {
  final id = s.book.id;
  var name = '';
  String? icon;
  await editor(
    context,
    '新建分类',
    (set) => [
      input('分类名称', (v) => set(() => name = v)),
      ListTile(
        leading: CategoryMark(name, mark: icon ?? suggestMark(name)),
        title: Text('选择图标'),
        trailing: Icon(Icons.chevron_right),
        onTap: () async {
          final mark = await pickMark(context);
          if (mark != null) set(() => icon = mark);
        },
      ),
    ],
    () => s.change(id, (b) {
      final clean = name.trim();
      if (clean.isEmpty || ['自动分类', '未分类', ...b.categories].contains(clean))
        throw ApiFailure('请使用未占用的分类名称', 0);
      b.configure(
        labels: [...b.categories, clean],
        marks: {...b.icons, clean: icon ?? suggestMark(clean)},
      );
    }),
  );
}

Future<void> ruleForm(
  BuildContext context,
  Store s, {
  int? index,
  String? category,
}) async {
  final b = s.book;
  final old = index == null ? null : b.rules[index];
  var text = old?['word'] as String? ?? '';
  var label = category ?? old?['category'] as String? ?? b.categories.first;
  Future<void> update(bool remove) => s.change(b.id, (next) {
    if (b.prefs['op'] != next.prefs['op']) throw ApiFailure('规则已更新，请重新打开', 0);
    final list = next.rules;
    if (remove) {
      list.removeAt(index!);
    } else {
      final words = ruleWords(text);
      if (words.isEmpty) throw ApiFailure('还没有关键词，请输入一个词，例如早餐。', 0);
      if (words.length > 300)
        throw ApiFailure(
          '这条规则有 ${words.length} 个关键词，最多 300 个。请删减 ${words.length - 300} 个，或把多出的词放到新规则里。',
          0,
        );
      if (words.any((w) => w.runes.length > 40))
        throw ApiFailure(
          '第 ${words.indexWhere((w) => w.runes.length > 40) + 1} 个词超过 40 个字，请缩短或用英文逗号分开。',
          0,
        );
      final r = {
        'word': words.join(','),
        'category': label,
        'enabled': old?['enabled'] ?? true,
      };
      if (index == null) {
        list.add(r);
      } else {
        list[index] = r;
      }
    }
    if (list.expand((r) => ruleWords(r['word'])).length > 1000)
      throw ApiFailure('所有规则合计最多 1000 个关键词', 0);
    next.configure(ordered: list);
  });
  await editor(
    context,
    index == null ? '新增规则' : '编辑规则',
    (set) => [
      TextFormField(
        initialValue: text,
        minLines: 2,
        maxLines: 6,

        decoration: InputDecoration(
          labelText: '关键词',
          hintText: '早餐,咖啡,面包',
          helperText: '用英文逗号 , 分隔，备注命中任意一个即可',
          helperMaxLines: 2,
          counterText: '${ruleWords(text).length} / 300',
          counterStyle: TextStyle(
            color: ruleWords(text).length > 300 ? Colors.red : Colors.blueGrey,
          ),
        ),
        onChanged: (v) => set(() => text = v),
      ),
      SizedBox(height: 12),
      choice('分类', b.categories, label, (v) => set(() => label = v)),
    ],
    () => update(false),
    remove: index == null ? null : () => update(true),
  );
}

Future<bool> createLocal(BuildContext context, Store s) {
  var name = '';
  return editor(
    context,
    '新建本地账号',
    (_) => [input('账本名称', (v) => name = v)],
    () => s.create(name),
  );
}

Future<bool> login(BuildContext context, Store s) async {
  final owner = s.book.id;
  bool email = false, hidden = true, busy = false;
  String name = '', password = '', error = '';
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (page) => StatefulBuilder(
            builder: (ctx, set) {
              Future<void> submit() async {
                if (busy) return;
                if (name.trim().isEmpty || password.isEmpty) {
                  set(() => error = email ? '请填写邮箱和验证码' : '请填写用户名和密码');
                  return;
                }
                set(() {
                  busy = true;
                  error = '';
                });
                try {
                  final session = await s.request(
                    email ? 'verify' : 'login',
                    email
                        ? {'email': name.trim(), 'code': password.trim()}
                        : {'name': name.trim(), 'password': password},
                  );
                  if (owner != s.book.id) throw ApiFailure('账号已切换', 0);
                  await s.login(session);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted)
                    set(() {
                      busy = false;
                      error = e is ApiFailure ? e.message : '登录未完成，请检查网络后重试';
                    });
                }
              }

              InputDecoration field(
                String title,
                IconData icon, {
                Widget? suffix,
              }) => InputDecoration(
                labelText: title,
                filled: true,
                fillColor: Theme.of(context).colorScheme.surface,
                prefixIcon: Icon(icon),
                suffixIcon: suffix,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.primaryContainer,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.primary,
                    width: 1.6,
                  ),
                ),
              );
              return PopScope(
                canPop: !busy,
                child: Scaffold(
                  appBar: AppBar(
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.primaryContainer,
                    title: Text('登录云账号', style: TextStyle(fontSize: 17)),
                  ),
                  body: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Theme.of(context).colorScheme.primaryContainer,
                          Theme.of(context).colorScheme.surfaceContainerLow,
                          Colors.white,
                        ],
                      ),
                    ),
                    child: SafeArea(
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(24, 12, 24, 36),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 410),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Center(
                                  child: CustomPaint(
                                    size: Size.square(72),
                                    painter: NotebookMark(),
                                  ),
                                ),
                                SizedBox(height: 16),
                                Text(
                                  '小蓝记账',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 29,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                SizedBox(height: 6),
                                Text(
                                  '同一个云账本，换台设备接着记',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                  ),
                                ),
                                SizedBox(height: 30),
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    children: [
                                      for (final mode in [false, true])
                                        Expanded(
                                          child: Material(
                                            color: email == mode
                                                ? Theme.of(
                                                    context,
                                                  ).colorScheme.surface
                                                : Colors.transparent,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            child: InkWell(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              onTap: busy
                                                  ? null
                                                  : () {
                                                      if (mode != email)
                                                        set(() {
                                                          email = mode;
                                                          name = password =
                                                              error = '';
                                                          hidden = true;
                                                        });
                                                    },
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 12,
                                                    ),
                                                child: Text(
                                                  mode ? '邮箱验证码' : '密码登录',
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: email == mode
                                                        ? const Color(
                                                            0xff057bb5,
                                                          )
                                                        : const Color(
                                                            0xff506b80,
                                                          ),
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                SizedBox(height: 24),
                                TextFormField(
                                  key: ValueKey('login-$email'),
                                  enabled: !busy,
                                  onChanged: (v) => name = v,
                                  autofillHints: [
                                    email
                                        ? AutofillHints.email
                                        : AutofillHints.username,
                                  ],
                                  keyboardType: email
                                      ? TextInputType.emailAddress
                                      : TextInputType.text,
                                  textInputAction: TextInputAction.next,
                                  decoration: field(
                                    email ? '邮箱' : '用户名',
                                    email
                                        ? Icons.mail_outline
                                        : Icons.person_outline,
                                  ),
                                ),
                                SizedBox(height: 16),
                                TextFormField(
                                  key: ValueKey('password-$email'),
                                  enabled: !busy,
                                  obscureText: !email && hidden,
                                  onChanged: (v) => password = v,
                                  keyboardType: email
                                      ? TextInputType.number
                                      : TextInputType.text,
                                  autofillHints: [
                                    email
                                        ? AutofillHints.oneTimeCode
                                        : AutofillHints.password,
                                  ],
                                  onFieldSubmitted: (_) => submit(),
                                  decoration: field(
                                    email ? '6 位验证码' : '密码',
                                    Icons.lock_outline,
                                    suffix: email
                                        ? null
                                        : IconButton(
                                            tooltip: hidden ? '显示密码' : '隐藏密码',
                                            onPressed: () =>
                                                set(() => hidden = !hidden),
                                            icon: Icon(
                                              hidden
                                                  ? Icons.visibility_outlined
                                                  : Icons
                                                        .visibility_off_outlined,
                                            ),
                                          ),
                                  ),
                                ),
                                if (email)
                                  CodeButton(() => name)
                                else
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: busy
                                          ? null
                                          : () => resetPassword(ctx),
                                      child: Text('忘记密码'),
                                    ),
                                  ),
                                if (error.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Text(
                                      error,
                                      style: TextStyle(color: Colors.red),
                                    ),
                                  ),
                                FilledButton(
                                  onPressed: busy ? null : submit,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                    minimumSize: const Size(0, 52),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  ),
                                  child: Text(
                                    busy ? '正在登录…' : '登录账本',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                if (!s.book.cloud)
                                  TextButton(
                                    onPressed: busy
                                        ? null
                                        : () async {
                                            if (await registerCloud(
                                                  ctx,
                                                  s,
                                                  upgrade: false,
                                                ) &&
                                                ctx.mounted)
                                              Navigator.pop(ctx, true);
                                          },
                                    child: Text('还没有账号？注册云账号'),
                                  ),
                                SizedBox(height: 12),
                                Text(
                                  '登录后，本机账本仍独立保存，不会自动合并。',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ) ??
      false;
}

class CodeButton extends StatefulWidget {
  final String Function() email;
  final String purpose;
  const CodeButton(this.email, {super.key, this.purpose = 'login'});
  @override
  State<CodeButton> createState() => _CodeButtonState();
}

class _CodeButtonState extends State<CodeButton> {
  bool sending = false;
  String tip = '';
  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextButton(
        onPressed: sending
            ? null
            : () async {
                final address = widget.email().trim();
                if (!address.contains('@')) {
                  setState(() => tip = '请先填写邮箱');
                  return;
                }
                setState(() {
                  sending = true;
                  tip = '';
                });
                try {
                  await post('code', {
                    'email': address,
                    'purpose': widget.purpose,
                  });
                  if (mounted) setState(() => tip = '验证码已发送，5 分钟内有效');
                } catch (e) {
                  if (mounted)
                    setState(
                      () => tip = e is ApiFailure ? e.message : '发送失败，请检查网络',
                    );
                } finally {
                  if (mounted) setState(() => sending = false);
                }
              },
        child: Text(sending ? '发送中…' : '发送邮箱验证码'),
      ),
      if (tip.isNotEmpty) Text(tip),
    ],
  );
}

Future<bool> registerCloud(
  BuildContext context,
  Store s, {
  required bool upgrade,
}) {
  final original = s.book;
  var name = '', password = '', email = '', code = '';
  return editor(
    context,
    upgrade ? '升级云账号' : '注册云账号',
    (_) => [
      Text(
        upgrade
            ? '将「${original.name}」的 ${original.activeCount} 笔账单、分类和规则上传到新云账号。成功后释放一个本地名额。AI 原图、原文和个人密钥留在本机。'
            : '注册后自动登录新的空云账本。原本地账号保留在这台手机上，随时可以切换回来。',
      ),
      input('用户名（字母开头，4–20 位）', (v) => name = v, max: 20),
      input('密码（至少 8 位）', (v) => password = v, max: 128, secret: true),
      input('邮箱', (v) => email = v, max: 254),
      CodeButton(() => email),
      input('6 位验证码', (v) => code = v, max: 6),
    ],
    () async {
      if (original.id != s.book.id ||
          s.book.cloud ||
          (upgrade && !s.book.canUpgrade))
        throw ApiFailure('当前账本状态已变化，请重新打开', 0);
      if (!RegExp(r'^[A-Za-z][A-Za-z0-9]{3,19}$').hasMatch(name.trim()))
        throw ApiFailure('用户名须为字母开头的 4–20 位英文字母或数字', 0);
      if (password.trim().length < 8 || password.trim() != password)
        throw ApiFailure('密码至少 8 位，首尾不能有空格', 0);
      if (!RegExp(r'^\d{6}$').hasMatch(code))
        throw ApiFailure('请输入 6 位邮箱验证码', 0);
      final data = {
        'name': name.trim(),
        'password': password,
        'email': email.trim(),
        'code': code,
      };
      if (upgrade) {
        await s.upgrade(original.id, data);
      } else {
        await s.login(await s.request('verify', data));
      }
    },
    label: upgrade ? '确认上传并升级' : '注册并登录',
  );
}

Future<void> changeEmail(BuildContext context, Store s) async {
  final owner = s.book.id;
  var current = '', oldCode = '', replacement = '', newCode = '';
  await editor(
    context,
    '更换绑定邮箱',
    (_) => [
      input('原邮箱', (v) => current = v, max: 254),
      CodeButton(() => current, purpose: 'current'),
      input('原邮箱验证码', (v) => oldCode = v, max: 6),
      input('新邮箱', (v) => replacement = v, max: 254),
      CodeButton(() => replacement, purpose: 'replacement'),
      input('新邮箱验证码', (v) => newCode = v, max: 6),
    ],
    () async {
      final token = await s.secrets.read(key: 'cloud.$owner');
      if (s.book.id != owner || token == null) throw ApiFailure('请重新登录', 401);
      await post('email', {
        'current': {'email': current.trim(), 'code': oldCode},
        'replacement': {'email': replacement.trim(), 'code': newCode},
      }, token);
    },
    label: '确认更换',
  );
}

Future<void> resetPassword(BuildContext context) async {
  var email = '', code = '', password = '';
  await editor(
    context,
    '设置云账号密码',
    (_) => [
      const Text('新密码生效后，所有设备都需要重新登录。'),
      input('绑定邮箱', (v) => email = v, max: 254),
      CodeButton(() => email, purpose: 'password'),
      input('6 位验证码', (v) => code = v, max: 6),
      input('新密码（至少 8 位）', (v) => password = v, secret: true, max: 128),
    ],
    () async {
      await post('password', {
        'email': email.trim(),
        'code': code,
        'password': password,
      });
    },
    label: '确认重设',
  );
}

Future<bool> clearBook(
  BuildContext context,
  Store s, {
  bool pause = false,
}) async {
  final b = s.book;
  const local = '仅本机',
      cloud = '仅云端',
      both = '本机和云端',
      keep = '保留云端账本',
      erase = '删除云端账本';
  var scope = pause ? keep : local;
  if (!await editor(
        context,
        pause ? '关闭云同步' : '选择清除范围',
        (set) => [
          choice(
            '范围',
            pause
                ? [keep, erase]
                : [
                    local,
                    if (b.cloud) ...[cloud, both],
                  ],
            scope,
            (v) => set(() => scope = v),
          ),
        ],
        () async {},
        label: '下一步',
      ) ||
      !context.mounted)
    return false;
  final wipeLocal = scope == local || scope == both;
  final wipeCloud = scope == cloud || scope == both || scope == erase;
  return editor(
    context,
    '确认操作？',
    (_) => [
      Text('账号「${b.name}」 · $scope'),
      if (wipeCloud)
        const Text('永久删除云端账单、分类和规则。其他设备再次同步时将重置账本，未同步修改也会丢失。保留云账号登录资格。'),
      if (wipeLocal)
        const Text('删除本机此账号及未同步修改、识别资料和密钥，无法恢复。')
      else
        const Text('保留这台手机上的账本，停止后续同步。'),
    ],
    () => s.storageAction(b.id, local: wipeLocal, cloud: wipeCloud),
    label: pause ? '确认关闭' : '确认清除',
  );
}

Future<void> admin(BuildContext context, Store s) async {
  final id = s.book.id;
  try {
    final token = await s.secrets.read(key: 'cloud.$id');
    if (token == null || !s.admin || s.book.id != id) return;
    final info = await post('admin', {}, token);
    if (!context.mounted || s.book.id != id) return;
    await editor(
      context,
      '云账号管理',
      (set) => [
        Text("共 ${info['accounts']} 个云账号"),
        for (final user in info['users'])
          ListTile(
            title: Text(user['name']),
            subtitle: Text(user['admin'] == 1 ? '管理员' : '普通用户'),
            trailing: Switch(
              value: user['active'] == 1,
              onChanged: user['id'] == id
                  ? null
                  : (v) async {
                      final ok = await editor(
                        context,
                        v ? '启用账号' : '停用账号',
                        (_) => [Text(user['name'])],
                        () async {
                          if (s.book.id != id) throw ApiFailure('账号已切换', 0);
                          await post('admin/state', {
                            'id': user['id'],
                            'active': v,
                          }, token);
                        },
                        label: '确认',
                      );
                      if (ok && context.mounted)
                        set(() => user['active'] = v ? 1 : 0);
                    },
            ),
          ),
      ],
      () async {},
      label: '完成',
    );
  } catch (e) {
    if (context.mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法获取账号列表，请检查网络和管理员权限')));
  }
}

Future<bool> downgrade(BuildContext context, Store s) async {
  final owner = s.book.id;
  if (!s.hasSlot) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已满 3 个本地账号，请先释放一个名额')));
    return false;
  }
  var email = '', code = '';
  return editor(
    context,
    '降级为本地账号',
    (_) => [
      Text('「${s.book.name}」同步完成后将保存在本机。云账号和云端所有账单将永久删除，其他设备会被强制退出。'),
      input('绑定邮箱', (v) => email = v, max: 254),
      CodeButton(() => email, purpose: 'downgrade'),
      input('6 位验证码', (v) => code = v, max: 6),
    ],
    () => s.downgrade(
      owner,
      email.trim(),
      code,
      confirm: (count) async {
        if (!context.mounted) return false;
        return editor(
          context,
          '永久删除云账号？',
          (_) => [
            Text('「${s.book.name}」的 $count 笔账单已核对并保存到本机。其他设备会退出，云端账号与账本无法恢复。'),
          ],
          () async {},
          label: '删除云账号，保留本机',
        );
      },
    ),
    label: '同步并核对账单',
  );
}

Future<void> changeCategory(
  BuildContext context,
  Store store,
  String old,
) async {
  final source = store.book;
  var name = old;
  String? mark = source.icons[old];
  await editor(
    context,
    '编辑分类',
    (set) => [
      input('分类名称', (v) => name = v, value: name),
      ListTile(
        leading: CategoryMark(name, mark: mark),
        title: const Text('更换图标'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final value = await pickMark(context);
          if (value != null && context.mounted) set(() => mark = value);
        },
      ),
    ],
    () => store.change(source.id, (b) {
      if (!b.categories.contains(old)) throw ApiFailure('分类已更新，请返回后重试。', 0);
      final label = name.trim();
      if (label.isEmpty) throw ApiFailure('请填写分类名称。', 0);
      if (label == '未分类' ||
          label == '自动分类' ||
          (label != old && b.categories.contains(label)))
        throw ApiFailure('分类名已被使用，请换一个。', 0);
      b.rename(old, label, mark ?? suggestMark(label));
    }),
  );
}
