import 'dart:convert';
import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;
const defaults = ['餐饮', '交通', '购物', '住房', '生活', '医疗', '娱乐', '工资', '其他'];
const kinds = ['支出', '收入', '不计收支'];
String uid() => const Uuid().v4();
String pad(int v) => v.toString().padLeft(2, '0');
String timestamp(DateTime d) =>
    '${d.year}-${pad(d.month)}-${pad(d.day)} ${pad(d.hour)}:${pad(d.minute)}:${pad(d.second)}';
String money(int n) =>
    '${n < 0 ? '-' : ''}${n.abs() ~/ 100}.${pad(n.abs() % 100)}';
int? amount(String text) {
  if (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(text)) return null;
  final v = text.split('.');
  return int.parse(v.first) * 100 +
      (v.length == 1 ? 0 : int.parse(v[1].padRight(2, '0')));
}

bool later(Json a, Json? b) =>
    b == null ||
    a['stamp'] > b['stamp'] ||
    (a['stamp'] == b['stamp'] && (a['op'] as String).compareTo(b['op']) > 0);

List<String> ruleWords(String raw) => raw
    .replaceAll('，', ',')
    .split(',')
    .map((w) => w.trim())
    .where((w) => w.isNotEmpty)
    .toList();

class Book {
  List<Json> get aiRules => [
    for (final r in rules)
      if (r['enabled'])
        for (final word in ruleWords(r['word'])) {...r, 'word': word},
  ];
  final _parsed = <String, List<String>>{};

  final Json data;
  Book(this.data);
  factory Book.create(String name, {String? cloud}) => Book({
    'id': cloud ?? uid(),
    'name': name,
    'cloud': cloud != null,
    'cursor': 0,
    'rows': <String, dynamic>{},
    'pending': <String, dynamic>{},
    'prefs': {
      'categories': [...defaults],
      'rules': <Json>[],
      'op': '00000000-0000-0000-0000-000000000000',
      'stamp': 0,
    },
    'prefsPending': false,
  });
  Book copy() => Book(jsonDecode(jsonEncode(data)));
  String get id => data['id'];
  String get name => data['name'];
  bool get cloud => data['cloud'];
  int get activeCount => rows.values.where((r) => r['deleted'] != true).length;
  bool get canUpgrade => !cloud && activeCount > 0;

  // Work on a copy until the server has acknowledged every live record.
  Book prepareUpgrade(String accountId, String username) {
    if (!canUpgrade) throw StateError('需要至少一笔本地账单');
    final next = copy();
    next.data.addAll({
      'cloud': true,
      'id': accountId,
      'name': username,
      'cursor': 0,
    });
    next.rows.removeWhere((_, r) => r['deleted'] == true);
    next.pending.clear();
    for (final item in next.rows.entries) {
      next.pending[item.key] = item.value['op'];
    }
    next.configure();
    return next;
  }

  String get nickname {
    if (prefs['nickname'] != null) return prefs['nickname'];
    final n = id.codeUnits.fold<int>(0, (v, c) => (v * 31 + c) % 1000000);
    return '${['晴空', '薄荷', '星光', '海风', '暖阳', '月光'][n % 6]}${['海豚', '小熊', '白鲸', '小鹿', '松鼠'][(n ~/ 6) % 5]}${(n ~/ 30) % 1000}';
  }

  String get theme => prefs['theme'] ?? 'sky';
  void rename(String old, String label, String icon) {
    final labels = categories;
    final i = labels.indexOf(old);
    if (i < 0 ||
        label.isEmpty ||
        label == '未分类' ||
        (old != label && labels.contains(label)))
      throw ArgumentError('名称为空或已被使用');
    labels[i] = label;
    final updated = rules;
    if (old != label) {
      for (final rule in updated) {
        if (rule['category'] == old) rule['category'] = label;
      }
      for (final row in rows.values.cast<Json>().toList()) {
        if (row['deleted'] == true) continue;
        if (row['manual'] == old || row['ai'] == old)
          save({
            'id': row['id'],
            if (row['manual'] == old) 'manual': label,
            if (row['ai'] == old) 'ai': label,
          });
      }
    }
    configure(
      labels: labels,
      ordered: updated,
      marks: icons
        ..remove(old)
        ..[label] = icon,
    );
  }

  Json get prefs => data['prefs'];
  List<String> get categories => List<String>.from(prefs['categories']);
  List<Json> get rules => List<Json>.from(prefs['rules']);
  Json get rows => data['rows'];
  Json get pending => data['pending'];
  bool get dirty => pending.isNotEmpty || data['prefsPending'];
  List<Json> get entries =>
      rows.values.cast<Json>().where((r) => r['deleted'] != true).toList()
        ..sort(
          (a, b) => ((b['time'] ?? '') as String).compareTo(a['time'] ?? ''),
        );
  static String category(Json row) =>
      row['manual'] ?? row['keyword'] ?? row['ai'] ?? '未分类';
  void classify(Json row) {
    final text = (row['note'] as String).toLowerCase();
    row['keyword'] = null;
    for (final r in rules) {
      if (r['enabled'] &&
          _parsed
              .putIfAbsent(
                r['word'],
                () => ruleWords(r['word']).map((w) => w.toLowerCase()).toList(),
              )
              .any(text.contains)) {
        row['keyword'] = r['category'];
        break;
      }
    }
  }

  Json version(Json? prev) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final before = (prev?['stamp'] ?? 0) as int;
    return {'stamp': now > before ? now : before + 1, 'op': uid()};
  }

  void save(Json changes) {
    final key = changes['id'] ?? uid();
    final old = rows[key] as Json?;
    final row = <String, dynamic>{
      ...?old,
      ...changes,
      'id': key,
      ...version(old),
    };
    classify(row);
    rows[key] = row;
    pending[key] = row['op'];
  }

  Map<String, String> get icons =>
      Map<String, String>.from(prefs['icons'] ?? {});
  void configure({
    List<String>? labels,
    List<Json>? ordered,
    Map<String, String>? marks,
  }) {
    data['prefs'] = {
      ...prefs,
      ...version(prefs),
      'categories': labels ?? categories,
      if (marks != null) 'icons': marks,
      'rules': ordered ?? rules,
    };
    data['prefsPending'] = true;
    for (final row in rows.values) {
      classify(row);
    }
  }

  Json batch() => {
    'grouped': true,
    'profileVersion': true,
    'cursor': data['cursor'],
    'prefs': data['prefsPending'] ? prefs : null,
    'entries': [
      for (final key in pending.keys.take(500))
        {...(rows[key] as Json)}..remove('keyword'),
    ],
  };
  void accept(Json sent, Json reply) {
    if (reply['id'] != id) throw StateError('账号已切换');
    if (reply['reset'] == true) {
      rows.clear();
      pending.clear();
      data['prefs'] = reply['prefs'];
      data['prefsPending'] = false;
    }
    if (later(reply['prefs'], prefs) || reply['prefs']['op'] == prefs['op'])
      data['prefs'] = reply['prefs'];
    if (reply['prefs']['op'] == prefs['op']) data['prefsPending'] = false;
    for (final row in reply['entries']) {
      if (later(row, rows[row['id']])) rows[row['id']] = row;
    }
    for (final row in sent['entries']) {
      if (pending[row['id']] == row['op']) pending.remove(row['id']);
    }
    data['cursor'] = reply['cursor'];
    for (final row in rows.values) {
      classify(row);
    }
  }

  static int sum(Iterable<Json> rows, String type) => rows
      .where((r) => r['time'] != null && r['kind'] == type)
      .fold<int>(0, (s, r) => s + (r['cents'] as int));
}
