import 'package:flutter_test/flutter_test.dart';
import 'package:xiaolan/upgrade.dart';
import 'package:xiaolan/ledger_ui.dart';

void main() {
  test('更新只自动提示一次，支持手动检查和更高版本', () {
    expect(needsReminder(3, 4, 0), true);
    expect(needsReminder(3, 4, 4), false);
    expect(needsReminder(3, 4, 4, manual: true), true);
    expect(needsReminder(3, 5, 4), true);
    expect(needsReminder(4, 4, 0, manual: true), false);
    expect(needsReminder(5, 4, 0), false);
  });
  test('年末跨月、闰日与金额排序', () {
    expect(periodLabel(preset('上月', DateTime(2026, 1, 3))), '2025 年 12 月');
    expect(preset('本月', DateTime(2024, 2, 1))!.end, DateTime(2024, 2, 29));
    expect(preset('本周', DateTime(2026, 1, 1))!.start, DateTime(2025, 12, 29));
    final a = {'time': '2026-12-23', 'cents': 500},
        b = {'time': '2026-12-24', 'cents': 100};
    expect(compareEntries(a, b, 0), greaterThan(0));
    expect(compareEntries(a, b, 1), lessThan(0));
    expect(compareEntries(a, b, 2), lessThan(0));
    expect(compareEntries(a, b, 3), greaterThan(0));
  });
}
