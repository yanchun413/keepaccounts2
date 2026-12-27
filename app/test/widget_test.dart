import 'package:flutter_test/flutter_test.dart';
import 'package:xiaolan/book.dart';

void main() {
  test('逗号分组忽略空词，保持匹配顺序', () {
    expect(ruleWords(' 早餐 , ,咖啡，面包,'), ['早餐', '咖啡', '面包']);
  });
  test('金额精确到分，不使用浮点数', () {
    expect(amount('10.01'), 1001);
    expect(amount('0.001'), isNull);
    expect(amount('0.10'), 10);
    expect(money(-1), '-0.01');
  });
  test('关键词重排重算全部账单，包括手动指定，其他账号不变', () {
    final b = Book.create('甲'), other = Book.create('乙');
    for (final manual in [null, '工资']) {
      b.save({
        'kind': '支出',
        'cents': 10,
        'time': null,
        'manual': manual,
        'ai': '娱乐',
        'textRound': uid(),
        'note': '咖啡店早餐',
      });
    }
    final rules = [
      {'word': '面包,咖啡,牛奶', 'category': '餐饮', 'enabled': true},
      {'word': '早餐', 'category': '其他', 'enabled': true},
    ];
    b.configure(ordered: rules);
    expect(b.entries.map((r) => r['keyword']), everyElement('餐饮'));
    b.configure(ordered: rules.reversed.toList());
    expect(b.entries.map((r) => r['keyword']), everyElement('其他'));
    expect(b.entries.map(Book.category), unorderedEquals(['工资', '其他']));
    b.configure(ordered: []);
    expect(b.entries.map(Book.category), unorderedEquals(['工资', '娱乐']));
    expect(other.rules, isEmpty);
  });
  test('未定义时间与不计收支不影响合计', () {
    final b = Book.create('甲');
    for (final key in kinds) {
      for (final t in [null, '2026-12-24 00:00:00']) {
        b.save({'kind': key, 'note': '', 'time': t, 'cents': 222});
      }
    }
    expect(Book.sum(b.entries, '支出'), 222);
    expect(Book.sum(b.entries, '收入'), 222);
  });
  test('同一笔离线更新不会被迟到的确认覆盖', () {
    final b = Book.create('甲', cloud: uid());
    b.save({'kind': '收入', 'cents': 100, 'time': null, 'note': '一'});
    final sent = b.batch();
    final id = b.entries.first['id'];
    b.save({'id': id, 'note': '二'});
    b.accept(sent, {
      'id': b.id,
      'cursor': 1,
      'entries': sent['entries'],
      'prefs': b.prefs,
    });
    expect(b.dirty, isTrue);
    expect(b.entries.first['note'], '二');
    expect(() => b.accept(sent, {'id': 'other'}), throwsStateError);
    expect((sent['entries'] as List).first.containsKey('keyword'), isFalse);
  });
}
