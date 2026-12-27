import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart'
    show TextFormField, TextField, Offset, Scrollable;
import 'upgrade_test.dart' show Db;
import 'package:sqflite/sqflite.dart';
import 'package:xiaolan/main.dart';
import 'package:xiaolan/book.dart';
import 'package:xiaolan/store.dart';

class StubDb extends Fake implements Database {}

class MemoryStore extends Store {
  MemoryStore() : super(StubDb()) {
    book = Book.create('我的账本');
    accounts[book.id] = book;
  }
  @override
  Future<void> markSeen() async {
    seen = true;
    notifyListeners();
  }

  @override
  Future<void> persist(Book next, {bool select = false}) async {
    accounts[next.id] = next;
    book = next;
    notifyListeners();
  }
}

void main() {
  testWidgets('关键词匹配独立页面与 AI 识别草稿', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    final s = MemoryStore()..seen = true;
    await t.pumpWidget(Xiaolan(s));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }

    await tap('分类');
    expect(find.text('新增规则'), findsNothing);
    expect(find.text('餐饮'), findsOneWidget);
    await tap('关键词匹配');
    expect(find.text('新增规则'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap('账本');
    await tap('AI 记账');
    expect(find.text('使用小蓝云端 AI？'), findsNothing);
    expect(find.text('选择账单图片'), findsOneWidget);
    await tap('文字识别');
    await t.enterText(find.byType(TextField), '公交 2 元');
    await tap('图片识别');
    await tap('文字识别');
    expect(find.text('公交 2 元'), findsOneWidget);
    await t.tap(find.text('开始识别'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('使用小蓝云端 AI？'), findsOneWidget);
    await tap('取消');
    expect(s.book.entries, isEmpty);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('记一笔'), findsOneWidget);
  });
  testWidgets('空本地账本注册云账号后自动登录，不上传本地分类', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    final local = Book.create('本地')..configure(labels: ['私人分类']);
    final cloud = Book.create('SkyUser', cloud: uid());
    final requests = <String>[];
    final s = Store(
      Db(),
      request: (path, data, [token]) async {
        requests.add(path);
        if (path == 'verify') {
          expectSync(data.keys.toSet(), {'name', 'password', 'email', 'code'});
          return {'id': cloud.id, 'name': cloud.name, 'token': 'test-only'};
        }
        expectSync(data['entries'], isEmpty);
        expectSync(data['prefs'], isNull);
        return {
          'id': cloud.id,
          'name': cloud.name,
          'entries': [],
          'cursor': 0,
          'prefs': cloud.prefs,
        };
      },
    );
    s.accounts[local.id] = s.book = local;
    s.seen = true;
    await t.pumpWidget(Xiaolan(s));
    await t.tap(find.text('我的').last);
    await t.pumpAndSettle();
    await t.tap(find.text('云账号与安全'));
    await t.pumpAndSettle();
    await t.tap(find.text('注册云账号'));
    await t.pumpAndSettle();
    const values = ['SkyUser', 'mock-password', 'sky@example.org', '123456'];
    for (var i = 0; i < values.length; i++) {
      await t.enterText(find.byType(TextFormField).at(i), values[i]);
    }
    await t.tap(find.text('注册并登录'));
    await t.pumpAndSettle();
    expect(requests.first, 'verify');
    expect(s.book.id, cloud.id);
    expect(s.accounts[local.id]!.categories, ['私人分类']);
    expect(s.book.categories, isNot(contains('私人分类')));
  });

  testWidgets('明白与好的均只确认隐私提示', (tester) async {
    final s = MemoryStore();
    await tester.pumpWidget(Xiaolan(s));
    await tester.pumpAndSettle();
    expect(find.text('好的'), findsOneWidget);
    await tester.tap(find.text('明白'));
    await tester.pumpAndSettle();
    expect(s.seen, true);
    expect(s.book.cloud, false);
    expect(find.text('欢迎使用小蓝记账'), findsNothing);
  });

  testWidgets('我的页面：空账本允许注册和登录，有账单才可升级', (tester) async {
    final s = MemoryStore()..seen = true;
    await tester.pumpWidget(Xiaolan(s));
    await tester.tap(find.text('我的').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('云账号与安全'));
    await tester.pumpAndSettle();
    expect(find.text('登录云账号'), findsOneWidget);
    expect(find.text('注册云账号'), findsOneWidget);
    expect(find.text('升级云账号'), findsNothing);
    await tester.tap(find.text('注册云账号'));
    await tester.pumpAndSettle();
    expect(find.text('注册并登录'), findsOneWidget);
    expect(find.text('确认上传并升级'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    final owner = s.book.id;
    await s.change(
      owner,
      (b) => b.save({'kind': '不计收支', 'time': null, 'note': '测试', 'cents': 50}),
    );
    await tester.pumpAndSettle();
    expect(find.text('升级云账号'), findsOneWidget);
    expect(find.text('注册云账号'), findsOneWidget);
    await tester.tap(find.text('升级云账号'));
    await tester.pumpAndSettle();
    expect(find.text('确认上传并升级'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await s.change(
      owner,
      (b) => b.save({'id': b.entries.single['id'], 'deleted': true}),
    );
    await tester.pumpAndSettle();
    expect(find.text('升级云账号'), findsNothing);
    expect(find.text('注册云账号'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('隐私提示、记一笔、切换到统计与分类', (tester) async {
    final s = MemoryStore();
    await tester.pumpWidget(Xiaolan(s));
    await tester.pumpAndSettle();
    expect(find.text('好的'), findsOneWidget);
    await tester.tap(find.text('好的'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('记一笔'));
    await tester.pumpAndSettle();
    await tester.enterText(find.bySemanticsLabel('金额（元）').first, '21.50');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(s.book.entries.single['cents'], 2150);
    for (final key in ['统计', '分类', '我的']) {
      await tester.tap(find.text(key).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets('左右滑动、统计明细与关键词分页', (t) async {
    final s = MemoryStore()..seen = true;
    s.book.save({
      'note': '早点',
      'kind': '支出',
      'time': timestamp(DateTime.now()),
      'manual': '餐饮',
      'cents': 350,
    });
    s.book.configure(
      ordered: [
        for (int i = 1; i <= 12; i++)
          {'word': '规则$i', 'category': '餐饮', 'enabled': true},
      ],
    );
    await t.pumpWidget(Xiaolan(s));
    await t.pumpAndSettle();
    expect(find.text('未定义时间'), findsNothing);
    await t.fling(find.text('早点'), const Offset(-620, 0), 1200);
    await t.pumpAndSettle();
    expect(find.text('支出排行'), findsOneWidget);
    await t.tap(find.text('餐饮').first);
    await t.pumpAndSettle();
    expect(find.text('餐饮 · 支出明细'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.text('分类').last);
    await t.pumpAndSettle();
    await t.tap(find.text('关键词匹配'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('下一页'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(find.text('下一页'));
    await t.pumpAndSettle();
    await t.tap(find.text('下一页'));
    await t.pumpAndSettle();
    expect(find.text('规则11'), findsOneWidget);
    expect(find.text('规则1'), findsNothing);
  });
  test('本地账号仅限三个且不串账', () async {
    final s = MemoryStore();
    await s.create('二');
    await s.create('三');
    await expectLater(s.create('四'), throwsA(isA<ApiFailure>()));
    expect(s.accounts.length, 3);
  });
}
