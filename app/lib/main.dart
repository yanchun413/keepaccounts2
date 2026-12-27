import 'photos.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'book.dart';
import 'store.dart';
import 'forms.dart';
import 'welcome.dart';
import 'upgrade.dart';
import 'ledger_ui.dart';
import 'access_key.dart';
import 'recognition.dart';

const blue = Color(0xff057db9), ink = Color(0xff173954);
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await Store.init();
  final recent = <String, DateTime>{};
  store.onIssue = (stage, err, stack) {
    final now = DateTime.now();
    if (now.difference(recent[stage] ?? DateTime(2000)).inMinutes < 5) return;
    recent[stage] = now;
    unawaited(reportIssue(store, store.book, uid(), stage, err, stack, 0, 0));
  };
  final handler = FlutterError.onError;
  FlutterError.onError = (details) {
    handler?.call(details);
    store.onIssue?.call(
      'app',
      details.exception,
      details.stack ?? StackTrace.empty,
    );
  };
  runApp(Xiaolan(store));
}

class JoinedSlide extends PageTransitionsBuilder {
  const JoinedSlide();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
    Widget child,
  ) {
    Animation<Offset> move(Animation<double> a, double x, double y) => Tween(
      begin: Offset(x, 0),
      end: Offset(y, 0),
    ).animate(a.drive(CurveTween(curve: Curves.easeInOutCubic)));
    return SlideTransition(
      position: move(secondary, 0, -1),
      child: SlideTransition(position: move(animation, 1, 0), child: child),
    );
  }
}

class Xiaolan extends StatelessWidget {
  final Store store;
  const Xiaolan(this.store, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (ctx, _) {
      final id = store.book.theme;
      final seed = Color((themes[id] ?? themes['sky']!).$2);
      ThemeData skin(Brightness brightness) {
        final dark = brightness == Brightness.dark;
        final scheme = ColorScheme.fromSeed(
          seedColor: seed,
          brightness: brightness,
          primary: dark ? const Color(0xff91d4ff) : seed,
        );
        final surface = dark ? const Color(0xff192531) : Colors.white;
        final base = dark
            ? const Color(0xff101820)
            : Color.lerp(Colors.white, seed, .045)!;
        final pale = dark
            ? scheme.primaryContainer
            : Color.lerp(Colors.white, seed, .16)!;
        return ThemeData(
          pageTransitionsTheme: const PageTransitionsTheme(
            builders: {
              TargetPlatform.android: JoinedSlide(),
              TargetPlatform.iOS: JoinedSlide(),
            },
          ),
          colorScheme: scheme.copyWith(
            surface: surface,
            primaryContainer: pale,
          ),
          scaffoldBackgroundColor: base,
          dialogTheme: DialogThemeData(
            backgroundColor: surface,
            surfaceTintColor: Colors.transparent,
          ),
          appBarTheme: AppBarTheme(
            backgroundColor: base,
            foregroundColor: scheme.onSurface,
            centerTitle: false,
          ),
          navigationBarTheme: NavigationBarThemeData(
            backgroundColor: surface,
            indicatorColor: pale,
            height: 70,
          ),
          chipTheme: ChipThemeData(
            backgroundColor: surface,
            selectedColor: pale,
            side: BorderSide.none,
            shape: const StadiumBorder(),
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: surface,
            hintStyle: TextStyle(
              color: dark ? Colors.grey.shade400 : Colors.blueGrey.shade400,
              fontWeight: FontWeight.w400,
            ),
            border: const OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.all(Radius.circular(16)),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide(color: scheme.primary),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        );
      }

      return MaterialApp(
        title: '小蓝记账',
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: skin(Brightness.light),
        darkTheme: skin(Brightness.dark),
        themeMode: id == 'system'
            ? ThemeMode.system
            : id == 'dark'
            ? ThemeMode.dark
            : ThemeMode.light,
        home: Home(store),
      );
    },
  );
}

const themes = {
  'sky': ('晴空蓝', 0xff057db9),
  'mint': ('薄荷绿', 0xff00866a),
  'pink': ('樱花粉', 0xffbe527c),
  'purple': ('薰衣草紫', 0xff8058bd),
  'orange': ('暖阳橙', 0xffbe621e),
  'dark': ('深色模式', 0xff1b3042),
  'system': ('跟随系统', 0xff607d8b),
};

class Home extends StatefulWidget {
  final Store store;
  const Home(this.store, {super.key});
  @override
  State<Home> createState() => _Home();
}

class _Home extends State<Home> with WidgetsBindingObserver {
  Color get blue => Theme.of(context).colorScheme.primary;
  Color get ink => Theme.of(context).colorScheme.onSurface;
  Store get s => widget.store;
  Book get b => s.book;
  final upgrade = Upgrade();
  int tab = 0;
  final pages = PageController();
  void go(int i) {
    if (pages.hasClients)
      pages.animateToPage(
        i,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeInOutCubic,
      );
  }

  DateTimeRange? range = preset('本月', DateTime.now());
  DateTimeRange? statsRange = preset('本月', DateTime.now());
  int order = 0;
  String? category;
  int queryKey = 0;

  String filter = '全部', query = '';
  Timer? timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!s.seen && mounted) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const WelcomeDialog(),
        );
        await s.markSeen();
      }
      if (mounted) {
        unawaited(s.sync());
        unawaited(upgrade.check(context, s));
      }
    });
    timer = Timer.periodic(const Duration(seconds: 30), (_) => s.sync());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (tab == 0) {
        setState(() => range = preset('本月', DateTime.now()));
      }
      unawaited(s.cleanRounds());
      unawaited(s.sync());
      if (mounted) unawaited(upgrade.check(context, s));
    }
  }

  @override
  void dispose() {
    feedback?.cancel();
    pages.dispose();
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void reset() {
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (pages.hasClients) pages.jumpToPage(0);
    setState(() {
      tab = 0;
      query = '';
      filter = '全部';
      range = preset('本月', DateTime.now());
      statsRange = range;
      order = 0;
      category = null;

      queryKey++;
    });
    unawaited(s.sync());
  }

  Widget panel(Widget child) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Material(type: MaterialType.transparency, child: child),
  );
  List<Json> get visible {
    final start = range == null ? null : dateLabel(range!.start),
        end = range == null ? null : dateLabel(range!.end);
    final key = query.trim().toLowerCase();
    return b.entries.where((r) {
      final t = r['time'] as String?;
      if (filter != '全部' && r['kind'] != filter) return false;
      if (start != null &&
          (t == null ||
              t.substring(0, 10).compareTo(start) < 0 ||
              t.substring(0, 10).compareTo(end!) > 0))
        return false;
      final c = Book.category(r);
      return (category == null || category == c) &&
          ('${r['note']} $c').toLowerCase().contains(key);
    }).toList()..sort((a, b) => compareEntries(a, b, order));
  }

  Future<void> dates(bool stats) async {
    final owner = b.id;
    final name = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '选择日期',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 14),
              for (final row in [
                ['今天', '昨天', '本周'],
                [
                  for (int i = 0; i < 3; i++)
                    DateTime(
                      DateTime.now().year,
                      DateTime.now().month - i,
                    ).toString().substring(0, 7),
                ],
                ['近30天', '近3个月', '近6个月'],
                ['全部时间'],
                ['自定义时间'],
              ])
                Row(
                  children: [
                    for (final value in row)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 12,
                              ),
                            ),
                            onPressed: () => Navigator.pop(
                              ctx,
                              value == '自定义时间' ? '自定义区间' : value,
                            ),
                            child: Text(
                              value.contains('-')
                                  ? '${int.parse(value.split('-').last)}月'
                                  : value,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final value in ['单日', '本年'])
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, value),
                      child: Text(value),
                    ),
                ],
              ),
              SizedBox(height: 10),
              for (final y in [
                ...{
                  DateTime.now().year,
                  for (final e in b.entries)
                    if (e['time'] != null) int.parse(e['time'].substring(0, 4)),
                },
              ]..sort((a, b) => b.compareTo(a)))
                ExpansionTile(
                  title: Text('$y 年'),
                  children: [
                    Wrap(
                      children: [
                        for (int m = 1; m <= 12; m++)
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, '$y-$m'),
                            child: Text('$m 月'),
                          ),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || name == null || owner != b.id) return;
    DateTimeRange? next;
    if (name.contains('-')) {
      final parts = name.split('-').map(int.parse).toList();
      next = preset('本月', DateTime(parts.first, parts.last));
    } else {
      next = await pickPeriod(context, name, stats ? statsRange : range);
    }
    if (!mounted || owner != b.id || (next == null && name != '全部时间')) return;
    setState(() {
      if (stats) {
        statsRange = next;
      } else {
        range = next;
      }
    });
  }

  Widget period({bool stats = false}) => Row(
    children: [
      IconButton(
        tooltip: '上月',
        icon: Icon(Icons.chevron_left),
        onPressed: () => shift(-1, stats),
      ),
      Expanded(
        child: TextButton(
          onPressed: () => dates(stats),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.calendar_today_outlined, size: 17),
                SizedBox(width: 8),
                Text(
                  periodLabel(stats ? statsRange : range),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                    color: ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: '下月',
        icon: Icon(Icons.chevron_right),
        onPressed: () => shift(1, stats),
      ),
    ],
  );
  void shift(int step, bool stats) {
    final current = (stats ? statsRange : range)?.start ?? DateTime.now();
    setState(() {
      final next = preset('本月', DateTime(current.year, current.month + step));
      if (stats) {
        statsRange = next;
      } else {
        range = next;
      }
    });
  }

  Widget summary(List<Json> rows) {
    Widget metric(String label, String value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          SizedBox(height: 3),
          FittedBox(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: ink,
              ),
            ),
          ),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Theme.of(context).colorScheme.primaryContainer,
            Theme.of(context).colorScheme.surfaceContainerLow,
          ],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          metric('支出（元）', money(-Book.sum(rows, '支出'))),
          metric('收入（元）', money(Book.sum(rows, '收入'))),
          Text(
            '${rows.length} 笔',
            style: TextStyle(color: blue, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  bool refreshed = false;
  Timer? feedback;
  Widget ledger() {
    final rows = visible;
    return RefreshIndicator(
      onRefresh: () async {
        final id = b.id;
        if (b.cloud && !s.paused) {
          if (!s.busy) await s.sync();
          for (int i = 0; i < 150 && s.busy && mounted; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
          if (!mounted || b.id != id) return;
          if (s.status != '已同步') {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(s.busy ? '仍在同步，请稍后查看' : s.status)),
            );
            return;
          }
        }
        if (!mounted) return;
        setState(() => refreshed = true);
        feedback?.cancel();
        feedback = Timer(const Duration(milliseconds: 1400), () {
          if (mounted) setState(() => refreshed = false);
        });
      },
      child: ListView.builder(
        key: PageStorageKey('ledger-${b.id}'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
        itemCount: rows.length + 1,
        itemBuilder: (context, i) {
          if (i == 0)
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                period(),
                summary(rows),
                TextFormField(
                  initialValue: query,
                  key: ValueKey((b.id, queryKey)),
                  decoration: InputDecoration(
                    hintText: '搜索备注或分类',
                    prefixIcon: Icon(Icons.search),
                    filled: true,
                    fillColor: Theme.of(context).colorScheme.surface,
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.all(Radius.circular(16)),
                    ),
                  ),
                  onChanged: (v) => setState(() => query = v),
                ),
                Row(
                  children: [
                    Expanded(
                      child: PopupMenuButton<String>(
                        tooltip: '按分类筛选',
                        onSelected: (v) =>
                            setState(() => category = v.isEmpty ? null : v),
                        itemBuilder: (_) => [
                          for (final c in ['', ...b.categories, '未分类'])
                            PopupMenuItem(
                              value: c,
                              child: Text(c.isEmpty ? '全部分类' : c),
                            ),
                        ],
                        child: Row(
                          children: [
                            Icon(Icons.tune, size: 18, color: blue),
                            SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                category ?? '全部分类',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Icon(Icons.expand_more, size: 17),
                          ],
                        ),
                      ),
                    ),
                    for (final n in [0, 2])
                      TextButton.icon(
                        onPressed: () =>
                            setState(() => order = order == n ? n + 1 : n),
                        style: TextButton.styleFrom(
                          foregroundColor: order ~/ 2 == n ~/ 2
                              ? blue
                              : Colors.blueGrey,
                        ),
                        icon: Icon(
                          order ~/ 2 != n ~/ 2
                              ? Icons.unfold_more
                              : order == n
                              ? Icons.arrow_downward_rounded
                              : Icons.arrow_upward_rounded,
                          size: 16,
                        ),
                        label: Text(n == 0 ? '时间' : '金额'),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final f in ['全部', ...kinds])
                        ChoiceChip(
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(
                            vertical: 6,
                            horizontal: 8,
                          ),
                          labelPadding: EdgeInsets.zero,
                          showCheckmark: false,
                          label: Text(
                            f,
                            style: TextStyle(
                              fontSize: 13,
                              color: filter == f
                                  ? Theme.of(context).colorScheme.primary
                                  : ink,
                            ),
                          ),
                          selected: filter == f,
                          onSelected: (_) => setState(() => filter = f),
                        ),
                    ],
                  ),
                ),
                if (rows.isEmpty)
                  panel(
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 36),
                      child: Center(child: Text('还没有符合条件的账单')),
                    ),
                  ),
              ],
            );
          final r = rows[i - 1], label = Book.category(r);
          return Card(
            color: Theme.of(context).colorScheme.surface,
            elevation: 0,
            child: ListTile(
              leading: CategoryMark(label, mark: b.icons[label]),
              title: Text(
                r['note'] == '' ? label : r['note'],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '$label · ${r['time'] ?? '未定义时间'}',
                style: TextStyle(fontSize: 12),
              ),
              trailing: Text(
                "${r['kind'] == '收入'
                    ? '+'
                    : r['kind'] == '支出'
                    ? '−'
                    : '≈'}${money(r['cents'])}",
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: r['kind'] == '收入' ? Colors.teal : ink,
                ),
              ),
              onTap: () => entryForm(context, s, r),
            ),
          );
        },
      ),
    );
  }

  Widget stats() {
    final span = statsRange;
    final rows = b.entries.where((r) {
      if (span == null) return true;
      final day = (r['time'] as String?)?.substring(0, 10);
      return day != null &&
          day.compareTo(dateLabel(span.start)) >= 0 &&
          day.compareTo(dateLabel(span.end)) <= 0;
    }).toList();
    final map = <String, int>{};
    for (final r in rows.where((r) => r['kind'] == '支出' && r['time'] != null)) {
      final c = Book.category(r);
      map[c] = (map[c] ?? 0) + (r['cents'] as int);
    }
    final sorted = map.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = Book.sum(rows, '支出');
    final icons = b.icons;
    return ListView(
      key: PageStorageKey('stats-${b.id}'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      children: [
        period(stats: true),
        summary(rows),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '支出排行',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
              ),
              if (sorted.isEmpty)
                Padding(padding: EdgeInsets.all(20), child: Text('暂无支出')),
              for (final e in sorted)
                InkWell(
                  onTap: () => details(e.key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    child: Row(
                      children: [
                        CategoryMark(e.key, mark: icons[e.key]),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      e.key,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Text(
                                    '¥${money(e.value)}  ·  ${(100 * e.value / total).toStringAsFixed(1)}%',
                                    style: TextStyle(
                                      color: ink,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: 9),
                              Container(
                                height: 9,
                                alignment: Alignment.centerLeft,
                                decoration: BoxDecoration(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: FractionallySizedBox(
                                  widthFactor: e.value / sorted.first.value,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(8),
                                      gradient: LinearGradient(
                                        colors: [
                                          Theme.of(context).colorScheme.primary,
                                          Color.lerp(
                                            Theme.of(
                                              context,
                                            ).colorScheme.primaryContainer,
                                            Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                            .16,
                                          )!,
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          color: Colors.blueGrey,
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Text(
          '未定义时间和不计收支的账单不计入收支合计。',
          style: TextStyle(color: Colors.blueGrey, fontSize: 12),
        ),
      ],
    );
  }

  void details(String label) {
    final span = statsRange, owner = b.id;
    int sort = 0;
    String unit = '日';
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (page) => Scaffold(
          appBar: AppBar(title: Text('$label · 支出明细')),
          body: SafeArea(
            child: StatefulBuilder(
              builder: (_, set) => ListenableBuilder(
                listenable: s,
                builder: (ctx, _) {
                  if (owner != b.id || s.retired)
                    return const SizedBox.shrink();
                  final periodRows = b.entries.where((r) {
                    if (r['kind'] != '支出' || r['time'] == null) return false;
                    final date = (r['time'] as String).substring(0, 10);
                    return span == null ||
                        (date.compareTo(dateLabel(span.start)) >= 0 &&
                            date.compareTo(dateLabel(span.end)) <= 0);
                  }).toList();
                  final items =
                      periodRows
                          .where((r) => Book.category(r) == label)
                          .toList()
                        ..sort((a, b) => compareEntries(a, b, sort));
                  final sum = Book.sum(items, '支出'),
                      total = Book.sum(periodRows, '支出');
                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: items.length + 1,
                    itemBuilder: (_, i) {
                      if (i == 0)
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            panel(
                              Row(
                                children: [
                                  CategoryMark(label, mark: b.icons[label]),
                                  SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(periodLabel(span)),
                                        Text(
                                          '¥${money(sum)}',
                                          style: TextStyle(
                                            fontSize: 25,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        Text(
                                          '${items.length} 笔  ·  占支出 ${(total == 0 ? 0 : 100 * sum / total).toStringAsFixed(1)}%',
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (items.isNotEmpty)
                              panel(
                                Column(
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '支出趋势',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        for (final u in ['日', '周', '月'])
                                          ChoiceChip(
                                            showCheckmark: false,
                                            label: Text(u),
                                            selected: u == unit,
                                            onSelected: (_) =>
                                                set(() => unit = u),
                                          ),
                                      ],
                                    ),
                                    trend(items, unit),
                                  ],
                                ),
                              ),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '账单明细',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                DropdownButton<int>(
                                  value: sort,
                                  items: [
                                    for (int n = 0; n < orders.length; n++)
                                      DropdownMenuItem(
                                        value: n,
                                        child: Text(orders[n]),
                                      ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) set(() => sort = v);
                                  },
                                ),
                              ],
                            ),
                            if (items.isEmpty) Text('当前分类暂无支出'),
                          ],
                        );
                      final row = items[i - 1];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        onTap: () => entryForm(ctx, s, row),
                        title: Text(row['note'] == '' ? label : row['note']),
                        subtitle: Text(row['time']),
                        trailing: Text('-${money(row['cents'])}'),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget trend(List<Json> items, String unit) {
    final points = <String, int>{};
    for (final row in items) {
      var day = DateTime.parse(row['time']);
      if (unit == '周')
        day = DateTime(day.year, day.month, day.day - day.weekday + 1);
      final key = dateLabel(day).substring(0, unit == '月' ? 7 : 10);
      points[key] = (points[key] ?? 0) + (row['cents'] as int);
    }
    final keys = points.keys.toList()..sort();
    final peak = points.values.fold<int>(1, (a, v) => v > a ? v : a);
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 166,
      child: LayoutBuilder(
        builder: (_, box) => ListView.builder(
          key: ValueKey(unit),
          scrollDirection: Axis.horizontal,
          itemCount: keys.length,
          itemBuilder: (_, i) {
            final k = keys[i], v = points[k]!;
            return SizedBox(
              width: (box.maxWidth / keys.length).clamp(76, box.maxWidth),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  FittedBox(
                    child: Text(money(v), style: TextStyle(fontSize: 12)),
                  ),
                  SizedBox(height: 5),
                  Container(
                    width: 25,
                    height: 4 + 96 * v / peak,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [colors.primary, colors.primaryContainer],
                      ),
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    unit == '周' ? '$k 起' : k,
                    style: TextStyle(fontSize: 11),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> reorderCategories() async {
    final original = b;
    final labels = b.categories;
    final save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(c).height * 0.66,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '拖动调整分类顺序',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text('完成'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: labels.length,
                    onReorderItem: (from, to) =>
                        set(() => labels.insert(to, labels.removeAt(from))),
                    itemBuilder: (_, i) => ListTile(
                      key: ValueKey(labels[i]),
                      leading: CategoryMark(
                        labels[i],
                        mark: b.icons[labels[i]],
                      ),
                      title: Text(labels[i]),
                      trailing: ReorderableDragStartListener(
                        index: i,
                        child: Padding(
                          padding: EdgeInsets.all(10),
                          child: Icon(Icons.drag_handle),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (save == true && mounted && b.id == original.id)
      await s.change(original.id, (next) {
        if (next.prefs['op'] == original.prefs['op'])
          next.configure(labels: labels);
      });
  }

  void openRules() {
    String? group;
    int page = 0;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (route) => Scaffold(
          appBar: AppBar(title: Text('关键词匹配')),
          body: SafeArea(
            child: ListenableBuilder(
              listenable: s,
              builder: (_, _) => s.retired
                  ? Center(child: Text('账号已停用'))
                  : StatefulBuilder(
                      builder: (ctx, refresh) => ruleList(
                        ctx,
                        group,
                        (name) => refresh(() {
                          group = name;
                          page = 0;
                        }),
                        page,
                        (v) => refresh(() => page = v),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget categories() {
    final labels = b.categories;
    return ListView(
      key: PageStorageKey('cats-${b.id}'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '我的分类 · ${labels.length}',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: ink,
                ),
              ),
            ),
            IconButton(
              tooltip: '分类排序',
              icon: Icon(Icons.swap_vert_rounded),
              onPressed: reorderCategories,
            ),
            TextButton.icon(
              icon: Icon(Icons.add, size: 18),
              label: Text('新建分类'),
              onPressed: () => newCategory(context, s),
            ),
          ],
        ),
        panel(
          LayoutBuilder(
            builder: (ctx, limits) {
              final columns = (limits.maxWidth / 76).floor().clamp(2, 6);
              return Wrap(
                runSpacing: 10,
                children: [
                  for (final label in labels)
                    SizedBox(
                      width: limits.maxWidth / columns,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onLongPress: () async {
                          await changeCategory(context, s, label);
                          if (mounted &&
                              category == label &&
                              !b.categories.contains(label))
                            setState(() => category = null);
                        },
                        onTap: () => setState(() {
                          go(0);
                          category = label;
                          range = preset('本月', DateTime.now());
                          filter = '全部';
                          query = '';
                          queryKey++;
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 8,
                            horizontal: 3,
                          ),
                          child: Column(
                            children: [
                              CategoryMark(label, mark: b.icons[label]),
                              SizedBox(height: 7),
                              Text(
                                label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                  color: ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        Center(
          child: Text(
            '点击查看账单，长按修改名称和图标',
            style: TextStyle(color: Colors.blueGrey, fontSize: 13),
          ),
        ),
      ],
    );
  }

  Widget ruleList(
    BuildContext context,
    String? group,
    ValueChanged<String?> chooseGroup,
    int requested,
    ValueChanged<int> jump,
  ) {
    final source = b;
    final rules = b.rules;
    final selected = b.categories.contains(group) ? group : null;
    final indices = [
      for (var i = 0; i < rules.length; i++)
        if (selected == null || rules[i]['category'] == selected) i,
    ];
    final counts = <String, int>{};
    for (final r in rules) {
      counts[r['category']] = (counts[r['category']] ?? 0) + 1;
    }
    final count = ((indices.length + 9) ~/ 10).clamp(1, 100);
    final page = requested.clamp(0, count - 1);
    final slice = indices.skip(page * 10).take(10).toList();
    return ListView.builder(
      key: ValueKey((b.id, selected, page)),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      itemCount: slice.length + 2,
      itemBuilder: (ctx, item) {
        if (item == 0)
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              panel(
                Column(
                  children: [
                    SizedBox(
                      height: 106,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: b.categories.length + 1,
                        separatorBuilder: (_, _) => SizedBox(width: 6),
                        itemBuilder: (ctx, i) {
                          final name = i == 0 ? null : b.categories[i - 1];
                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => chooseGroup(name),
                            child: Container(
                              width: 72,
                              padding: const EdgeInsets.symmetric(
                                vertical: 6,
                                horizontal: 4,
                              ),
                              decoration: BoxDecoration(
                                color: name == selected
                                    ? Theme.of(
                                        context,
                                      ).colorScheme.primaryContainer
                                    : null,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (name == null)
                                    CircleAvatar(
                                      radius: 20,
                                      backgroundColor: Theme.of(
                                        context,
                                      ).colorScheme.surface,
                                      child: Icon(
                                        Icons.apps_rounded,
                                        color: blue,
                                      ),
                                    )
                                  else
                                    CategoryMark(name, mark: b.icons[name]),
                                  SizedBox(height: 5),
                                  Text(
                                    name ?? '全部',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: name == selected ? blue : ink,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '${name == null ? rules.length : counts[name] ?? 0} 条',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.blueGrey,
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
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '关键词规则 · ${indices.length}',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => ruleForm(context, s, category: selected),
                    icon: Icon(Icons.add, size: 18),
                    label: Text('新增规则'),
                  ),
                ],
              ),
              if (indices.isEmpty) panel(Text('暂无规则，点「新增规则」添加关键词。')),
            ],
          );
        if (item == slice.length + 1)
          return Column(
            children: [
              if (count > 1)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: page == 0 ? null : () => jump(page - 1),
                      child: Text('上一页'),
                    ),
                    DropdownButton<int>(
                      value: page,
                      items: [
                        for (int i = 0; i < count; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text('${i + 1} / $count 页'),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) jump(v);
                      },
                    ),
                    TextButton(
                      onPressed: page + 1 == count
                          ? null
                          : () => jump(page + 1),
                      child: Text('下一页'),
                    ),
                  ],
                ),

              TextButton.icon(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(builder: (_) => const RuleGuide()),
                ),
                icon: Icon(Icons.help_outline, size: 18),
                label: Text('规则说明'),
              ),
            ],
          );
        final i = slice[item - 1], r = rules[i];
        return Card(
          color: Theme.of(context).colorScheme.surface,
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.only(left: 14, right: 4),
            leading: CategoryMark(r['category'], mark: b.icons[r['category']]),
            title: Text(
              ruleWords(r['word']).take(8).join('、') +
                  (ruleWords(r['word']).length > 8 ? '…' : ''),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              "#${i + 1}  ${r['category']}  ·  ${ruleWords(r['word']).length} 个关键词",
            ),
            onTap: () => ruleForm(context, s, index: i),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Switch(
                  value: r['enabled'],
                  onChanged: (v) => s.change(source.id, (next) {
                    if (source.prefs['op'] != next.prefs['op']) return;
                    final list = next.rules;
                    list[i]['enabled'] = v;
                    next.configure(ordered: list);
                  }),
                ),
                PopupMenuButton<int>(
                  tooltip: '规则排序或编辑',
                  onSelected: (to) {
                    if (to == -1) {
                      ruleForm(context, s, index: i);
                      return;
                    }
                    s.change(source.id, (next) {
                      if (source.prefs['op'] != next.prefs['op']) return;
                      final list = next.rules;
                      list.insert(to, list.removeAt(i));
                      next.configure(ordered: list);
                    });
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: -1, child: Text('编辑规则')),
                    if (i > 0) const PopupMenuItem(value: 0, child: Text('置顶')),
                    if (i > 0) PopupMenuItem(value: i - 1, child: Text('上移一位')),
                    if (i + 1 < rules.length)
                      PopupMenuItem(value: i + 1, child: Text('下移一位')),
                    if (i + 1 < rules.length)
                      PopupMenuItem(value: rules.length - 1, child: Text('置底')),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget settingsGroup(List<Widget> items) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: ListTileTheme(
        data: ListTileThemeData(
          iconColor: blue,
          textColor: ink,
          minLeadingWidth: 22,
          horizontalTitleGap: 14,
        ),
        child: Column(
          children: [
            for (int i = 0; i < items.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  indent: 54,
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                ),
              if (items[i] is ListTile)
                Stack(
                  alignment: Alignment.centerRight,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 20),
                      child: items[i],
                    ),
                    const IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.only(right: 12),
                        child: Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: Colors.blueGrey,
                        ),
                      ),
                    ),
                  ],
                )
              else
                items[i],
            ],
          ],
        ),
      ),
    ),
  );
  void section(String title, List<Widget> Function(BuildContext) content) {
    final owner = b.id;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (page) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            child: ListenableBuilder(
              listenable: s,
              builder: (ctx, _) => owner != b.id || s.retired
                  ? const SizedBox.shrink()
                  : ListView(
                      padding: const EdgeInsets.all(14),
                      children: content(ctx),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget link(String title, IconData icon, VoidCallback open) =>
      ListTile(leading: Icon(icon), title: Text(title), onTap: open);
  Future<void> finishAccount(Future<bool> action) async {
    if (await action && mounted) reset();
  }

  void personal() => section(
    '个人信息',
    (ctx) => [
      settingsGroup([
        ListTile(
          leading: portrait(b),
          title: Text('更换头像'),
          trailing: Icon(Icons.chevron_right),
          onTap: () async {
            final id = b.id;
            try {
              final items = await Navigator.push<List<Shot>>(
                ctx,
                MaterialPageRoute(builder: (_) => const Album(single: true)),
              );
              if (!ctx.mounted || items == null || items.isEmpty || b.id != id)
                return;
              final data = await cropAvatar(ctx, items.first);
              if (data != null && b.id == id)
                await s.change(id, (next) {
                  next.prefs['avatar'] = data;
                  next.configure();
                });
            } catch (_) {
              if (ctx.mounted)
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('头像未保存，请检查照片权限或重新选择')),
                );
            }
          },
        ),
        if (b.prefs['avatar'] != null)
          ListTile(
            title: Text('恢复默认头像'),
            onTap: () => s.change(b.id, (next) {
              next.prefs['avatar'] = '';
              next.configure();
            }),
          ),
        ListTile(
          leading: Icon(Icons.person_outline),
          title: Text('昵称'),
          subtitle: Text(b.nickname),
          onTap: () {
            final owner = b.id;
            var name = b.nickname;
            editor(
              ctx,
              '修改昵称',
              (_) => [input('昵称', (v) => name = v, value: name, max: 40)],
              () => s.change(owner, (next) {
                if (name.trim().isEmpty || name.runes.length > 40)
                  throw ApiFailure('昵称请填写 1 至 40 个字符', 0);
                next.prefs['nickname'] = name.trim();
                next.configure();
              }),
            );
          },
        ),
        ListTile(
          leading: Icon(b.cloud ? Icons.cloud_outlined : Icons.phone_android),
          title: Text(b.cloud ? '云账号' : '本地账号'),
          subtitle: Text(b.name),
        ),
      ]),
    ],
  );
  void switchAccount() => section(
    '切换账号',
    (ctx) => [
      settingsGroup([
        for (final a in s.accounts.values)
          ListTile(
            leading: Icon(a.cloud ? Icons.cloud_outlined : Icons.phone_android),
            title: Text(a.nickname),
            subtitle: Text(a.name),
            trailing: a.id == b.id ? Icon(Icons.check_circle) : null,
            onTap: () async {
              await s.select(a.id);
              if (mounted) reset();
            },
          ),
      ]),
      settingsGroup([
        link('创建本地账号', Icons.add, () => finishAccount(createLocal(ctx, s))),
        link('登录云账号', Icons.login, () => finishAccount(login(ctx, s))),
        link(
          '注册云账号',
          Icons.person_add_outlined,
          () => finishAccount(registerCloud(ctx, s, upgrade: false)),
        ),
      ]),
    ],
  );
  void security() => section(
    '云账号与安全',
    (context) => [
      if (!b.cloud) ...[
        panel(Text('登录后可跨设备记账。升级会同步当前账本，注册或登录其他账号会保留本地账本。')),
        settingsGroup([
          if (b.canUpgrade)
            link(
              '升级云账号',
              Icons.cloud_upload_outlined,
              () => finishAccount(registerCloud(context, s, upgrade: true)),
            ),
          link('登录云账号', Icons.login, () => finishAccount(login(context, s))),
          link(
            '注册云账号',
            Icons.person_add_outlined,
            () => finishAccount(registerCloud(context, s, upgrade: false)),
          ),
          link('找回密码', Icons.lock_reset, () => resetPassword(context)),
        ]),
      ] else
        settingsGroup([
          SwitchListTile(
            secondary: Icon(Icons.cloud_sync_outlined),
            title: Text('云同步'),
            value: !s.paused,
            onChanged: (v) async {
              final owner = b.id;
              final ok = v
                  ? await editor(
                      context,
                      '恢复云同步？',
                      (_) => [Text('本机数据将上传，与云端改动按最后修改时间同步。')],
                      () => s.storageAction(owner, resume: true),
                      label: '恢复同步',
                    )
                  : await clearBook(context, s, pause: true);
              if (ok && mounted) reset();
            },
          ),
          if (b.cloud && !s.paused)
            ListTile(
              leading: Icon(Icons.phone_android),
              title: Text('降级为本地账号'),
              onTap: () async {
                if (await downgrade(context, s) && mounted) reset();
              },
            ),
          if (b.cloud)
            ListTile(
              leading: Icon(Icons.mail_outline),
              title: Text('更换绑定邮箱'),
              onTap: () => changeEmail(context, s),
            ),
          if (b.cloud)
            ListTile(
              leading: Icon(Icons.lock_outline),
              title: Text('修改云账号密码'),
              onTap: () => resetPassword(context),
            ),
        ]),
    ],
  );
  void appearance() => section(
    '主题与外观',
    (ctx) => [
      settingsGroup([
        for (final item in themes.entries)
          ListTile(
            leading: CircleAvatar(
              radius: 14,
              backgroundColor: Color(item.value.$2),
              child: item.key == 'system'
                  ? Icon(
                      Icons.contrast,
                      color: Theme.of(context).colorScheme.surface,
                      size: 18,
                    )
                  : null,
            ),
            title: Text(item.value.$1),
            trailing: item.key == b.theme ? Icon(Icons.check_circle) : null,
            onTap: () => s.change(b.id, (next) {
              next.prefs['theme'] = item.key;
              next.configure();
            }),
          ),
      ]),
    ],
  );
  void advanced() => section(
    '高级设置',
    (ctx) => [
      if (!b.cloud) panel(Text('登录云账号后，可授权其他工具管理账本。')),
      if (b.cloud)
        settingsGroup([
          link('账本操作 API', Icons.key_outlined, () {
            final owner = b.id;
            Navigator.push<void>(
              ctx,
              MaterialPageRoute(builder: (_) => AccessKeyDialog(s, owner)),
            );
          }),
          if (s.admin)
            link('管理控制台', Icons.dashboard_outlined, () => admin(ctx, s)),
          if (s.admin)
            link('AI 服务管理', Icons.auto_awesome, () => aiAdmin(ctx, s)),
        ]),
    ],
  );
  Future<void> logout() async {
    final owner = b.id;
    if (!await editor(
          context,
          '退出登录？',
          (_) => [Text('退出「${b.nickname}」后，云端账本会保留。')],
          () async {},
          label: '下一步',
        ) ||
        !mounted)
      return;
    if (await editor(
          context,
          '确认退出登录？',
          (_) => [Text('将清除该账号在本机的账本缓存、识别资料和个人密钥。再次登录可恢复已同步的账单。')],
          () => s.signOut(owner),
          label: '退出登录',
        ) &&
        mounted)
      reset();
  }

  Widget mine() => ListView(
    key: PageStorageKey('mine-${b.id}'),
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
    children: [
      settingsGroup([
        ListTile(
          contentPadding: const EdgeInsets.all(18),
          leading: portrait(b),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  b.nickname,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
              ),
              SizedBox(width: 6),
              Icon(
                b.cloud ? Icons.cloud_outlined : Icons.phone_android,
                size: 16,
                color: Colors.blueGrey,
                semanticLabel: b.cloud ? '云账号' : '仅本机',
              ),
            ],
          ),
          subtitle: Text('个人信息'),
          onTap: personal,
        ),
      ]),
      settingsGroup([
        link('切换账号', Icons.switch_account_outlined, switchAccount),
        link('云账号与安全', Icons.shield_outlined, security),
      ]),
      settingsGroup([
        link('主题与外观', Icons.palette_outlined, appearance),
        link(
          'AI 设置',
          Icons.auto_awesome,
          () => section(
            'AI 设置',
            (context) => [
              settingsGroup([
                ListTile(
                  title: Text('个人 AI 设置'),
                  leading: Icon(Icons.auto_awesome),
                  onTap: () => aiSettings(context, s),
                ),
                ListTile(
                  leading: Icon(Icons.history),
                  title: Text('AI 记账历史'),
                  onTap: () => aiHistory(context, s),
                ),
                ListTile(
                  leading: Icon(Icons.shield_outlined),
                  title: Text('撤销 AI 识别授权'),
                  onTap: () async {
                    await s.secrets.delete(key: 'consent.${b.id}');
                    if (mounted)
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        const SnackBar(content: Text('已撤销，下次识别前会再次询问')),
                      );
                  },
                ),
                ListTile(
                  leading: Icon(Icons.cloud_off_outlined),
                  title: Text('清除云端识别资料'),
                  onTap: () {
                    final current = b;
                    editor(
                      context,
                      '清除云端识别资料？',
                      (_) => [Text('立即删除当前账号尚未过期的云端图片、文字和解析结果，保留账单和调用额度记录。')],
                      () async {
                        await gateway(s, current, 'clear', {});
                      },
                      label: '确认清除',
                    );
                  },
                ),
                ListTile(
                  leading: Icon(Icons.delete_sweep_outlined),
                  title: Text('清除本机识别资料'),
                  onTap: () async {
                    if (!await editor(
                          context,
                          '清空本机识别资料？',
                          (_) => [Text('将清除「${b.name}」的本机识别资料。')],
                          () async {},
                          label: '下一步',
                        ) ||
                        !mounted)
                      return;
                    if (!context.mounted) return;
                    final owner = b.id;
                    editor(
                      context,
                      '清除识别资料',
                      (_) => [Text('本机当前账号所有识别原图副本、原文和解析结果将被清除。保留正式账单和轮次编号。')],
                      () => s.cleanRounds(clearOwner: owner),
                      label: '确认清除',
                    );
                  },
                ),
              ]),
            ],
          ),
        ),
        link(
          '数据管理',
          Icons.folder_outlined,
          () => section(
            '数据管理',
            (ctx) => [
              settingsGroup([
                link(
                  '清除账号数据',
                  Icons.delete_outline,
                  () => finishAccount(clearBook(ctx, s)),
                ),
              ]),
              panel(Text('本地账本只保存在这台手机，清除本机数据前请先备份。')),
            ],
          ),
        ),
        link('高级设置', Icons.tune, advanced),
        link(
          '关于与隐私',
          Icons.privacy_tip_outlined,
          () => privacyPage(context, s),
        ),
      ]),
      settingsGroup([
        ListenableBuilder(
          listenable: upgrade,
          builder: (ctx, _) {
            final task = upgrade.task;
            if (task == null)
              return ListTile(
                leading: Icon(Icons.system_update_rounded),
                title: Text('检查更新'),
                trailing: Icon(Icons.chevron_right),
                onTap: () => upgrade.check(ctx, s, manual: true),
              );
            return ListenableBuilder(
              listenable: task,
              builder: (_, _) => ListTile(
                leading: Icon(Icons.system_update_rounded),
                title: Text('版本更新 · ${task.version}'),
                trailing: Icon(Icons.chevron_right),
                subtitle: Text('${task.status}  /  ${packageSize(task.size)}'),
                onTap: () => upgrade.open(ctx),
              ),
            );
          },
        ),
      ]),

      if (b.cloud)
        TextButton(
          onPressed: logout,
          child: Text('退出登录', style: TextStyle(color: Colors.red)),
        ),
    ],
  );
  Widget retiredPage() {
    final owner = b.id;
    return Scaffold(
      appBar: AppBar(title: Text('原云账号已降级')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('「${b.name}」已停止同步。本机尚有 ${b.activeCount} 笔账单，可能包含未同步的改动。'),
            ListTile(
              title: Text('切换账号'),
              onTap: () async {
                await showDialog<void>(
                  context: context,
                  builder: (c) => SimpleDialog(
                    title: Text('切换账号'),
                    children: [
                      for (final a in s.accounts.values)
                        if (a.id != owner)
                          SimpleDialogOption(
                            onPressed: () async {
                              Navigator.pop(c);
                              await s.select(a.id);
                              if (mounted) reset();
                            },
                            child: Text(a.name),
                          ),
                      SimpleDialogOption(
                        onPressed: () async {
                          Navigator.pop(c);
                          if (await login(context, s) && mounted) reset();
                        },
                        child: Text('登录云账号'),
                      ),
                      if (s.hasSlot)
                        SimpleDialogOption(
                          onPressed: () async {
                            Navigator.pop(c);
                            if (await createLocal(context, s) && mounted)
                              reset();
                          },
                          child: Text('创建本地账号'),
                        ),
                    ],
                  ),
                );
              },
            ),
            ListTile(
              title: Text('保存为本机账号'),
              subtitle: s.hasSlot ? null : Text('已满 3 个本机账号'),
              onTap: !s.hasSlot
                  ? null
                  : () async {
                      if (await editor(
                            context,
                            '保存为本机账号',
                            (_) => [Text('用本机现有数据建立独立账本。')],
                            () => s.resolveRetired(owner),
                          ) &&
                          mounted)
                        reset();
                    },
            ),
            ListTile(
              title: Text('清除本机数据'),
              onTap: () async {
                if (!await editor(
                      context,
                      '清除已降级账号的本机数据？',
                      (_) => [Text('删除「${b.name}」的本机副本。')],
                      () async {},
                      label: '下一步',
                    ) ||
                    !mounted)
                  return;
                if (await editor(
                      context,
                      '确认清除本机数据？',
                      (_) => [
                        Text('仅删除「${b.name}」在本机的全部账单、分类、识别资料及未同步改动，无法恢复。'),
                      ],
                      () => s.resolveRetired(owner, clear: true),
                      label: '永久清除',
                    ) &&
                    mounted)
                  reset();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (ctx, _) => s.retired
        ? retiredPage()
        : Scaffold(
            appBar: AppBar(
              title: Text(
                ['小蓝记账', '收支统计', '账单分类', '我的'][tab],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                if (tab == 0 && refreshed)
                  Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: Color(0x8872959e),
                    semanticLabel: '刷新成功',
                  ),
                if (tab == 2)
                  TextButton.icon(
                    onPressed: openRules,
                    icon: Icon(Icons.rule_rounded, size: 19),
                    label: Text('关键词匹配'),
                  ),
                if (tab == 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: FilledButton.tonalIcon(
                      onPressed: () => entryForm(context, s, null),
                      icon: Icon(Icons.add),
                      label: Text('记一笔'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Theme.of(
                          context,
                        ).colorScheme.primaryContainer,
                        foregroundColor: ink,
                      ),
                    ),
                  ),
              ],
            ),
            body: !s.seen
                ? const SizedBox.shrink()
                : SafeArea(
                    child: PageView.builder(
                      controller: pages,
                      itemCount: 4,
                      onPageChanged: (v) => setState(() => tab = v),
                      itemBuilder: (_, i) =>
                          [ledger, stats, categories, mine][i](),
                    ),
                  ),
            floatingActionButton: s.seen && tab == 0
                ? FloatingActionButton.extended(
                    elevation: 2,
                    backgroundColor: Color.lerp(
                      Theme.of(context).colorScheme.primaryContainer,
                      Theme.of(context).colorScheme.primary,
                      .16,
                    )!,
                    foregroundColor: ink,
                    onPressed: () => aiForm(context, s),
                    icon: Icon(Icons.auto_awesome),
                    label: Text(
                      'AI 记账',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  )
                : null,
            bottomNavigationBar: NavigationBar(
              selectedIndex: tab,
              onDestinationSelected: go,
              destinations: [
                NavigationDestination(
                  icon: Icon(Icons.book_outlined),
                  label: '账本',
                ),
                NavigationDestination(icon: Icon(Icons.bar_chart), label: '统计'),
                NavigationDestination(
                  icon: Icon(Icons.grid_view_outlined),
                  label: '分类',
                ),
                NavigationDestination(
                  icon: Icon(Icons.person_outline),
                  label: '我的',
                ),
              ],
            ),
          ),
  );
}

class RuleGuide extends StatelessWidget {
  const RuleGuide({super.key});
  @override
  Widget build(BuildContext context) {
    const steps = [
      ('添加关键词', '把同类词写在一条规则里，用英文逗号分开。每条最多 300 个。', '早餐,咖啡,面包', '餐饮', '🍜'),
      ('匹配备注', '备注里只要出现其中一个词，就能归入这个分类。', '早上买了面包  ¥8', '餐饮', '🥐'),
      ('调整顺序', '一笔账单同时命中两条规则时，排在前面的先用。可在右侧菜单调整顺序。', '① 咖啡   ② 早餐', '饮品', '☕'),
      (
        '手动选择优先',
        '手动选好的分类优先。没有指定时先看关键词，再参考 AI 的建议。',
        'AI 购物 → 关键词餐饮',
        '手选礼物',
        '🎁',
      ),
      ('历史账单也会更新', '保存规则后，当前账号的历史账单也会重新匹配，手动选择保持不变。', '上月地铁  ¥3', '交通', '🚇'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('规则说明')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final (i, v) in steps.indexed)
            Card(
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${i + 1}. ${v.$1}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(v.$2),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(child: Text(v.$3)),
                        const Icon(Icons.arrow_forward_rounded),
                        const SizedBox(width: 6),
                        CategoryMark(v.$4, mark: v.$5),
                        const SizedBox(width: 6),
                        Text(v.$4),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
