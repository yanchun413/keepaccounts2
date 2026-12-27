import 'dart:convert';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:http/http.dart' as http;
import 'book.dart';

const site = String.fromEnvironment(
  'XL_SITE',
  defaultValue: 'https://keepaccounts2.example.com',
);

class ApiFailure implements Exception {
  final String message;
  final int code;
  ApiFailure(this.message, this.code);
  @override
  String toString() => message;
}

Future<Json> post(String path, Json body, [String? token]) async {
  final url = Uri.parse('$site/api/$path');
  if (url.scheme != 'https') throw ApiFailure('仅允许 HTTPS 服务', 0);
  final res = await http
      .post(
        url,
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
        body: jsonEncode(body),
      )
      .timeout(const Duration(seconds: 15));
  final data = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
  if (res.statusCode != 200)
    throw ApiFailure(data['detail'] ?? '请求失败', res.statusCode);
  return data;
}

class Store extends ChangeNotifier {
  final Database db;
  final Map<String, Book> accounts = {};
  final secrets = const FlutterSecureStorage();
  late Book book;
  bool seen = false, busy = false, admin = false;
  int epoch = 0;
  String status = '';
  Future<void> _writing = Future.value();
  final Future<Json> Function(String, Json, [String?]) request;
  Store(this.db, {this.request = post});
  static Future<Store> init() async {
    final db = await openDatabase(
      'xiaolan.db',
      version: 3,
      onUpgrade: (d, from, to) async {
        if (from < 2) {
          await createRounds(d);
        } else if (from < 3) {
          for (final table in rounds) {
            await d.execute('ALTER TABLE $table ADD COLUMN reason TEXT');
          }
        }
      },
      onCreate: (d, _) async {
        await createRounds(d);
        await d.execute(
          'CREATE TABLE books(id TEXT PRIMARY KEY, data TEXT NOT NULL)',
        );
        await d.execute(
          'CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)',
        );
      },
    );
    final s = Store(db);
    await s.cleanRounds();
    for (final row in await db.query('books')) {
      final b = Book(jsonDecode(row['data'] as String));
      s.accounts[b.id] = b;
    }
    final settings = {
      for (final row in await db.query('settings')) row['key']: row['value'],
    };
    s.seen = settings['seen'] == '1';
    if (s.accounts.isEmpty) {
      await s.create('我的账本');
    } else {
      s.book = s.accounts[settings['current']] ?? s.accounts.values.first;
    }
    return s;
  }

  Future<void> markSeen() async {
    await db.insert('settings', {
      'key': 'seen',
      'value': '1',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    seen = true;
    notifyListeners();
  }

  static const rounds = ['image_rounds', 'text_rounds'];
  static Future<void> createRounds(Database db) async {
    for (final table in rounds) {
      await db.execute(
        'CREATE TABLE $table(id TEXT PRIMARY KEY,owner TEXT NOT NULL,created INTEGER NOT NULL,source TEXT,result TEXT,reason TEXT)',
      );
    }
    await db.execute(
      'CREATE TABLE round_files(round_id TEXT,idx INTEGER,image BLOB,PRIMARY KEY(round_id,idx))',
    );
  }

  Future<void> cleanRounds({String? clearOwner}) async {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .millisecondsSinceEpoch;
    final where = clearOwner != null
        ? 'owner=?'
        : "created<? AND owner NOT IN (SELECT substr(key,6) FROM settings WHERE key LIKE 'keep:%' AND value='1')";
    final args = [clearOwner ?? cutoff];
    await db.transaction((t) async {
      await t.rawDelete(
        'DELETE FROM round_files WHERE round_id IN (SELECT id FROM image_rounds WHERE $where)',
        args,
      );
      for (final table in rounds) {
        await t.rawUpdate(
          'UPDATE $table SET source=NULL,result=NULL,reason=NULL WHERE ($where) AND (result IS NOT NULL OR source IS NOT NULL OR reason IS NOT NULL)',
          args,
        );
      }
    });
  }

  Future<bool> keep(String owner) async => (await db.query(
    'settings',
    where: 'key=? AND value=?',
    whereArgs: ['keep:$owner', '1'],
  )).isNotEmpty;
  Future<void> retention(String owner, bool enabled) async {
    await db.insert('settings', {
      'key': 'keep:$owner',
      'value': enabled ? '1' : '0',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await cleanRounds();
  }

  Future<void> serialize(Future<void> Function() work) {
    final task = _writing.then((_) => work());
    _writing = task.catchError((Object _) {});
    return task;
  }

  Future<void> persist(Book next, {bool select = false}) async {
    await db.transaction((tx) async {
      await tx.insert('books', {
        'id': next.id,
        'data': jsonEncode(next.data),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (select)
        await tx.insert('settings', {
          'key': 'current',
          'value': next.id,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    accounts[next.id] = next;
    if (select) {
      epoch++;
      status = '';
      admin = false;
    }
    book = next;
    notifyListeners();
  }

  Future<void> create(String name) => serialize(() async {
    if (accounts.values.where((b) => !b.cloud).length >= 3)
      throw ApiFailure('最多保留三个本地账号', 0);
    if (name.trim().isEmpty) throw ApiFailure('请填写账号名称', 0);
    await persist(Book.create(name.trim()), select: true);
  });
  Future<void> signOut(String owner) => serialize(() async {
    if (owner != book.id || !book.cloud || busy)
      throw ApiFailure('正在同步，请稍后退出', 0);
    if (book.dirty) throw ApiFailure('有账单或设置尚未同步，请先同步再退出', 0);
    final token = await secrets.read(key: 'cloud.$owner');
    if (token != null) {
      try {
        await request('logout', {}, token);
      } on ApiFailure catch (e) {
        if (![401, 410].contains(e.code)) rethrow;
      }
    }
    await convert(owner, true);
    await secrets.delete(key: 'cloud.$owner');
  });
  Future<void> select(String id) => serialize(() async {
    await persist(accounts[id]!, select: true);
  });
  Future<void> change(String id, void Function(Book) edit) =>
      serialize(() async {
        if (retired || id != book.id) throw StateError('账号已切换');
        final next = book.copy();
        edit(next);
        await persist(next);
        if (next.cloud) unawaited(sync());
      });
  Future<void> login(Json session) async {
    await serialize(() async {
      final id = session['id'] as String;
      await secrets.write(key: 'cloud.$id', value: session['token']);
      await persist(
        accounts[id] ?? Book.create(session['name'], cloud: id),
        select: true,
      );
      admin = session['admin'] == true;
    });
    await sync();
  }

  Future<void> upgrade(String owner, Json credentials) => serialize(() async {
    final original = book;
    if (original.id != owner || !original.canUpgrade)
      throw ApiFailure('当前本地账号需要至少一笔账单', 0);
    final pendingKey = 'upgrade.$owner';
    final prior = await secrets.read(key: pendingKey);
    Json session;
    if (prior == null) {
      session = await request('verify', credentials);
      await secrets.write(
        key: pendingKey,
        value: jsonEncode({'name': session['name'], 'id': session['id']}),
      );
    } else {
      session = jsonDecode(prior);
      if (session['name'].toString().toLowerCase() !=
          credentials['name'].toString().toLowerCase()) {
        throw ApiFailure("之前的升级未完成，请使用 ${session['name']} 继续", 0);
      }
      final renewed = await request('verify', {
        'email': credentials['email'],
        'code': credentials['code'],
      });
      if (renewed['id'] != session['id']) throw ApiFailure('邮箱与上次升级账号不一致', 0);
      session = renewed;
    }
    final id = session['id'] as String, token = session['token'] as String;
    if (accounts[id]?.dirty == true)
      throw ApiFailure('请先切换到该云账号完成待同步修改，再回到本地账号继续升级。', 0);
    final next = original.prepareUpgrade(id, session['name']);
    try {
      while (next.dirty) {
        final sent = next.batch();
        final reply = await request('sync', sent, token);
        if (reply['id'] != id) throw StateError('云账号不匹配');
        final ack = {for (final row in reply['entries']) row['id']: row};
        for (final row in sent['entries']) {
          if (ack[row['id']]?['op'] != row['op']) throw StateError('账单未确认');
        }
        next.accept(sent, reply);
      }
      await secrets.write(key: 'cloud.$id', value: token);
      final provider = await secrets.read(key: 'provider.$owner');
      final localKeys = ['provider', 'consent', if (provider != null) 'key'];
      String localKey(String kind, String account) =>
          kind == 'key' ? 'key.$account.$provider' : '$kind.$account';
      for (final key in localKeys) {
        final value = await secrets.read(key: localKey(key, owner));
        if (value != null)
          await secrets.write(key: localKey(key, id), value: value);
      }
      await db.transaction((tx) async {
        await tx.insert('books', {
          'id': id,
          'data': jsonEncode(next.data),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        for (final table in rounds) {
          await tx.update(
            table,
            {'owner': id},
            where: 'owner=?',
            whereArgs: [owner],
          );
        }
        await tx.rawUpdate('UPDATE OR REPLACE settings SET key=? WHERE key=?', [
          'keep:$id',
          'keep:$owner',
        ]);
        await tx.insert('settings', {
          'key': 'current',
          'value': id,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await tx.delete('books', where: 'id=?', whereArgs: [owner]);
      });
      accounts.remove(owner);
      accounts[id] = next;
      book = next;
      epoch++;
      admin = session['admin'] == true;
      status = '已同步';
      notifyListeners();
      try {
        for (final key in localKeys) {
          await secrets.delete(key: localKey(key, owner));
        }
        await secrets.delete(key: pendingKey);
      } catch (_) {
        /* The local transaction has committed. Never repeat it. */
      }
    } catch (_) {
      throw ApiFailure('云账号已创建，本地账本已保留。请用相同账号和新验证码重试升级。', 0);
    }
  });

  bool get retired => book.data['retired'] == true;
  bool get hasSlot => accounts.values.where((v) => !v.cloud).length < 3;

  Future<void> markRetired() async {
    final next = book.copy();
    next.data['retired'] = true;
    await persist(next, select: true);
    await secrets.delete(key: 'cloud.${next.id}');
  }

  Future<void> downgrade(
    String owner,
    String email,
    String code, {
    required Future<bool> Function(int) confirm,
  }) => serialize(() async {
    if (owner != book.id || !book.cloud || retired || paused || busy)
      throw ApiFailure('请等同步完成后重试', 0);
    if (!hasSlot) throw ApiFailure('本地账号名额已满', 0);
    final token = await secrets.read(key: 'cloud.$owner');
    if (token == null) throw ApiFailure('请先登录', 401);
    busy = true;
    try {
      if ((await request('me', {}, token))['id'] != owner)
        throw ApiFailure('账号不匹配', 0);
      final copy = book.copy();
      do {
        final batch = copy.batch();
        final reply = await request('sync', batch, token);
        if (reply['reset'] == true) throw ApiFailure('云端已清空，请先同步', 409);
        if (reply['id'] != owner) throw ApiFailure('账号不匹配', 0);
        copy.accept(batch, reply);
      } while (copy.dirty);
      // Commit the synced snapshot before the irreversible remote operation.
      final snapshot = await request('sync', {
        'cursor': 0,
        'grouped': true,
      }, token);
      if (snapshot['id'] != owner ||
          snapshot['cursor'] != copy.data['cursor'] ||
          snapshot['prefs']['op'] != copy.prefs['op'] ||
          snapshot['entries'].length != copy.rows.length ||
          snapshot['entries'].any(
            (r) => copy.rows[r['id']]?['op'] != r['op'],
          )) {
        throw ApiFailure('云账本已变化或本机数据不完整，未删除云账号，请同步后重试', 409);
      }
      await persist(copy);
      if (!await confirm(copy.activeCount)) throw ApiFailure('已取消降级，云账号仍保留', 0);
      await request('downgrade', {
        'email': email,
        'code': code,
        'cursor': copy.data['cursor'],
      }, token);
      await markRetired();
      await convert(owner, false);
    } on ApiFailure catch (e) {
      if (e.code == 410 && !retired) await markRetired();
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  });

  Future<void> resolveRetired(String owner, {bool clear = false}) =>
      serialize(() => convert(owner, clear));
  bool get paused => book.data['paused'] == true;
  Future<void> storageAction(
    String owner, {
    bool local = false,
    bool cloud = false,
    bool resume = false,
  }) => serialize(() async {
    if (owner != book.id || retired || busy) throw ApiFailure('请等同步完成后重试', 0);
    final next = book.copy();
    if (resume) {
      if (!book.cloud || !paused) return;
      next.data['paused'] = false;
      if (next.data.remove('restore') == true) {
        for (final r in next.entries) {
          next.save(r);
        }
        next.configure();
      }
      await persist(next, select: true);
      return;
    }
    if (cloud) {
      if (!book.cloud) throw ApiFailure('当前不是云账号', 0);
      final token = await secrets.read(key: 'cloud.$owner');
      if (token == null) throw ApiFailure('请先登录', 401);
      final result = await request('clear-book', {
        'cursor': book.data['cursor'],
      }, token);
      next.data['cursor'] = result['cursor'];
      next.data['restore'] = true;
    }
    if (local) {
      await convert(owner, true);
      await secrets.delete(key: 'upgrade.$owner');
      await secrets.delete(key: 'cloud.$owner');
    } else {
      next.data['paused'] = true;
      await persist(next, select: true);
      status = '已暂停同步';
    }
  });
  Future<void> convert(String owner, bool clear) async {
    if (book.id != owner || (!retired && !clear)) throw ApiFailure('账号已切换', 0);
    if (!clear && !hasSlot) throw ApiFailure('本地账号名额已满', 0);
    final next = clear
        ? (accounts.values.where((b) => b.id != owner).firstOrNull ??
              Book.create('我的账本'))
        : book.copy();
    if (!clear) {
      next.data.remove('retired');
      next.data.addAll({
        'id': uid(),
        'cloud': false,
        'cursor': 0,
        'prefsPending': false,
      });
      next.pending.clear();
    }
    final provider = await secrets.read(key: 'provider.$owner');
    final keys = ['provider', 'consent', if (provider != null) 'key'];
    String key(String kind, String id) =>
        kind == 'key' ? 'key.$id.$provider' : '$kind.$id';
    if (!clear) {
      for (final k in keys) {
        final value = await secrets.read(key: key(k, owner));
        if (value != null)
          await secrets.write(key: key(k, next.id), value: value);
      }
    }
    await db.transaction((tx) async {
      if (clear)
        await tx.rawDelete(
          'DELETE FROM round_files WHERE round_id IN (SELECT id FROM image_rounds WHERE owner=?)',
          [owner],
        );
      for (final table in rounds) {
        if (clear) {
          await tx.delete(table, where: 'owner=?', whereArgs: [owner]);
        } else {
          await tx.update(
            table,
            {'owner': next.id},
            where: 'owner=?',
            whereArgs: [owner],
          );
        }
      }
      if (clear) {
        await tx.delete('settings', where: 'key=?', whereArgs: ['keep:$owner']);
      } else {
        await tx.rawUpdate('UPDATE settings SET key=? WHERE key=?', [
          'keep:${next.id}',
          'keep:$owner',
        ]);
      }
      await tx.insert('books', {
        'id': next.id,
        'data': jsonEncode(next.data),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await tx.insert('settings', {
        'key': 'current',
        'value': next.id,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await tx.delete('books', where: 'id=?', whereArgs: [owner]);
    });
    accounts.remove(owner);
    accounts[next.id] = book = next;
    epoch++;
    admin = false;
    status = '';
    notifyListeners();
    for (final k in [...keys, 'logs', 'issue']) {
      await secrets.delete(key: key(k, owner));
    }
  }

  void Function(String, Object, StackTrace)? onIssue;
  Future<void> sync() async {
    if (paused || retired || busy || !book.cloud || !seen) return;
    final at = epoch, id = book.id;
    busy = true;
    status = '正在同步';
    notifyListeners();
    try {
      final token = await secrets.read(key: 'cloud.$id');
      if (token == null) throw ApiFailure('请重新登录', 401);
      if (at != epoch) return;
      if (book.dirty) {
        final me = await request('me', {}, token);
        if (at != epoch) return;
        if (me['id'] != id) throw ApiFailure('账号不匹配', 0);
      }
      final sent = book.batch();
      final reply = await request('sync', sent, token);
      await serialize(() async {
        if (at != epoch) return;
        final next = book.copy()..accept(sent, reply);
        if (next.data['cursor'] != book.data['cursor'] ||
            book.dirty ||
            next.prefs['op'] != book.prefs['op']) {
          await persist(next);
        }
        admin = reply['admin'] == true;
        status = book.dirty ? '待同步' : '已同步';
      });
    } catch (e, stack) {
      if (at == epoch) {
        onIssue?.call('sync', e, stack);
        admin = false;
        if (e is ApiFailure && e.code == 410) {
          await serialize(() async {
            if (at == epoch) await markRetired();
          });
        }
        status = e is ApiFailure ? e.message : '离线 · 稍后自动重试';
      }
    } finally {
      busy = false;
      notifyListeners();
      if (at != epoch || status == '待同步') unawaited(sync());
    }
  }
}
