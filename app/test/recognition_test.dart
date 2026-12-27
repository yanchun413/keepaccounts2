import 'package:flutter_test/flutter_test.dart';
import 'package:xiaolan/book.dart';
import 'package:xiaolan/recognition.dart';

void main() {
  test('仅多图识别提示核对重复交易', () {
    expect(screenshotHint(0), isEmpty);
    expect(screenshotHint(1), isEmpty);
    expect(screenshotHint(2), contains('不得仅凭金额相同合并'));
    expect(screenshotHint(50), contains('无法确认时分别保留'));
  });
  final sample = {
    'note': '早餐',
    'amount': '5.82',
    'kind': '支出',
    'category': '生活',
    'time': '2026-12-24 09:00:00',
  };
  test('同秒同金额去重，未知秒数不去重，两个轮次不串用', () {
    final book = Book.create('小蓝');
    final missing = {...sample, 'time': '2026-12-24 09:00'};
    final first = uid();
    final rows = candidates(
      book,
      [sample, sample, missing, missing],
      first,
      true,
    );
    expect(rows.length, 3);
    expect(rows.last['time'], null);
    expect(rows.first['imageRound'], first);
    book.save(rows.first);
    final second = uid();
    final next = candidates(
      book,
      [
        sample,
        {...sample, 'amount': '8.20'},
      ],
      second,
      false,
    );
    expect(next.length, 1);
    expect(next.first['textRound'], second);
    expect(next.first['imageRound'], null);
  });
  test('只查AI时保留与手动账单相同的记录，关键词覆盖建议分类', () {
    final b = Book.create('test');
    b.save({'time': sample['time'], 'cents': 582, 'kind': '支出', 'note': '早餐'});
    expect(candidates(b, [sample], uid(), false), isEmpty);
    b.prefs['checkAll'] = false;
    b.configure(
      ordered: [
        {'category': '餐饮', 'word': '早餐', 'enabled': true},
      ],
    );
    final row = candidates(b, [sample], uid(), false).single;
    expect(Book.category(row), '餐饮');
    expect(row['ai'], '生活');
  });
  test('核对账单默认不允许新增分类，开启后才创建', () {
    final raw = {
      'note': '淘宝消费',
      'amount': '16.90',
      'kind': '支出',
      'category': '网购',
      'time': '2026-12-27 14:25:00',
    };
    final b = Book.create('test');
    final row = candidates(b, [raw], uid(), true).single;
    expect(row['ai'], '网购');
    expect(reviewCategory(row, b, false), '未分类');
    expect(reviewCategory(row, b, true), '网购');
    applyReviewed(b, [row], false, {});
    expect(b.categories.contains('网购'), isFalse);
    expect(b.entries.single['ai'], isNull);
    expect(Book.category(b.entries.single), '未分类');

    final b2 = Book.create('test2');
    final row2 = candidates(b2, [raw], uid(), true).single;
    applyReviewed(b2, [row2], true, {'网购': '🛍️'});
    expect(b2.categories.contains('网购'), isTrue);
    expect(b2.icons['网购'], '🛍️');
    expect(Book.category(b2.entries.single), '网购');
  });
  test('核对账单手动改分类后不创建多余的新分类', () {
    final raw = {
      'note': '淘宝消费',
      'amount': '16.90',
      'kind': '支出',
      'category': '网购',
      'time': '2026-12-27 14:25:00',
    };
    final b = Book.create('test');
    final row = candidates(b, [raw], uid(), true).single;
    row['manual'] = '生活';
    applyReviewed(b, [row], true, {});
    expect(b.categories.contains('网购'), isFalse);
    expect(b.entries.single['ai'], isNull);
    expect(Book.category(b.entries.single), '生活');
  });
}
