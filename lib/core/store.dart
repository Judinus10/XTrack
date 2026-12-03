import 'dart:collection' show IterableExtensions;
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'metrics.dart';
import 'vault.dart';
import 'alarms.dart';
part 'demo.dart';

final storeProvider = ChangeNotifierProvider<Store>(
    (ref) => throw StateError('Store not initialized'));
const tables = [
  'categories',
  'accounts',
  'transactions',
  'habits',
  'habit_schedules',
  'habit_logs',
  'projects',
  'tasks',
  'goals',
  'reminders',
  'custom_reminders',
  'measurements',
  'snoozes',
  'personal_logs',
  'budgets',
  'focus_sessions',
  'valuations',
  'loans',
  'repayments',
  'recurring',
  'occurrences',
  'deleted_records',
  'subtasks',
  'milestones',
  'settings',
  'exercise_catalog',
  'workout_templates',
  'template_exercises',
  'workout_sessions',
  'workout_session_exercises',
  'workout_sets',
  'body_measurements',
  'workout_schedule'
];
const schemaVersion = 8;

class Store extends ChangeNotifier {
  late Database db;
  final alarms = Alarms();
  Map<String, List<RowData>> data = {};
  List<RowData> ledger = [];
  bool hasPin = false, bio = false;
  String? reminderError;
  Future<void> _pending = Future.value();
  Future<void> init() async {
    try {
      var key = await Vault.storage.read(key: 'database');
      if (key == null) {
        key = base64UrlEncode(Vault.random(32));
        await Vault.storage.write(key: 'database', value: key);
      }
      db = await openDatabase('${await getDatabasesPath()}/xtrack.db',
          version: schemaVersion,
          password: key,
          onConfigure: (d) => d.execute('PRAGMA foreign_keys=ON'),
          onCreate: (d, v) => migrate(d, 0, v),
          onUpgrade: migrate,
          onOpen: repair);
      hasPin = await Vault.storage.containsKey(key: 'pin');
      bio = await Vault.storage.read(key: 'bio') == '1';
      await refresh();
      try {
        await alarms.init();
        await sync();
      } catch (e) {
        reminderError = e.toString();
      }
    } catch (error, stackTrace) {
      debugPrint('XTrack database initialization failed: $error\n$stackTrace');
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  static Future<void> migrate(Database db, int from, int to) async {
    for (var v = from + 1; v <= to; v++) {
      await _applyAsset(db, v);
    }
    if (to >= schemaVersion) await _repairSchema(db);
  }

  static Future<void> repair(Database db) =>
      db.transaction((txn) => _repairSchema(txn));
  static Future<void> _repairSchema(DatabaseExecutor db) async {
    for (var v = 1; v < schemaVersion; v++) {
      await _applyAsset(db, v, repairOnly: true);
    }
    await _applyAsset(db, schemaVersion);
  }

  static Future<void> _applyAsset(DatabaseExecutor db, int version,
      {bool repairOnly = false}) async {
    final sql = await rootBundle.loadString('assets/v$version.sql');
    for (var stmt
        in sql.split(';').map((s) => s.trim()).where((s) => s.isNotEmpty)) {
      final upper = stmt.toUpperCase();
      if (repairOnly &&
          (upper.startsWith('INSERT ') ||
              upper.startsWith('INSERT OR ') ||
              upper.startsWith('DELETE ') ||
              upper.startsWith('DROP VIEW ') ||
              upper.startsWith('CREATE VIEW '))) continue;
      final alter =
          RegExp(r'^ALTER TABLE (\w+) ADD COLUMN (\w+)\b', caseSensitive: false)
              .firstMatch(stmt);
      if (alter != null) {
        final table = alter.group(1)!, column = alter.group(2)!;
        final columns = await db.rawQuery('PRAGMA table_info($table)');
        if (columns.any((row) =>
            (row['name'] as String).toLowerCase() == column.toLowerCase()))
          continue;
      }
      if (RegExp(r'^CREATE TABLE (?!IF NOT EXISTS\b)', caseSensitive: false)
          .hasMatch(stmt)) {
        stmt = stmt.replaceFirst(
            RegExp(r'^CREATE TABLE ', caseSensitive: false),
            'CREATE TABLE IF NOT EXISTS ');
      } else if (RegExp(r'^CREATE (UNIQUE )?INDEX (?!IF NOT EXISTS\b)',
              caseSensitive: false)
          .hasMatch(stmt)) {
        stmt = stmt.replaceFirstMapped(
            RegExp(r'^CREATE (UNIQUE )?INDEX ', caseSensitive: false),
            (match) => 'CREATE ${match.group(1) ?? ''}INDEX IF NOT EXISTS ');
      } else if (RegExp(r'^CREATE VIEW (?!IF NOT EXISTS\b)',
              caseSensitive: false)
          .hasMatch(stmt)) {
        stmt = stmt.replaceFirst(RegExp(r'^CREATE VIEW ', caseSensitive: false),
            'CREATE VIEW IF NOT EXISTS ');
      } else if (RegExp(r'^DROP VIEW (?!IF EXISTS\b)', caseSensitive: false)
          .hasMatch(stmt)) {
        stmt = stmt.replaceFirst(RegExp(r'^DROP VIEW ', caseSensitive: false),
            'DROP VIEW IF EXISTS ');
      }
      await db.execute(stmt);
    }
  }

  List<RowData> rows(String table) => data[table]!;
  List<RowData> get habits => [
        for (final h in rows('habits'))
          {
            ...h,
            'history': rows('habit_schedules')
                .where((r) => r['habit'] == h['id'])
                .toList()
          }
      ];
  String pref(String key, String fallback) =>
      rows('settings').where((r) => r['key'] == key).firstOrNull?['value'] ??
      fallback;
  String money(int cents) {
    if (pref('hidden', '0') == '1') return '••••';
    final parts = decimal(cents).split('.');
    final grouped = parts.first
        .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
    return "${pref('currency', 'LKR')} $grouped.${parts.last}";
  }

  Future<void> refresh() async {
    await db.transaction((t) async {
      await t.delete('deleted_records',
          where: 'removed<?', whereArgs: [dayKey(shift(DateTime.now(), -30))]);
      for (final rule in await t.query('recurring',
          where: 'paused=0 AND next<=?', whereArgs: [today])) {
        var d = DateTime.parse(rule['next'] as String);
        while (dayKey(d).compareTo(today) <= 0) {
          final day = dayKey(d);
          final existing = await t.query('occurrences',
              where: 'rule=? AND day=?', whereArgs: [rule['id'], day]);
          if (existing.isEmpty) {
            await t.insert('occurrences', {'rule': rule['id'], 'day': day});
            await t.insert('transactions', {
              'day': day,
              'kind': rule['kind'],
              'amount': rule['amount'],
              'account': rule['account'],
              'category': rule['category'],
              'description': rule['name']
            });
          }
          final freq = rule['frequency'];
          if (freq == 'Monthly' || freq == 'Yearly') {
            final m = DateTime(d.year, d.month + (freq == 'Monthly' ? 1 : 12));
            final last = DateTime(m.year, m.month + 1, 0).day;
            d = DateTime(m.year, m.month,
                (rule['anchor'] as int).clamp(1, last).toInt());
          } else {
            d = shift(d, freq == 'Weekly' ? 7 : (rule['intervalDays'] as int));
          }
        }
        await t.update('recurring', {'next': dayKey(d)},
            where: 'id=?', whereArgs: [rule['id']]);
      }
    });
    final snapshot = await db.transaction((t) async {
      final records = {for (final name in tables) name: await t.query(name)};
      return (records, await t.query('ledger_entries'));
    });
    data = snapshot.$1;
    ledger = snapshot.$2;
    notifyListeners();
  }

  Future<void> sync() async {
    try {
      await alarms.sync(data, pref('notifications', '0') == '1');
      reminderError = null;
    } catch (e) {
      reminderError = 'Could not schedule reminders: $e';
    }
    notifyListeners();
  }

  Future<void> resumed() {
    final job = _pending.then((_) async {
      await refresh();
      if (pref('notifications', '0') == '1') await sync();
    });
    _pending = job.catchError((Object _) {});
    return job;
  }

  Future<void> write(Future<void> Function(Transaction) action,
      {bool reschedule = false}) {
    final job = _pending.then((_) async {
      await db.transaction(action);
      await refresh();
      if (reschedule) await sync();
    });
    _pending = job.catchError((Object _) {});
    return job;
  }

  Future<void> setting(String key, String value) => write((t) async {
        await t.insert('settings', {'key': key, 'value': value},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }, reschedule: key == 'notifications' || key == 'snooze');
  Future<void> save(String table, RowData record, {int? id, int? minute}) =>
      write((t) async {
        if (id != null)
          await t.delete('snoozes',
              where: 'owner=? AND ownerId=?', whereArgs: [table, id]);
        if (id == null) {
          id = await t.insert(table, record);
        } else {
          await t.update(table, record, where: 'id=?', whereArgs: [id]);
        }
        if (table == 'habits') {
          final previous = await t.query('habit_schedules',
              where: 'habit=?', whereArgs: [id], orderBy: 'day DESC', limit: 1);
          if (previous.isEmpty || previous.first['days'] != record['days']) {
            final row =
                (await t.query('habits', where: 'id=?', whereArgs: [id]))
                    .single;
            if (row['archived'] == 0)
              await t.insert(
                  'habit_schedules',
                  {
                    'habit': id,
                    'day': previous.isEmpty ? record['start'] : today,
                    'days': record['days']
                  },
                  conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
        if (table == 'habits' || table == 'tasks') {
          final col = table == 'habits' ? 'habit' : 'task';
          await t.delete('reminders', where: '$col=?', whereArgs: [id]);
          if (minute != null)
            await t.insert('reminders', {col: id, 'minute': minute});
        }
      },
          reschedule: ['habits', 'tasks', 'accounts', 'custom_reminders']
              .contains(table));
  Future<void> change(String table, int id, RowData fields) => write((t) async {
        await t.delete('snoozes',
            where: 'owner=? AND ownerId=?', whereArgs: [table, id]);
        await t.update(table, fields, where: 'id=?', whereArgs: [id]);
        if (table == 'habits' && fields.containsKey('archived')) {
          final row =
              (await t.query('habits', where: 'id=?', whereArgs: [id])).single;
          await t.insert(
              'habit_schedules',
              {
                'habit': id,
                'day': today,
                'days': fields['archived'] == 1 ? 0 : row['days']
              },
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      },
          reschedule: ['habits', 'tasks', 'accounts', 'custom_reminders']
              .contains(table));
  Future<void> remove(String table, int id) => write((t) async {
        final rows = await t.query(table, where: 'id=?', whereArgs: [id]);
        if (rows.isEmpty) return;
        if ([
          'transactions',
          'personal_logs',
          'budgets',
          'valuations',
          'goals',
          'tasks',
          'habits'
        ].contains(table)) {
          final bundle = <String, dynamic>{table: rows};
          if (table == 'tasks' || table == 'habits')
            bundle['reminders'] = await t.query('reminders',
                where: table == 'tasks' ? 'task=?' : 'habit=?',
                whereArgs: [id]);
          if (table == 'tasks')
            bundle['subtasks'] =
                await t.query('subtasks', where: 'task=?', whereArgs: [id]);
          if (table == 'goals')
            bundle['milestones'] =
                await t.query('milestones', where: 'goal=?', whereArgs: [id]);
          if (table == 'habits')
            for (final child in ['habit_schedules', 'habit_logs']) {
              bundle[child] =
                  await t.query(child, where: 'habit=?', whereArgs: [id]);
            }
          await t.insert('deleted_records', {
            'title': rows.first['name'] ?? rows.first['kind'] ?? table,
            'source': table,
            'removed': today,
            'payload': jsonEncode(bundle)
          });
        }
        await t.delete(table, where: 'id=?', whereArgs: [id]);
      }, reschedule: true);
  Future<void> recover(RowData deleted) => write((t) async {
        final bundle = jsonDecode(deleted['payload']) as Map;
        for (final name in tables.where(bundle.containsKey)) {
          for (final row in bundle[name]) {
            await t.insert(name, Map<String, Object?>.from(row));
          }
        }
        await t.delete('deleted_records',
            where: 'id=?', whereArgs: [deleted['id']]);
      }, reschedule: true);
  Future<void> log(int habit, String day) => write((t) async {
        final h =
            (await t.query('habits', where: 'id=?', whereArgs: [habit])).single;
        if (h['archived'] == 1 ||
            day.compareTo(today) > 0 ||
            !scheduled({
              ...h,
              'history': await t.query('habit_schedules',
                  where: 'habit=?', whereArgs: [habit])
            }, DateTime.parse(day))) throw StateError('Outside habit schedule');
        await t.delete('snoozes',
            where: 'owner=? AND ownerId=?', whereArgs: ['habits', habit]);
        final removed = await t.delete('habit_logs',
            where: 'habit=? AND day=?', whereArgs: [habit, day]);
        if (removed == 0)
          await t.insert('habit_logs', {'habit': habit, 'day': day});
      }, reschedule: true);
  int balance(RowData a, {String? until}) =>
      (a['opening'] as int) +
      ledger
          .where((r) =>
              r['account_id'] == a['id'] &&
              (until == null || (r['day'] as String).compareTo(until) <= 0))
          .fold<int>(0, (n, r) => n + (r['delta'] as int));
  Future<void> restore(dynamic backup) => write((t) async {
        if (backup is! Map ||
            ![3, 4, 5, 6, 7, 8].contains(backup['version']))
          throw const FormatException('Unsupported backup version');
        final records = backup['data'];
        if (backup['version'] == 3 && records is Map) {
          records['custom_reminders'] = [];
          records['measurements'] = [];
          records['snoozes'] = [];
        }
        if (backup['version'] < 5 && records is Map) {
          for (final name in [
            'projects',
            'personal_logs',
            'budgets',
            'focus_sessions',
            'valuations',
            'loans',
            'repayments',
            'recurring',
            'occurrences',
            'deleted_records',
            'subtasks',
            'milestones'
          ]) {
            records[name] = [];
          }
        }
        if (backup['version'] < 6 && records is Map) {
          for (final name in [
            'exercise_catalog',
            'workout_templates',
            'template_exercises',
            'workout_sessions',
            'workout_session_exercises',
            'workout_sets',
            'body_measurements'
          ]) {
            records[name] = [];
          }
        }
        if (backup['version'] < 8 && records is Map) {
          records['workout_schedule'] = [];
        }
        if (records is! Map || tables.any((name) => records[name] is! List)) {
          throw const FormatException('Backup is missing a record group');
        }
        for (final name in tables.reversed) {
          await t.delete(name);
        }
        for (final name in tables) {
          final columns = (await t.rawQuery('PRAGMA table_info($name)'))
              .map((r) => r['name'])
              .toSet();
          for (final row in records[name] as List) {
            if (row is! Map || row.keys.any((key) => !columns.contains(key)))
              throw const FormatException('Invalid backup fields');
            if (name == 'settings' &&
                row['key'] == 'theme' &&
                !['system', 'dark', 'light'].contains(row['value']))
              throw const FormatException('Invalid theme');
            if (name == 'settings' &&
                row['key'] == 'currency' &&
                !['LKR', 'USD', 'EUR', 'GBP', 'INR'].contains(row['value']))
              throw const FormatException('Invalid currency');
            await t.insert(name, Map<String, Object?>.from(row));
          }
        }
        if ((await t.rawQuery('PRAGMA foreign_key_check')).isNotEmpty)
          throw const FormatException('Invalid relationships');
      }, reschedule: true);
  Future<void> reset() => write((t) async {
        for (final name in tables.reversed) {
          await t.delete(name);
        }
        final sql = await rootBundle.loadString('assets/v1.sql');
        for (final stmt in sql
            .split(';')
            .map((s) => s.trim())
            .where((s) => s.startsWith('INSERT '))) {
          await t.execute(stmt);
        }
      }, reschedule: true);
}
