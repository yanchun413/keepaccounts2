import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xiaolan/book.dart';
import 'package:xiaolan/store.dart';
import 'package:xiaolan/access_key.dart';
import 'home_test.dart' show StubDb;

void main() {
  testWidgets('密钥只主动显示，切到后台即隐藏，撤销后可重新生成', (t) async {
    final b = Book.create('测试账号', cloud: uid());
    FlutterSecureStorage.setMockInitialValues({'cloud.${b.id}': 'session'});
    var active = false;
    final store = Store(
      StubDb(),
      request: (path, body, [token]) async {
        expectSync(token, 'session');
        expectSync(body, isEmpty);
        if (path == 'key/rotate') active = true;
        if (path == 'key/revoke') active = false;
        if (!active) return {'expires': null, 'remaining': 0};
        return {
          'expires': 1900000000,
          'remaining': 604800,
          if (path != 'key/status') 'key': 'example-key',
        };
      },
    );
    store.book = b;
    await t.pumpWidget(
      MaterialApp(home: Scaffold(body: AccessKeyDialog(store, b.id))),
    );
    await t.pumpAndSettle();
    expect(find.text('生成密钥'), findsOneWidget);
    await t.tap(find.text('生成密钥'));
    await t.pumpAndSettle();
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect(find.text('example-key'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pumpAndSettle();
    expect(find.text('example-key'), findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    await t.tap(find.text('查看密钥'));
    await t.pumpAndSettle();
    expect(find.text('example-key'), findsOneWidget);
    await t.tap(find.text('撤销密钥'));
    await t.pumpAndSettle();
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect(find.text('生成密钥'), findsOneWidget);
    expect(find.text('example-key'), findsNothing);
  });
}
