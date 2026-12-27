import 'package:material_ui/material_ui.dart';
import 'book.dart';

const dayOptions = [
  '今天',
  '昨天',
  '本周',
  '本月',
  '上月',
  '本年',
  '近30天',
  '近3个月',
  '近6个月',
  '全部时间',
  '单日',
  '自定义区间',
];
const orders = ['时间从新到旧', '时间从旧到新', '金额从高到低', '金额从低到高'];
String dateLabel(DateTime d) => timestamp(d).substring(0, 10);
DateTimeRange? preset(String name, DateTime now) {
  final today = DateUtils.dateOnly(now);
  final y = today.year, m = today.month;
  DateTimeRange span(DateTime start, DateTime end) =>
      DateTimeRange(start: start, end: end);
  final yesterday = DateTime(y, m, today.day - 1);
  if (name.endsWith('个月')) {
    final delta = name == '近3个月' ? 3 : 6;
    final last = DateTime(y, m - delta + 1, 0).day;
    return span(DateTime(y, m - delta, today.day.clamp(1, last) + 1), today);
  }
  if (name.startsWith('近'))
    return span(
      DateTime(
        y,
        m,
        today.day - int.parse(name.substring(1, name.length - 1)) + 1,
      ),
      today,
    );
  return switch (name) {
    '今天' => span(today, today),
    '昨天' => span(yesterday, yesterday),
    '本周' => span(
      DateTime(y, m, today.day - today.weekday + 1),
      DateTime(y, m, today.day + 7 - today.weekday),
    ),
    '本月' => span(DateTime(y, m), DateTime(y, m + 1, 0)),
    '上月' => span(DateTime(y, m - 1), DateTime(y, m, 0)),
    '本年' => span(DateTime(y), DateTime(y, 12, 31)),
    _ => null,
  };
}

String periodLabel(DateTimeRange? range) {
  if (range == null) return '全部时间';
  final a = range.start, b = range.end;
  if (a == b) return dateLabel(a);
  if (a.day == 1 && b == DateTime(a.year, a.month + 1, 0))
    return '${a.year} 年 ${a.month} 月';
  if (a == DateTime(a.year) && b == DateTime(a.year, 12, 31))
    return '${a.year} 年';
  return '${dateLabel(a)} 至 ${dateLabel(b)}';
}

int compareEntries(Json a, Json b, int order) {
  if (order >= 2) {
    final byAmount = (a['cents'] as int).compareTo(b['cents']);
    if (byAmount != 0) return order == 2 ? -byAmount : byAmount;
  }
  final x = a['time'] as String?, y = b['time'] as String?;
  if (x == null || y == null)
    return x == y
        ? 0
        : x == null
        ? 1
        : -1;
  return order == 1 ? x.compareTo(y) : y.compareTo(x);
}

Future<DateTimeRange?> pickPeriod(
  BuildContext context,
  String name,
  DateTimeRange? range,
) async {
  final first = DateTime(1900), last = DateTime(2200, 12, 31);
  if (name == '单日') {
    final day = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDate: range?.start ?? DateTime.now(),
      helpText: '单日筛选',
    );
    return day == null ? null : DateTimeRange(start: day, end: day);
  }
  if (name == '自定义区间') {
    return showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: range,
      helpText: '自定义时间范围',
      saveText: '应用',
    );
  }
  return preset(name, DateTime.now());
}

const marks = [
  '🍜',
  '🥐',
  '☕',
  '🧋',
  '🍎',
  '🍰',
  '🥗',
  '🍺',
  '🚇',
  '🚌',
  '🚕',
  '🚗',
  '⛽',
  '🚲',
  '✈️',
  '🏨',
  '🧳',
  '🏠',
  '💡',
  '📱',
  '🛍️',
  '👗',
  '💄',
  '💻',
  '📚',
  '🎓',
  '🏥',
  '💊',
  '🐾',
  '🎮',
  '🎬',
  '🎧',
  '🏃',
  '🏀',
  '🎁',
  '💐',
  '💰',
  '💳',
  '🧾',
  '🏷️',
];
String suggestMark(String name) {
  const groups = {
    '餐|饭|吃|面': '🍜',
    '茶': '🧋',
    '咖啡': '☕',
    '宠物|狗|猫': '🐾',
    '旅游|旅行|飞机': '✈️',
    '交通|地铁': '🚇',
    '车': '🚗',
    '房|住': '🏠',
    '衣|服饰': '👗',
    '购物|超市': '🛍️',
    '医疗|医院': '🏥',
    '娱乐': '🎮',
    '电影': '🎬',
    '书|学习': '📚',
    '收入|工资': '💰',
    '礼': '🎁',
    '运动': '🏃',
    '生活|日用': '🧾',
    '其他': '🏷️',
    '零食': '🍰',
    '公交': '🚌',
    '礼物': '🎁',
  };
  for (final item in groups.entries) {
    if (RegExp(item.key).hasMatch(name)) return item.value;
  }
  return '🏷️';
}

Future<String?> pickMark(BuildContext context) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  backgroundColor: Colors.white,
  builder: (ctx) => SafeArea(
    child: GridView.count(
      shrinkWrap: true,
      crossAxisCount: 6,
      padding: const EdgeInsets.all(14),
      children: [
        for (final mark in marks)
          IconButton(
            onPressed: () => Navigator.pop(ctx, mark),
            icon: Text(mark, style: const TextStyle(fontSize: 23)),
          ),
      ],
    ),
  ),
);

class CategoryMark extends StatelessWidget {
  final String label;
  final String? mark;
  const CategoryMark(this.label, {super.key, this.mark});
  @override
  Widget build(BuildContext context) {
    if (mark != null)
      return CircleAvatar(
        radius: 20,
        backgroundColor: const Color(0xffe6f6ff),
        child: FittedBox(
          child: Text(mark!, style: const TextStyle(fontSize: 21)),
        ),
      );
    final (icon, color) = switch (label) {
      '吃饭' ||
      '早餐' ||
      '午餐' ||
      '餐饮' ||
      '零食' => (Icons.restaurant_rounded, 0xffc56522),
      '奶茶' => (Icons.local_cafe_outlined, 0xffb26f47),
      '交通' ||
      '公交' ||
      '地铁' ||
      '火车交通' => (Icons.directions_transit_rounded, 0xff147dca),
      '购物' ||
      '生活' ||
      '生活家用' ||
      '衣服' => (Icons.shopping_bag_outlined, 0xff8964ba),
      '房租' || '住房' || '酒店' => (Icons.home_outlined, 0xff258ca0),
      '工资' ||
      '其他收入' ||
      '退款' => (Icons.account_balance_wallet_outlined, 0xff008671),
      '医疗' || '健康' => (Icons.medical_services_outlined, 0xffc05e75),
      '娱乐' || '游戏娱乐' => (Icons.sports_esports_outlined, 0xff805ac3),
      '书' || '编程' => (Icons.menu_book_outlined, 0xff2e78bb),
      _ => (Icons.sell_outlined, 0xff497f9f),
    };
    return CircleAvatar(
      radius: 20,
      backgroundColor: Color(color).withValues(alpha: 0.10),
      child: Icon(icon, color: Color(color), size: 21),
    );
  }
}

class BillTime extends StatelessWidget {
  final String value;
  final ValueChanged<String> change;
  final bool clear;
  const BillTime(this.value, this.change, {super.key, this.clear = true});
  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(value) ?? DateTime.now();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.centerLeft,
              ),
              icon: const Icon(Icons.schedule, size: 18),
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value.isEmpty ? '选择交易时间' : value,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              onPressed: () async {
                final day = await showDatePicker(
                  context: context,
                  initialDate: date,
                  firstDate: DateTime(1900),
                  lastDate: DateTime(2200, 12, 31),
                  helpText: '交易日期',
                );
                if (day == null || !context.mounted) return;
                final parts = [date.hour, date.minute, date.second];
                final controllers = [
                  for (final v in parts)
                    FixedExtentScrollController(initialItem: v),
                ];
                final yes = await showModalBottomSheet<bool>(
                  context: context,
                  showDragHandle: true,
                  builder: (ctx) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          title: Text(dateLabel(day)),
                          trailing: TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('确定'),
                          ),
                        ),
                        Row(
                          children: [
                            for (final c in ['时', '分', '秒'])
                              Expanded(child: Center(child: Text(c))),
                          ],
                        ),
                        SizedBox(
                          height: 196,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Container(
                                height: 42,
                                color: Theme.of(
                                  ctx,
                                ).colorScheme.primaryContainer,
                              ),
                              Row(
                                children: [
                                  for (int i = 0; i < 3; i++)
                                    Expanded(
                                      child: ListWheelScrollView.useDelegate(
                                        controller: controllers[i],
                                        itemExtent: 42,
                                        physics:
                                            const FixedExtentScrollPhysics(),
                                        onSelectedItemChanged: (v) =>
                                            parts[i] = v,
                                        childDelegate:
                                            ListWheelChildBuilderDelegate(
                                              childCount: i == 0 ? 24 : 60,
                                              builder: (_, v) => Center(
                                                child: Text(
                                                  pad(v),
                                                  style: const TextStyle(
                                                    fontSize: 20,
                                                  ),
                                                ),
                                              ),
                                            ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
                for (final c in controllers) {
                  c.dispose();
                }
                if (yes == true && context.mounted)
                  change(
                    timestamp(
                      DateTime(
                        day.year,
                        day.month,
                        day.day,
                        parts[0],
                        parts[1],
                        parts[2],
                      ),
                    ),
                  );
              },
            ),
          ),
          IconButton(
            tooltip: '现在',
            onPressed: () => change(timestamp(DateTime.now())),
            icon: const Icon(Icons.update_rounded, size: 20),
          ),
          if (clear)
            IconButton(
              tooltip: '清空时间',
              onPressed: () => change(''),
              icon: const Icon(Icons.close, size: 18),
            ),
        ],
      ),
    );
  }
}
