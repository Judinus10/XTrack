import 'dart:collection' show IterableExtensions;
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'metrics.dart';
import 'vault.dart';
import 'alarms.dart';
import 'body_measurements.dart';
part 'demo.dart';
part 'finance.dart';
part 'finance_planning.dart';
part 'finance_reports.dart';
part 'finance_backup.dart';
part 'measurement_records.dart';
part 'exercise_seed.dart';
part 'workout_records.dart';
part 'manual_workouts.dart';
part 'training_locations.dart';

final storeProvider = ChangeNotifierProvider<Store>(
    (ref) => throw StateError('Store not initialized'));
const tables = [
  'categories',
  'accounts',
  'finance_subcategories',
  'transactions',
  'finance_templates',
  'habits',
  'habit_schedules',
  'habit_logs',
  'projects',
  'tasks',
  'goals',
  'savings_contributions',
  'deposit_events',
  'reminders',
  'custom_reminders',
  'measurements',
  'snoozes',
  'personal_logs',
  'budgets',
  'finance_plans',
  'finance_snapshots',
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
  'exercise_alternatives',
  'workout_templates',
  'template_exercises',
  'workout_sessions',
  'workout_session_exercises',
  'workout_sets',
  'body_measurements',
  'workout_schedule'
];
const schemaVersion = 21;

class Store extends ChangeNotifier {
  late Database db;
  bool _databaseOpened = false;
  final alarms = Alarms();
  Map<String, List<RowData>> data = {};
  List<RowData> ledger = [];
  bool hasPin = false, bio = false;
  String? reminderError;
  String? integrityError;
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
      _databaseOpened = true;
      hasPin = await Vault.storage.containsKey(key: 'pin');
      bio = await Vault.storage.read(key: 'bio') == '1';
      await refresh();
      unawaited(_verifyDatabaseIntegrity());
      unawaited(Future<void>.delayed(Duration.zero, _initializeAlarms));
    } catch (error, stackTrace) {
      if (_databaseOpened) {
        await _verifyDatabaseIntegrity();
        try {
          await db.close();
          _databaseOpened = false;
        } catch (closeError, closeStackTrace) {
          debugPrint(
              'XTrack database close after initialization failure failed: $closeError\n$closeStackTrace');
        }
      }
      debugPrint('XTrack database initialization failed: $error\n$stackTrace');
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  static Future<void> migrate(Database db, int from, int to) async {
    if (from > 0) {
      await _assertQuickIntegrity(db);
      await _assertForeignKeys(db);
    }
    await _ensureBaseTables(db, to);
    for (var v = from + 1; v <= to; v++) {
      if (v == 10) {
        await _migrateWorkoutTables(db, manualWorkouts: to >= 17);
      } else if (v == 17) {
        if (await _workoutSchemaNeedsRepair(db))
          await _migrateWorkoutTables(db);
      } else if (v < 19 && (v != 15 || to < 18)) {
        await _applyAsset(db, v, repairOnly: v == 9 && to >= 14);
      }
    }
    if (from < 8 && to >= 8) await _migrateWorkoutSchedule(db);
    if (to >= 18) await _repairSchema(db, version: to);
  }

  static const _requiredColumns = <String, List<String>>{
    'categories': ['id', 'name', 'kind', 'archived'],
    'accounts': [
      'id',
      'name',
      'type',
      'opening',
      'icon',
      'color',
      'archived',
      'demo',
      'maturity',
      'maturityMinute',
      'expected',
      'started',
      'bank',
      'currency',
      'notes',
      'created',
      'available',
      'fundingAccount',
      'fdRate',
      'fdMethod',
      'fdFrequency',
      'fdStatus',
      'fdReminders',
      'creditLimit',
      'statementDay',
      'cardDue'
    ],
    'transactions': [
      'id',
      'kind',
      'amount',
      'account',
      'destination',
      'category',
      'day',
      'minute',
      'description',
      'demo',
      'activity',
      'fee',
      'subcategory',
      'refundOf',
      'paymentMethod',
      'reference',
      'receipt',
      'tags',
      'splits',
      'reason',
      'requestId',
      'actualBalance',
      'recordedBalance'
    ],
    'finance_subcategories': ['id', 'category', 'name', 'archived'],
    'finance_templates': ['id', 'name', 'sample'],
    'habits': [
      'id',
      'name',
      'icon',
      'color',
      'days',
      'start',
      'archived',
      'demo'
    ],
    'habit_schedules': ['id', 'habit', 'day', 'days'],
    'habit_logs': ['id', 'habit', 'day'],
    'projects': ['id', 'name', 'day', 'notes'],
    'tasks': [
      'id',
      'name',
      'description',
      'category',
      'priority',
      'day',
      'completed',
      'demo',
      'startMinute',
      'endMinute',
      'stage',
      'project'
    ],
    'goals': [
      'id',
      'name',
      'category',
      'target',
      'current',
      'unit',
      'day',
      'icon',
      'color',
      'demo',
      'baseline',
      'savingsAccount',
      'goalNotes',
      'emergency',
      'essential',
      'targetMonths',
      'savingsReminder'
    ],
    'reminders': ['id', 'habit', 'task', 'minute'],
    'custom_reminders': ['id', 'name', 'day', 'minute', 'intervalDays', 'days'],
    'measurements': ['id', 'day', 'weight'],
    'snoozes': ['id', 'fire', 'title', 'body', 'owner', 'ownerId'],
    'personal_logs': ['id', 'kind', 'day', 'name', 'quantity', 'notes'],
    'budgets': [
      'id',
      'month',
      'category',
      'amount',
      'title',
      'period',
      'startDay',
      'endDay',
      'categoryId',
      'subcategory',
      'archived',
      'rollover',
      'thresholds',
      'currency'
    ],
    'finance_snapshots': ['day', 'currency', 'assets', 'liabilities'],
    'finance_plans': [
      'id',
      'month',
      'currency',
      'income',
      'expenses',
      'savings'
    ],
    'savings_contributions': [
      'id',
      'goal',
      'amount',
      'day',
      'notes',
      'transactionId',
      'requestId'
    ],
    'deposit_events': [
      'id',
      'account',
      'kind',
      'day',
      'principal',
      'interest',
      'tax',
      'fee',
      'maturity',
      'movement',
      'income',
      'charge',
      'requestId'
    ],
    'focus_sessions': ['id', 'name', 'started', 'ended'],
    'valuations': ['id', 'name', 'kind', 'day', 'cost', 'value'],
    'loans': [
      'id',
      'name',
      'kind',
      'account',
      'principal',
      'day',
      'due',
      'existing',
      'rate',
      'schedule',
      'installment',
      'notes',
      'closed',
      'reminderDays',
      'requestId'
    ],
    'repayments': [
      'id',
      'loan',
      'account',
      'day',
      'principal',
      'interest',
      'fee',
      'interestTransaction',
      'feeTransaction',
      'requestId'
    ],
    'recurring': [
      'id',
      'name',
      'kind',
      'amount',
      'account',
      'category',
      'next',
      'frequency',
      'anchor',
      'intervalDays',
      'paused',
      'subscription',
      'notes',
      'reminderDays',
      'reminderMinute',
      'cancelled'
    ],
    'occurrences': ['id', 'rule', 'day', 'status', 'transactionId'],
    'deleted_records': ['id', 'source', 'title', 'removed', 'payload'],
    'subtasks': ['id', 'task', 'name', 'done'],
    'milestones': ['id', 'goal', 'name', 'done'],
    'settings': ['key', 'value'],
    'exercise_catalog': [
      'id',
      'name',
      'equipment',
      'unit',
      'guide_asset',
      'archived',
      'muscle_group',
      'image_asset',
      'catalog_key',
      'built_in',
      'favourite',
      'target_regions',
      'secondary_groups',
      'aliases',
      'tracking_type',
      'training_location',
      'movement_pattern'
    ],
    'exercise_alternatives': ['exercise', 'alternative'],
    'workout_templates': [
      'id',
      'name',
      'weekday',
      'banner_asset',
      'created',
      'description',
      'muscle_groups',
      'estimated_minutes',
      'training_location'
    ],
    'template_exercises': [
      'id',
      'template',
      'exercise',
      'position',
      'target_sets',
      'target_reps',
      'target_load',
      'rest_seconds'
    ],
    'workout_sessions': [
      'id',
      'template',
      'name',
      'weekday',
      'day',
      'banner_asset',
      'started',
      'ended',
      'active_exercise',
      'notes',
      'rest_until',
      'paused_at',
      'paused_set',
      'paused_ms',
      'rest_started',
      'rest_set',
      'rest_remaining',
      'description',
      'planned_minutes',
      'manual_key',
      'manual_mode',
      'location',
      'duration_seconds',
      'duration_estimated',
      'training_location',
      'replaces_gym_template'
    ],
    'workout_session_exercises': [
      'id',
      'session',
      'exercise',
      'position',
      'snapshot',
      'skipped',
      'replaced_by'
    ],
    'workout_sets': [
      'id',
      'session',
      'exercise',
      'set_no',
      'reps',
      'load',
      'elapsed_seconds',
      'started_at',
      'completed_at',
      'effort',
      'details',
      'manual'
    ],
    'body_measurements': [
      'id',
      'day',
      'chest',
      'waist',
      'left_arm',
      'right_arm',
      'shoulder',
      'thigh',
      'extra',
      'notes'
    ],
    'workout_schedule': [
      'weekday',
      'template',
      'rest',
      'home_template',
      'home_rest'
    ]
  };

  static const _workoutTables = [
    'workout_templates',
    'template_exercises',
    'workout_sessions',
    'workout_session_exercises',
    'workout_sets',
    'workout_schedule'
  ];

  static Future<void> _migrateWorkoutSchedule(DatabaseExecutor db) async {
    final templateTable = await db.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='workout_templates'");
    if (templateTable.isEmpty) return;
    final columns = await db.rawQuery('PRAGMA table_info(workout_templates)');
    if (!columns.any((row) => row['name'] == 'weekday')) {
      await db
          .execute('ALTER TABLE workout_templates ADD COLUMN weekday INTEGER');
      return;
    }
    await db.execute('''
      INSERT OR IGNORE INTO workout_schedule(weekday,template,rest)
      SELECT weekday,id,0 FROM workout_templates
      WHERE weekday BETWEEN 1 AND 7
      ORDER BY id
    ''');
  }

  static Future<void> _assertQuickIntegrity(DatabaseExecutor db) async {
    final result = await db.rawQuery('PRAGMA quick_check');
    final messages = result.map((row) => row.values.join(': ')).toList();
    if (messages.length != 1 || messages.single != 'ok') {
      throw StateError('PRAGMA quick_check: ${messages.join('; ')}');
    }
  }

  static Future<void> _assertForeignKeys(DatabaseExecutor db) async {
    final violations = await db.rawQuery('PRAGMA foreign_key_check');
    if (violations.isNotEmpty) {
      throw StateError(
          'PRAGMA foreign_key_check found ${violations.length} violation(s): $violations');
    }
  }

  Future<void> _verifyDatabaseIntegrity() async {
    try {
      await _assertQuickIntegrity(db);
      await _assertForeignKeys(db);
      integrityError = null;
    } catch (error, stackTrace) {
      integrityError = error.toString();
      debugPrint('XTrack database integrity check failed: $error\n$stackTrace');
    }
  }

  Future<void> _initializeAlarms() async {
    try {
      await alarms.init();
      await sync();
    } catch (error, stackTrace) {
      reminderError = error.toString();
      debugPrint('XTrack reminder initialization failed: $error\n$stackTrace');
      notifyListeners();
    }
  }

  static Future<void> repair(Database db) async {
    if (await _schemaNeedsRepair(db)) {
      await db.transaction((txn) => _repairSchema(txn));
    }
  }

  static Future<bool> _schemaNeedsRepair(DatabaseExecutor db) async {
    final existingTables =
        (await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'"))
            .map((row) => row['name'] as String)
            .toSet();
    if (!tables.every(existingTables.contains)) return true;
    final views =
        (await db.rawQuery("SELECT name FROM sqlite_master WHERE type='view'"))
            .map((row) => row['name'] as String)
            .toSet();
    if (!views.contains('ledger_entries')) return true;
    final ledgerSql = (await db.rawQuery(
            "SELECT sql FROM sqlite_master WHERE name='ledger_entries'"))
        .single['sql'];
    if (ledgerSql is! String || !ledgerSql.contains('WHERE existing=0'))
      return true;

    final requirements = [
      for (final entry in _requiredColumns.entries)
        for (final column in entry.value) (entry.key, column)
    ];
    final sqliteVersion =
        (await db.rawQuery('SELECT sqlite_version() AS version'))
            .single['version'] as String;
    final versionParts = sqliteVersion.split('.').map(int.parse).toList();
    final supportsTableValuedPragmas =
        versionParts[0] > 3 || (versionParts[0] == 3 && versionParts[1] >= 16);
    if (supportsTableValuedPragmas) {
      final values = List.filled(requirements.length, '(?,?)').join(',');
      final arguments = [
        for (final requirement in requirements) ...[
          requirement.$1,
          requirement.$2
        ]
      ];
      final missingColumns = await db.rawQuery('''
        WITH required(table_name,column_name) AS (VALUES $values)
        SELECT required.table_name,required.column_name
        FROM required
        LEFT JOIN pragma_table_info(required.table_name) AS actual
          ON lower(actual.name)=lower(required.column_name)
        WHERE actual.name IS NULL
      ''', arguments);
      if (missingColumns.isNotEmpty) return true;
    } else {
      for (final entry in _requiredColumns.entries) {
        final columns =
            (await db.rawQuery('PRAGMA table_info(${_quoted(entry.key)})'))
                .map((row) => (row['name'] as String).toLowerCase())
                .toSet();
        if (!entry.value
            .every((column) => columns.contains(column.toLowerCase()))) {
          return true;
        }
      }
    }
    return _workoutSchemaNeedsRepair(db);
  }

  static Future<void> _repairSchema(DatabaseExecutor db,
      {int version = schemaVersion}) async {
    await _assertQuickIntegrity(db);
    await _assertForeignKeys(db);
    final scheduleExisted = await _tableExists(db, 'workout_schedule');
    final scheduleBackupExists =
        await _tableExists(db, 'xtrack_workout_schedule_backup') ||
            await _tableExists(db, 'xtrack_workout_schedule_backup',
                temporary: true);
    await _ensureBaseTables(db, version);
    for (var v = 1; v < 18; v++) {
      if (v == 10) continue;
      await _applyAsset(db, v, repairOnly: true);
    }
    if (await _workoutSchemaNeedsRepair(db)) {
      await _migrateWorkoutTables(db);
    }
    await _applyAsset(db, 18);
    if (version >= 19) {
      await _applyAsset(db, 19);
      await _assignLegacyAccountCurrency(db);
      await _seedFinanceCategories(db);
    }
    if (version >= 20) {
      await _applyAsset(db, 20);
      await _assignBudgetCurrency(db);
    }
    if (version >= 21) await _applyAsset(db, 21);
    await _seedExerciseCatalog(db);
    await _backfillWorkoutSnapshots(db);
    if (!scheduleExisted && !scheduleBackupExists) {
      await _migrateWorkoutSchedule(db);
    }
    if (version >= 21)
      for (final entry in _requiredColumns.entries) {
        final columns = (await db.rawQuery('PRAGMA table_info(${entry.key})'))
            .map((row) => (row['name'] as String).toLowerCase())
            .toSet();
        final missing = entry.value
            .where((column) => !columns.contains(column.toLowerCase()))
            .toList();
        if (missing.isNotEmpty) {
          throw StateError(
              'Database schema repair could not add ${entry.key}: ${missing.join(', ')}');
        }
      }
    await _assertQuickIntegrity(db);
    await _assertForeignKeys(db);
  }

  static Future<void> _assignLegacyAccountCurrency(DatabaseExecutor db) =>
      db.execute("UPDATE accounts SET currency=COALESCE("
          "(SELECT value FROM settings WHERE key='currency'),'LKR') WHERE currency IS NULL");

  static Future<void> _assignBudgetCurrency(DatabaseExecutor db) => db.execute(
      "UPDATE budgets SET currency=COALESCE("
      "(SELECT value FROM settings WHERE key='currency'),'LKR') WHERE currency IS NULL");

  static Future<bool> _tableExists(DatabaseExecutor db, String table,
      {bool temporary = false}) async {
    final catalog = temporary ? 'sqlite_temp_master' : 'sqlite_master';
    final result = await db.rawQuery(
        "SELECT 1 FROM $catalog WHERE type='table' AND name=?", [table]);
    return result.isNotEmpty;
  }

  static String _quoted(String identifier) =>
      '"${identifier.replaceAll('"', '""')}"';

  static Future<void> _ensureBaseTables(
      DatabaseExecutor db, int throughVersion) async {
    for (var version = 1; version <= throughVersion; version++) {
      if (version == 10 || version == 17) continue;
      final sql = await rootBundle.loadString('assets/v$version.sql');
      for (var statement in sql
          .split(';')
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)) {
        final match = RegExp(
                r'^CREATE TABLE(?: IF NOT EXISTS)?\s+["`\[]?([A-Za-z_]\w*)',
                caseSensitive: false)
            .firstMatch(statement);
        if (match == null) continue;
        final table = match.group(1)!;
        if (await _tableExists(db, table)) continue;
        if (!RegExp(r'^CREATE TABLE IF NOT EXISTS\b', caseSensitive: false)
            .hasMatch(statement)) {
          statement = statement.replaceFirst(
              RegExp(r'^CREATE TABLE ', caseSensitive: false),
              'CREATE TABLE IF NOT EXISTS ');
        }
        await db.execute(statement);
      }
    }
  }

  static Future<bool> _workoutSchemaNeedsRepair(DatabaseExecutor db) async {
    final sessionColumns =
        await db.rawQuery('PRAGMA table_info(workout_sessions)');
    final setColumns = await db.rawQuery('PRAGMA table_info(workout_sets)');
    final sessionFields =
        sessionColumns.map((column) => column['name']).toSet();
    if (!sessionFields.containsAll([
          'manual_key',
          'manual_mode',
          'location',
          'duration_seconds',
          'duration_estimated'
        ]) ||
        !setColumns.any((row) => row['name'] == 'manual')) return true;
    final backups = [
      for (final table in _workoutTables) 'xtrack_${table}_backup'
    ];
    final placeholders = List.filled(backups.length, '?').join(',');
    for (final catalog in ['sqlite_master', 'sqlite_temp_master']) {
      final result = await db.rawQuery(
          "SELECT name FROM $catalog WHERE type='table' AND name IN ($placeholders)",
          backups);
      if (result.isNotEmpty) return true;
    }
    final templateColumns =
        await db.rawQuery('PRAGMA table_info("workout_templates")');
    final weekday =
        templateColumns.where((row) => row['name'] == 'weekday').firstOrNull;
    if (weekday == null || weekday['notnull'] == 1) return true;
    final indices = await db.rawQuery('PRAGMA index_list("workout_templates")');
    for (final index in indices.where((row) => row['unique'] == 1)) {
      final name = index['name'] as String;
      final details = await db.rawQuery('PRAGMA index_info(${_quoted(name)})');
      if (details.any((row) => row['name'] == 'weekday')) return true;
    }
    return false;
  }

  static Future<void> _migrateWorkoutTables(DatabaseExecutor db,
      {bool manualWorkouts = true}) async {
    const locationFields = {
      'workout_templates': ['training_location'],
      'workout_sessions': ['training_location', 'replaces_gym_template'],
      'workout_session_exercises': ['replaced_by'],
      'workout_schedule': ['home_template', 'home_rest'],
    };
    var preserveLocations = false;
    final rowsByTable = <String, List<Map<String, Object?>>>{};
    for (final table in _workoutTables) {
      final records = <String, Map<String, Object?>>{};
      final sources = [
        (table, false),
        ('xtrack_${table}_backup', false),
        ('xtrack_${table}_backup', true),
      ];
      for (final source in sources) {
        final (sourceName, temporary) = source;
        if (temporary && !await _tableExists(db, sourceName, temporary: true)) {
          continue;
        }
        if (!temporary && !await _tableExists(db, sourceName)) continue;
        final qualified =
            temporary ? 'temp.${_quoted(sourceName)}' : _quoted(sourceName);
        final sourceRows = await db
            .rawQuery('SELECT rowid AS "__xtrack_rowid", * FROM $qualified');
        for (final sourceRow in sourceRows) {
          final normalized = _normalizeWorkoutRow(table, sourceRow);
          final present = _workoutPresentFields(table, sourceRow);
          for (final column in locationFields[table] ?? const <String>[]) {
            if (sourceRow.containsKey(column)) {
              normalized[column] = sourceRow[column];
              present.add(column);
              preserveLocations = true;
            }
          }
          normalized['__present'] = present;
          final key = _workoutRecordKey(table, normalized);
          final existing = records[key];
          if (existing == null) {
            records[key] = normalized;
          } else {
            final existingPresent = existing['__present'] as Set<String>;
            final incomingPresent =
                normalized.remove('__present') as Set<String>;
            for (final entry in normalized.entries) {
              final current = existing[entry.key];
              final incoming = entry.value;
              if ((!existingPresent.contains(entry.key) &&
                      incomingPresent.contains(entry.key)) ||
                  current == null ||
                  (current is String &&
                      current.isEmpty &&
                      incoming is String &&
                      incoming.isNotEmpty)) {
                existing[entry.key] = incoming;
              }
            }
            existingPresent.addAll(incomingPresent);
          }
        }
      }
      rowsByTable[table] = records.values.toList();
    }

    const dropOrder = [
      'workout_sets',
      'workout_session_exercises',
      'workout_sessions',
      'template_exercises',
      'workout_schedule',
      'workout_templates'
    ];
    for (final table in dropOrder) {
      await db.execute('DROP TABLE IF EXISTS ${_quoted(table)}');
      final backup = 'xtrack_${table}_backup';
      await db.execute('DROP TABLE IF EXISTS ${_quoted(backup)}');
      await db.execute('DROP TABLE IF EXISTS temp.${_quoted(backup)}');
    }

    await db.execute('''
      CREATE TABLE workout_templates(
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        weekday INTEGER,
        banner_asset TEXT NOT NULL DEFAULT '',
        created INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        muscle_groups TEXT NOT NULL DEFAULT '',
        estimated_minutes INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE template_exercises(
        id INTEGER PRIMARY KEY,
        template INTEGER NOT NULL REFERENCES workout_templates(id) ON DELETE CASCADE,
        exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
        position INTEGER NOT NULL DEFAULT 0,
        target_sets INTEGER NOT NULL DEFAULT 3 CHECK(target_sets BETWEEN 1 AND 20),
        target_reps INTEGER NOT NULL DEFAULT 10 CHECK(target_reps BETWEEN 1 AND 100),
        target_load INTEGER NOT NULL DEFAULT 0 CHECK(target_load>=0),
        rest_seconds INTEGER NOT NULL DEFAULT 90 CHECK(rest_seconds>=0),
        UNIQUE(template,exercise)
      )
    ''');
    await db.execute('''
      CREATE TABLE workout_sessions(
        id INTEGER PRIMARY KEY,
        template INTEGER REFERENCES workout_templates(id) ON DELETE SET NULL,
        name TEXT NOT NULL,
        weekday INTEGER,
        day TEXT NOT NULL,
        banner_asset TEXT NOT NULL DEFAULT '',
        started INTEGER ${manualWorkouts ? '' : 'NOT NULL'},
        ended INTEGER,
        active_exercise INTEGER,
        notes TEXT NOT NULL DEFAULT '',
        rest_until INTEGER,
        paused_at INTEGER,
        paused_set INTEGER,
        paused_ms INTEGER NOT NULL DEFAULT 0,
        rest_started INTEGER,
        rest_set INTEGER,
        rest_remaining INTEGER,
        description TEXT NOT NULL DEFAULT '',
        planned_minutes INTEGER
        ${manualWorkouts ? '''
        , manual_key TEXT UNIQUE
        , manual_mode TEXT CHECK(manual_mode IN ('entire', 'selected'))
        , location TEXT
        , duration_seconds INTEGER CHECK(duration_seconds > 0)
        , duration_estimated INTEGER NOT NULL DEFAULT 0
        , CHECK((manual_key IS NULL AND started IS NOT NULL)
             OR (manual_key IS NOT NULL AND manual_mode IS NOT NULL
                 AND started IS NULL AND ended IS NULL))
        ''' : ''}
      )
    ''');
    await db.execute('''
      CREATE TABLE workout_session_exercises(
        id INTEGER PRIMARY KEY,
        session INTEGER NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
        exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
        position INTEGER NOT NULL DEFAULT 0,
        snapshot TEXT NOT NULL DEFAULT '',
        skipped INTEGER NOT NULL DEFAULT 0,
        UNIQUE(session,exercise)
      )
    ''');
    await db.execute('''
      CREATE TABLE workout_sets(
        id INTEGER PRIMARY KEY,
        session INTEGER NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
        exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
        set_no INTEGER NOT NULL,
        reps INTEGER ${manualWorkouts ? '' : 'NOT NULL'} CHECK(reps>0),
        load INTEGER ${manualWorkouts ? '' : 'NOT NULL'} DEFAULT 0 CHECK(load>=0),
        elapsed_seconds INTEGER ${manualWorkouts ? '' : 'NOT NULL'} DEFAULT 0 CHECK(elapsed_seconds>=0),
        started_at INTEGER,
        completed_at INTEGER,
        effort REAL,
        details TEXT NOT NULL DEFAULT '{}',
        ${manualWorkouts ? '''
        manual INTEGER NOT NULL DEFAULT 0 CHECK(manual IN (0, 1)),
        CHECK((manual = 0 AND reps IS NOT NULL AND load IS NOT NULL AND elapsed_seconds IS NOT NULL)
          OR (manual = 1 AND started_at IS NULL AND completed_at IS NULL AND elapsed_seconds IS NULL)),
        ''' : ''}
        UNIQUE(session,exercise,set_no)
      )
    ''');
    await db.execute('''
      CREATE TABLE workout_schedule(
        weekday INTEGER NOT NULL CHECK(weekday BETWEEN 1 AND 7),
        template INTEGER REFERENCES workout_templates(id) ON DELETE SET NULL,
        rest INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(weekday)
      )
    ''');

    if (preserveLocations) await _applyAsset(db, 18, repairOnly: true);
    for (final table in _workoutTables) {
      for (final row in rowsByTable[table]!) {
        final values = Map<String, Object?>.from(row)..remove('__present');
        if (!manualWorkouts && table == 'workout_sessions') {
          for (final column in [
            'manual_key',
            'manual_mode',
            'location',
            'duration_seconds',
            'duration_estimated'
          ]) {
            values.remove(column);
          }
        }
        if (!manualWorkouts && table == 'workout_sets') values.remove('manual');
        await db.insert(table, values);
      }
    }
    await db.execute(
        'CREATE INDEX IF NOT EXISTS workout_sessions_day ON workout_sessions(day,started)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS workout_sets_exercise ON workout_sets(exercise,session)');
    if (manualWorkouts) await _applyAsset(db, 15, repairOnly: true);
  }

  static Map<String, Object?> _normalizeWorkoutRow(
      String table, Map<String, Object?> source) {
    Object? value(List<String> aliases) {
      for (final alias in aliases) {
        if (source.containsKey(alias) && source[alias] != null) {
          return source[alias];
        }
      }
      return null;
    }

    int? integer(List<String> aliases) {
      final result = value(aliases);
      if (result is int) return result;
      if (result is num) return result.toInt();
      return result is String ? int.tryParse(result) : null;
    }

    String text(List<String> aliases, [String fallback = '']) =>
        value(aliases)?.toString() ?? fallback;

    final id = integer(['id']) ?? integer(['__xtrack_rowid']);
    if (table != 'workout_schedule' && id == null) {
      throw StateError('Cannot preserve a $table record without an identifier');
    }
    switch (table) {
      case 'workout_templates':
        return {
          'id': id,
          'name': text(['name', 'title']),
          'weekday': integer(['weekday', 'day_of_week']),
          'banner_asset': text([
            'banner_asset',
            'banner_image',
            'image_asset',
            'image_path',
            'hero_image',
            'image'
          ]),
          'created': integer(['created', 'created_at', 'timestamp']) ?? 0,
          'description': text(['description']),
          'muscle_groups': text(['muscle_groups']),
          'estimated_minutes':
              integer(['estimated_minutes', 'duration_minutes']) ?? 0,
        };
      case 'template_exercises':
        final template = integer(['template', 'template_id']);
        final exercise = integer(['exercise', 'exercise_id']);
        if (template == null || exercise == null) {
          throw StateError(
              'Cannot preserve a template_exercises record without template and exercise IDs');
        }
        return {
          'id': id,
          'template': template,
          'exercise': exercise,
          'position': integer(['position', 'order_index']) ?? 0,
          'target_sets': integer(['target_sets', 'sets']) ?? 3,
          'target_reps': integer(['target_reps', 'reps']) ?? 10,
          'target_load': integer(['target_load', 'load']) ?? 0,
          'rest_seconds': integer(['rest_seconds']) ?? 90,
        };
      case 'workout_sessions':
        final day = value(['day', 'date'])?.toString();
        if (day == null) {
          throw StateError(
              'Cannot preserve a workout_sessions record without its day');
        }
        final manualKey = value(['manual_key']) as String?;
        return {
          'id': id,
          'template': integer(['template', 'template_id']),
          'name': text(['name', 'title']),
          'weekday': source.containsKey('weekday')
              ? integer(['weekday'])
              : _weekdayFromDate(day),
          'day': day,
          'banner_asset': text([
            'banner_asset',
            'banner_image',
            'image_asset',
            'image_path',
            'hero_image',
            'image'
          ]),
          'started': manualKey == null
              ? integer(['started', 'started_at']) ?? 0
              : null,
          'ended': integer(['ended', 'ended_at']),
          'active_exercise': integer(['active_exercise']),
          'notes': text(['notes']),
          'rest_until': integer(['rest_until']),
          'paused_at': integer(['paused_at']),
          'paused_set': integer(['paused_set']),
          'paused_ms': integer(['paused_ms']) ?? 0,
          'rest_started': integer(['rest_started']),
          'rest_set': integer(['rest_set']),
          'rest_remaining': integer(['rest_remaining']),
          'description': text(['description']),
          'planned_minutes': integer(['planned_minutes']),
          'manual_key': manualKey,
          'manual_mode': value(['manual_mode']),
          'location': value(['location']),
          'duration_seconds': integer(['duration_seconds']),
          'duration_estimated': integer(['duration_estimated']) ?? 0,
        };
      case 'workout_session_exercises':
        final session = integer(['session', 'session_id']);
        final exercise = integer(['exercise', 'exercise_id']);
        if (session == null || exercise == null) {
          throw StateError(
              'Cannot preserve a workout_session_exercises record without session and exercise IDs');
        }
        return {
          'id': id,
          'session': session,
          'exercise': exercise,
          'position': integer(['position', 'order_index']) ?? 0,
          'snapshot': text(['snapshot']),
          'skipped': integer(['skipped']) ?? 0,
        };
      case 'workout_sets':
        final session = integer(['session', 'session_id']);
        final exercise = integer(['exercise', 'exercise_id']);
        final reps = integer(['reps']);
        final manual = integer(['manual']) ?? 0;
        if (session == null ||
            exercise == null ||
            (manual == 0 && (reps == null || reps < 1))) {
          throw StateError(
              'Cannot preserve a workout_sets record with invalid session, exercise, or reps');
        }
        final effort = value(['effort']);
        return {
          'id': id,
          'session': session,
          'exercise': exercise,
          'set_no': integer(['set_no', 'set_number']) ?? 1,
          'reps': reps,
          'load': manual == 0
              ? integer(['load', 'weight']) ?? 0
              : integer(['load', 'weight']),
          'elapsed_seconds':
              manual == 0 ? integer(['elapsed_seconds']) ?? 0 : null,
          'started_at': integer(['started_at']),
          'completed_at': integer(['completed_at']),
          'effort': effort is num
              ? effort.toDouble()
              : (effort is String ? double.tryParse(effort) : null),
          'details': value(['details'])?.toString() ?? '{}',
          'manual': manual,
        };
      case 'workout_schedule':
        final weekday = integer(['weekday', 'day_of_week']);
        if (weekday == null || weekday < 1 || weekday > 7) {
          throw StateError(
              'Cannot preserve a workout_schedule record without a valid weekday');
        }
        return {
          'weekday': weekday,
          'template': integer(['template', 'template_id']),
          'rest': integer(['rest', 'is_rest']) ?? 0,
        };
      default:
        throw StateError('Unsupported workout migration table: $table');
    }
  }

  static int? _weekdayFromDate(String day) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(day)) return null;
    return DateTime.tryParse(day)?.weekday;
  }

  static Set<String> _workoutPresentFields(
      String table, Map<String, Object?> source) {
    bool has(List<String> aliases) =>
        aliases.any((alias) => source.containsKey(alias));
    switch (table) {
      case 'workout_templates':
        return {
          if (has(['id', '__xtrack_rowid'])) 'id',
          if (has(['name', 'title'])) 'name',
          if (has(['weekday', 'day_of_week'])) 'weekday',
          if (has([
            'banner_asset',
            'banner_image',
            'image_asset',
            'image_path',
            'hero_image',
            'image'
          ]))
            'banner_asset',
          if (has(['created', 'created_at', 'timestamp'])) 'created',
          if (has(['description'])) 'description',
          if (has(['muscle_groups'])) 'muscle_groups',
          if (has(['estimated_minutes', 'duration_minutes']))
            'estimated_minutes',
        };
      case 'template_exercises':
        return {
          if (has(['id', '__xtrack_rowid'])) 'id',
          if (has(['template', 'template_id'])) 'template',
          if (has(['exercise', 'exercise_id'])) 'exercise',
          if (has(['position', 'order_index'])) 'position',
          if (has(['target_sets', 'sets'])) 'target_sets',
          if (has(['target_reps', 'reps'])) 'target_reps',
          if (has(['target_load', 'load'])) 'target_load',
          if (has(['rest_seconds'])) 'rest_seconds',
        };
      case 'workout_sessions':
        return {
          if (has(['id', '__xtrack_rowid'])) 'id',
          if (has(['template', 'template_id'])) 'template',
          if (has(['name', 'title'])) 'name',
          if (has(['weekday'])) 'weekday',
          if (has(['day', 'date'])) 'day',
          if (has([
            'banner_asset',
            'banner_image',
            'image_asset',
            'image_path',
            'hero_image',
            'image'
          ]))
            'banner_asset',
          if (has(['started', 'started_at'])) 'started',
          if (has(['ended', 'ended_at'])) 'ended',
          if (has(['active_exercise'])) 'active_exercise',
          if (has(['notes'])) 'notes',
          if (has(['rest_until'])) 'rest_until',
          if (has(['paused_at'])) 'paused_at',
          if (has(['paused_set'])) 'paused_set',
          if (has(['paused_ms'])) 'paused_ms',
          if (has(['rest_started'])) 'rest_started',
          if (has(['rest_set'])) 'rest_set',
          if (has(['rest_remaining'])) 'rest_remaining',
          if (has(['description'])) 'description',
          if (has(['planned_minutes'])) 'planned_minutes',
          if (has(['manual_key'])) 'manual_key',
          if (has(['manual_mode'])) 'manual_mode',
          if (has(['location'])) 'location',
          if (has(['duration_seconds'])) 'duration_seconds',
          if (has(['duration_estimated'])) 'duration_estimated',
        };
      case 'workout_session_exercises':
        return {
          if (has(['id', '__xtrack_rowid'])) 'id',
          if (has(['session', 'session_id'])) 'session',
          if (has(['exercise', 'exercise_id'])) 'exercise',
          if (has(['position', 'order_index'])) 'position',
          if (has(['snapshot'])) 'snapshot',
          if (has(['skipped'])) 'skipped',
        };
      case 'workout_sets':
        return {
          if (has(['id', '__xtrack_rowid'])) 'id',
          if (has(['session', 'session_id'])) 'session',
          if (has(['exercise', 'exercise_id'])) 'exercise',
          if (has(['set_no', 'set_number'])) 'set_no',
          if (has(['reps'])) 'reps',
          if (has(['load', 'weight'])) 'load',
          if (has(['elapsed_seconds'])) 'elapsed_seconds',
          if (has(['started_at'])) 'started_at',
          if (has(['completed_at'])) 'completed_at',
          if (has(['effort'])) 'effort',
          if (has(['details'])) 'details',
          if (has(['manual'])) 'manual',
        };
      case 'workout_schedule':
        return {
          if (has(['weekday', 'day_of_week'])) 'weekday',
          if (has(['template', 'template_id'])) 'template',
          if (has(['rest', 'is_rest'])) 'rest',
        };
      default:
        return {};
    }
  }

  static String _workoutRecordKey(String table, Map<String, Object?> row) {
    if (table == 'workout_schedule') {
      return row['weekday'].toString();
    }
    if (table == 'template_exercises') {
      return '${row['template']}:${row['exercise']}';
    }
    if (table == 'workout_session_exercises') {
      return '${row['session']}:${row['exercise']}';
    }
    if (table == 'workout_sets') {
      return '${row['session']}:${row['exercise']}:${row['set_no']}';
    }
    return row['id'].toString();
  }

  static Future<void> _applyAsset(DatabaseExecutor db, int version,
      {bool repairOnly = false}) async {
    if (version == 10 || version == 17) return;
    final sql = await rootBundle.loadString('assets/v$version.sql');
    for (var stmt
        in sql.split(';').map((s) => s.trim()).where((s) => s.isNotEmpty)) {
      final upper = stmt.toUpperCase();
      if (repairOnly) {
        final replayableInsert = version == 3 &&
            upper.startsWith('INSERT OR IGNORE INTO HABIT_SCHEDULES');
        if ((upper.startsWith('INSERT ') ||
                upper.startsWith('INSERT OR ') ||
                upper.startsWith('DELETE ')) &&
            !replayableInsert) {
          continue;
        }
      }
      final alter =
          RegExp(r'^ALTER TABLE (\w+) ADD COLUMN (\w+)\b', caseSensitive: false)
              .firstMatch(stmt);
      if (alter != null) {
        final table = alter.group(1)!, column = alter.group(2)!;
        if (!await _tableExists(db, table)) continue;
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
  String money(int cents, {String? currency}) {
    if (pref('hidden', '0') == '1') return '••••';
    final parts = decimal(cents).split('.');
    final grouped = parts.first
        .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
    return "${currency ?? pref('currency', 'LKR')} $grouped.${parts.last}";
  }

  Future<void> refresh() async {
    await db.transaction((t) async {
      await _observeWorkoutDay(t);
      await t.delete('deleted_records',
          where: 'removed<?', whereArgs: [dayKey(shift(DateTime.now(), -30))]);
    });
    final snapshot = await db.transaction((t) async {
      final records = {for (final name in tables) name: await t.query(name)};
      return (records, await t.query('ledger_entries'));
    });
    data = snapshot.$1;
    ledger = snapshot.$2;
    await _recordFinanceSnapshot();
    notifyListeners();
  }

  Future<void> sync() async {
    try {
      final enabled = pref('notifications', '0') == '1';
      await alarms.sync(data, enabled);
      if (enabled && pref('finance_notify_budget', '1') == '1')
        await _notifyBudgetThresholds();
      reminderError = null;
    } catch (e) {
      reminderError = 'Could not schedule reminders: $e';
    }
    notifyListeners();
  }

  Future<void> resumed() {
    final job = _pending.then((_) async {
      await refresh();
      if (pref('notifications', '0') == '1' || pref('body_notify', '0') == '1')
        await sync();
    });
    _pending = job.catchError((Object _) {});
    return job;
  }

  Future<void> write(Future<void> Function(Transaction) action,
      {bool reschedule = false}) {
    final job = _pending.then((_) async {
      await db.transaction(action);
      await refresh();
      if (reschedule) {
        await sync();
      } else if (pref('notifications', '0') == '1' &&
          pref('finance_notify_budget', '1') == '1') {
        try {
          await _notifyBudgetThresholds();
        } catch (e) {
          reminderError = 'Could not send budget notifications: $e';
          notifyListeners();
        }
      }
    });
    _pending = job.catchError((Object _) {});
    return job;
  }

  Future<void> saveFinance(RowData input, {int? id, int? actualBalance}) =>
      this._saveFinance(input, id: id, actualBalance: actualBalance);

  Future<void> setting(String key, String value) => write((t) async {
        await t.insert('settings', {'key': key, 'value': value},
            conflictAlgorithm: ConflictAlgorithm.replace);
      },
          reschedule: key == 'notifications' ||
              key == 'snooze' ||
              key.startsWith('finance_notify_'));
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
                  .contains(table) ||
              ['recurring', 'budgets', 'loans', 'goals'].contains(table));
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
        if (table == 'transactions')
          await _assertUnlinkedFinanceTransaction(t, id);
        if (table == 'goals' && rows.first['savingsAccount'] != null) {
          throw StateError('Savings goals retain their contribution history');
        }
        if (table == 'transactions' &&
            rows.first['activity'] == 'Balance adjustment') {
          throw StateError('Reconcile again to correct an adjustment');
        }
        if (table == 'transactions' &&
            (await t.query('transactions',
                    where: 'refundOf=?', whereArgs: [id], limit: 1))
                .isNotEmpty) {
          throw StateError(
              'Delete the linked refunds before deleting this purchase');
        }
        await t.delete(table, where: 'id=?', whereArgs: [id]);
        if (table == 'transactions') {
          for (final account in [
            rows.first['account'],
            rows.first['destination']
          ]) {
            final row = await _financeRow(t, 'accounts', account);
            if (row != null) await _ensureSavingsCovered(t, row);
          }
        }
      }, reschedule: true);
  Future<void> recover(RowData deleted) => write((t) async {
        final bundle = jsonDecode(deleted['payload']) as Map;
        for (final name in tables.where(bundle.containsKey)) {
          for (final row in bundle[name]) {
            if (name == 'transactions' && row['refundOf'] != null) {
              final purchase =
                  await _financeRow(t, 'transactions', row['refundOf']);
              final refunded = await _refundTotal(t, row['refundOf']);
              if (purchase == null ||
                  financeKind(purchase) != 'Expense' ||
                  (purchase['amount'] as int) <
                      refunded + (row['amount'] as int) ||
                  _financeOrder(purchase, Map<String, Object?>.from(row)) > 0) {
                throw StateError(
                    'This refund no longer matches an eligible purchase balance');
              }
            }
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
            ![3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21]
                .contains(backup['version']))
          throw const FormatException('Unsupported backup version');
        final records = backup['data'];
        if (backup['version'] < 21 && records is Map) {
          records['finance_snapshots'] = [];
        }
        if (backup['version'] < 20 && records is Map) {
          for (final table in [
            'savings_contributions',
            'deposit_events',
            'finance_plans'
          ]) {
            records[table] = [];
          }
        }
        if (backup['version'] < 19 && records is Map) {
          records['finance_subcategories'] = [];
          records['finance_templates'] = [];
        }
        if (backup['version'] < 18 && records is Map) {
          records['exercise_alternatives'] = [];
        }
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
        final legacySchedule = backup['version'] < 8 &&
            records is Map &&
            !records.containsKey('workout_schedule');
        if (legacySchedule) records['workout_schedule'] = [];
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
        if (legacySchedule) await _migrateWorkoutSchedule(t);
        await _seedExerciseCatalog(t);
        await _assignLegacyAccountCurrency(t);
        await _assignBudgetCurrency(t);
        await _seedFinanceCategories(t);
        await _backfillWorkoutSnapshots(t);
        await _validateRestoredFinance(t);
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
        await _seedExerciseCatalog(t);
        await _assignLegacyAccountCurrency(t);
        await _assignBudgetCurrency(t);
        await _seedFinanceCategories(t);
      }, reschedule: true);
}
