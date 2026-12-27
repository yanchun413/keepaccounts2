import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:xiaolan/book.dart';
import 'package:xiaolan/store.dart';

class Tx extends Fake implements Transaction {
  final List<String> writes = [];
  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    writes.add(table);
    return 1;
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    writes.add(table);
    return 0;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    writes.add('delete:$table');
    return 1;
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async => 0;
}

class Db extends Fake implements Database {
  final tx = Tx();
  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction) action, {
    bool? exclusive,
  }) => action(tx);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('先写本机再降级，换 ID 不丢账单，其他设备只能另存', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final db = Db();
    final b = Book.create('Cloud', cloud: uid());
    b.save({'note': '离线', 'kind': '支出', 'time': null, 'cents': 300});
    final s = Store(
      db,
      request: (path, data, [token]) async {
        if (path == 'me') return {'id': b.id};
        if (path == 'sync')
          return {
            'id': b.id,
            'prefs': b.prefs,
            'entries': b.rows.values.toList(),
            'cursor': 4,
          };
        expect(path, 'downgrade');
        expect(db.tx.writes, contains('books'));
        expect(data['cursor'], 4);
        return {'ok': true};
      },
    );
    s.accounts[b.id] = s.book = b;
    await s.secrets.write(key: 'cloud.${b.id}', value: 'token');
    await expectLater(
      s.downgrade(
        b.id,
        'user@example.org',
        '123456',
        confirm: (n) async => false,
      ),
      throwsA(isA<ApiFailure>()),
    );
    expect(s.book.cloud, true);
    await s.downgrade(
      b.id,
      'user@example.org',
      '123456',
      confirm: (n) async => n == 1,
    );
    expect(s.book.cloud, false);
    expect(s.book.id, isNot(b.id));
    expect(s.book.rows.keys, b.rows.keys);
    expect(s.book.dirty, false);
    expect(await s.secrets.read(key: 'cloud.${b.id}'), isNull);
    final second = Store(
      Db(),
      request: (path, data, [token]) async => throw ApiFailure('已降级', 410),
    );
    second.accounts[b.id] = second.book = b;
    second.seen = true;
    await second.secrets.write(key: 'cloud.${b.id}', value: 'token');
    await second.sync();
    expect(second.retired, true);
    await second.resolveRetired(b.id);
    expect(second.book.id, isNot(s.book.id));
    expect(second.book.entries.single['note'], '离线');
  });
  test('仅清云端会保留本机并阻止后台重传，主动恢复后整本重新上传', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final b = Book.create('Cloud', cloud: uid());
    b.save({'note': '本机保留', 'kind': '支出', 'time': null, 'cents': 300});
    final calls = <String>[];
    final s = Store(
      Db(),
      request: (path, data, [token]) async {
        calls.add(path);
        return {'cursor': 8};
      },
    );
    s.accounts[b.id] = s.book = b;
    s.seen = true;
    await s.secrets.write(key: 'cloud.${b.id}', value: 'token');
    await s.storageAction(b.id, cloud: true);
    expect(s.paused, true);
    await s.sync();
    expect(calls, ['clear-book']);
    expect(s.book.entries.single['note'], '本机保留');
    await s.storageAction(b.id, resume: true);
    expect(s.paused, false);
    expect(s.book.batch()['cursor'], 8);
    expect(s.book.batch()['entries'], hasLength(1));
  });
  test('空账本阻止升级；第 501 笔超时保留全部原始数据，验证码重试成功后释放名额', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final cloud = uid(), db = Db();
    final batches = <int>[];
    var verifies = 0;
    final s = Store(
      db,
      request: (String path, Json body, [String? token]) async {
        if (path == 'verify') {
          verifies++;
          expect(body.containsKey('name'), verifies == 1);
          return {'token': 'mock', 'id': cloud, 'name': 'tester'};
        }
        expect(path, 'sync');
        final entries = body['entries'] as List;
        batches.add(entries.length);
        if (batches.length == 2) throw ApiFailure('超时', 0);
        return {
          'id': cloud,
          'cursor': batches.length,
          'entries': entries,
          'prefs': body['prefs'] ?? safetyPrefs,
        };
      },
    );
    final b = Book.create('测试');
    s.book = b;
    s.accounts[b.id] = b;
    final creds = {
      'name': 'tester',
      'email': 'test@example.com',
      'code': '000000',
      'password': 'dummy-value',
    };
    await expectLater(s.upgrade(b.id, creds), throwsA(isA<ApiFailure>()));
    expect(verifies, 0);
    for (var i = 0; i < 501; i++) {
      b.save({'note': '记录', 'time': null, 'kind': '支出', 'cents': i + 1});
    }
    final ids = b.rows.keys.toSet();
    await expectLater(s.upgrade(b.id, creds), throwsA(isA<ApiFailure>()));
    expect(s.book.id, b.id);
    expect(s.book.rows.keys.toSet(), ids);
    expect(db.tx.writes, isEmpty);
    await s.upgrade(b.id, creds);
    expect(batches, [500, 1, 500, 1]);
    expect(s.book.cloud, isTrue);
    expect(s.book.id, cloud);
    expect(s.book.rows.keys.toSet(), ids);
    expect(s.accounts.containsKey(b.id), isFalse);
    expect(s.book.dirty, isFalse);
    expect(db.tx.writes.last, 'delete:books');
  });
}

final safetyPrefs = Book.create('测试').prefs;
