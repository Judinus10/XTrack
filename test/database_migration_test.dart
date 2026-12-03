import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/store.dart';

Future<void> _createLegacyWorkoutTables(Database db,
    {required bool withWeekday}) async {
  await db.execute('''
    CREATE TABLE exercise_catalog(
      id INTEGER PRIMARY KEY,
      name TEXT NOT NULL UNIQUE,
      equipment TEXT NOT NULL DEFAULT '',
      unit TEXT NOT NULL DEFAULT 'kg',
      guide_asset TEXT NOT NULL DEFAULT '',
      archived INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE workout_templates(
      id INTEGER PRIMARY KEY,
      name TEXT NOT NULL,
      ${withWeekday ? 'weekday INTEGER NOT NULL UNIQUE,' : ''}
      banner_asset TEXT NOT NULL DEFAULT '',
      created INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE template_exercises(
      id INTEGER PRIMARY KEY, template INTEGER NOT NULL, exercise INTEGER NOT NULL,
      position INTEGER NOT NULL DEFAULT 0, target_sets INTEGER NOT NULL DEFAULT 3,
      target_reps INTEGER NOT NULL DEFAULT 10, target_load INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE workout_sessions(
      id INTEGER PRIMARY KEY, template INTEGER, name TEXT NOT NULL,
      weekday INTEGER NOT NULL, day TEXT NOT NULL, banner_asset TEXT NOT NULL DEFAULT '',
      started INTEGER NOT NULL, ended INTEGER, active_exercise INTEGER,
      notes TEXT NOT NULL DEFAULT ''
    )
  ''');
  await db.execute('''
    CREATE TABLE workout_session_exercises(
      id INTEGER PRIMARY KEY, session INTEGER NOT NULL, exercise INTEGER NOT NULL,
      position INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE workout_sets(
      id INTEGER PRIMARY KEY, session INTEGER NOT NULL, exercise INTEGER NOT NULL,
      set_no INTEGER NOT NULL, reps INTEGER NOT NULL, load INTEGER NOT NULL DEFAULT 0,
      elapsed_seconds INTEGER NOT NULL DEFAULT 0, started_at INTEGER, completed_at INTEGER
    )
  ''');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DatabaseFactory factory;

  setUpAll(() {
    sqfliteFfiInit();
    factory = databaseFactoryFfi;
  });

  test('v14 catalog keeps legacy IDs, assignments and archived selections',
      () async {
    final db = await factory.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute('PRAGMA foreign_keys=ON');
    await Store.migrate(db, 0, 13);
    final legacy = (await db.query('exercise_catalog',
            where: 'name=?', whereArgs: ['Barbell Bench Press']))
        .single;
    final exercise = legacy['id'] as int;
    await db.update('exercise_catalog',
        {'unit': 'lb', 'archived': 1, 'image_asset': 'user-bench.webp'},
        where: 'id=?', whereArgs: [exercise]);
    final routine = await db
        .insert('workout_templates', {'name': 'Push B', 'created': 123});
    await db.insert('template_exercises',
        {'template': routine, 'exercise': exercise, 'target_load': 8000});
    await db.insert('workout_schedule', {'weekday': 2, 'template': routine});
    await db.insert('workout_schedule', {'weekday': 5, 'template': routine});

    await Store.migrate(db, 13, schemaVersion);
    final imported =
        await db.query('exercise_catalog', where: 'catalog_key IS NOT NULL');
    expect(imported, hasLength(368));
    final bench = imported
        .singleWhere((row) => row['catalog_key'] == 'flat-barbell-bench-press');
    expect(bench, containsPair('id', exercise));
    expect(bench, containsPair('name', 'Barbell Bench Press'));
    expect(bench, containsPair('unit', 'lb'));
    expect(bench, containsPair('archived', 1));
    expect(bench, containsPair('image_asset', 'user-bench.webp'));
    final chin = imported.singleWhere((row) => row['catalog_key'] == 'chin-up');
    final regions = jsonDecode(chin['target_regions'] as String) as Map;
    expect(regions.keys, containsAll(['Back', 'Biceps']));
    expect((await db.query('template_exercises')).single,
        containsPair('target_load', 8000));
    expect((await db.query('template_exercises')).single,
        containsPair('rest_seconds', 90));
    expect(await db.query('workout_schedule'), hasLength(2));

    await db.update('exercise_catalog', {'name': 'My bench', 'favourite': 1},
        where: 'id=?', whereArgs: [exercise]);
    await Store.repair(db);
    await Store.migrate(db, schemaVersion, schemaVersion);
    final reseeded =
        await db.query('exercise_catalog', where: 'catalog_key IS NOT NULL');
    expect(reseeded, hasLength(368));
    expect(reseeded.singleWhere((row) => row['id'] == exercise),
        containsPair('name', 'My bench'));
    expect(reseeded.singleWhere((row) => row['id'] == exercise),
        containsPair('favourite', 1));
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
      'fresh install creates the complete schema and body measurement CRUD works',
      () async {
    final db = await factory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: (database, version) => Store.migrate(database, 0, version),
        onUpgrade: Store.migrate,
        onOpen: Store.repair,
      ),
    );
    try {
      final created = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      expect(created.map((row) => row['name']), containsAll(tables));
      expect(await db.query('workout_schedule'), isEmpty);
      final exercises = await db.query('exercise_catalog');
      expect(
        exercises.map((row) => row['muscle_group']).toSet(),
        containsAll([
          'Chest',
          'Back',
          'Shoulders',
          'Biceps',
          'Triceps',
          'Forearms',
          'Legs',
          'Abs and Core',
          'Cardio',
          'Full Body',
          'Mobility',
        ]),
      );

      final columns = await db.rawQuery('PRAGMA table_info(body_measurements)');
      expect(
        columns.map((row) => row['name']),
        containsAll([
          'id',
          'day',
          'chest',
          'waist',
          'left_arm',
          'right_arm',
          'shoulder',
          'thigh'
        ]),
      );

      await db.insert('body_measurements', {
        'day': '2026-12-01',
        'chest': 98.5,
        'waist': 82.0,
        'left_arm': 32.0,
        'right_arm': 32.5,
        'shoulder': 110.0,
        'thigh': 55.0,
      });
      await db.update(
        'body_measurements',
        {'waist': 81.5},
        where: 'day=?',
        whereArgs: ['2026-12-01'],
      );
      expect((await db.query('body_measurements')).single['waist'], 81.5);
      expect(
        await db.delete('body_measurements',
            where: 'day=?', whereArgs: ['2026-12-01']),
        1,
      );
    } finally {
      await db.close();
    }
  });

  test('upgrade from version 5 preserves existing account records', () async {
    final directory =
        await Directory.systemTemp.createTemp('xtrack-migration-');
    final path = '${directory.path}${Platform.pathSeparator}upgrade.db';
    try {
      final oldDb = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 5,
          onCreate: (database, version) => Store.migrate(database, 0, version),
        ),
      );
      await oldDb.insert('accounts', {
        'name': 'Personal cash',
        'type': 'Cash',
        'opening': 12500,
        'icon': 'Wallet',
        'color': 'Green',
      });
      await oldDb.close();

      final upgraded = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: schemaVersion,
          onCreate: (database, version) => Store.migrate(database, 0, version),
          onUpgrade: Store.migrate,
          onOpen: Store.repair,
        ),
      );
      try {
        expect(
          (await upgraded.query(
            'accounts',
            where: 'name=?',
            whereArgs: ['Personal cash'],
          ))
              .single['opening'],
          12500,
        );
        expect(await upgraded.query('body_measurements'), isEmpty);
      } finally {
        await upgraded.close();
      }
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test(
      'production upgrade from the shipped version 6 schema preserves all workout data',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('xtrack-v6-migration-');
    final path = '${directory.path}${Platform.pathSeparator}upgrade.db';
    try {
      final oldDb = await factory.openDatabase(path);
      await Store.migrate(oldDb, 0, 5);
      await oldDb.execute('''
        ALTER TABLE personal_logs ADD COLUMN minute INTEGER;
        ALTER TABLE personal_logs ADD COLUMN logged_at INTEGER;
        ALTER TABLE measurements ADD COLUMN measured_at INTEGER;
      ''');
      await oldDb.execute('''
        CREATE TABLE exercise_catalog(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL UNIQUE,
          equipment TEXT NOT NULL DEFAULT '',
          unit TEXT NOT NULL DEFAULT 'kg',
          archived INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await oldDb.execute('''
        CREATE TABLE workout_templates(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          created INTEGER NOT NULL
        )
      ''');
      await oldDb.execute('''
        CREATE TABLE template_exercises(
          id INTEGER PRIMARY KEY,
          template INTEGER NOT NULL REFERENCES workout_templates(id) ON DELETE CASCADE,
          exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
          position INTEGER NOT NULL DEFAULT 0,
          target_sets INTEGER NOT NULL DEFAULT 3,
          target_reps INTEGER NOT NULL DEFAULT 10,
          UNIQUE(template,exercise)
        )
      ''');
      await oldDb.execute('''
        CREATE TABLE workout_sessions(
          id INTEGER PRIMARY KEY,
          template INTEGER REFERENCES workout_templates(id) ON DELETE SET NULL,
          name TEXT NOT NULL,
          day TEXT NOT NULL,
          started INTEGER NOT NULL,
          ended INTEGER,
          notes TEXT NOT NULL DEFAULT ''
        )
      ''');
      await oldDb.execute('''
        CREATE TABLE workout_session_exercises(
          id INTEGER PRIMARY KEY,
          session INTEGER NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
          exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
          position INTEGER NOT NULL DEFAULT 0,
          UNIQUE(session,exercise)
        )
      ''');
      await oldDb.execute('''
        CREATE TABLE workout_sets(
          id INTEGER PRIMARY KEY,
          session INTEGER NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
          exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
          set_no INTEGER NOT NULL,
          reps INTEGER NOT NULL CHECK(reps>0),
          load INTEGER NOT NULL DEFAULT 0 CHECK(load>=0),
          effort REAL,
          UNIQUE(session,exercise,set_no)
        )
      ''');
      await oldDb.insert('accounts', {
        'name': 'Preserved account',
        'type': 'Cash',
        'opening': 12345,
        'icon': 'Wallet',
        'color': 'Green',
      });
      await oldDb.insert('exercise_catalog', {
        'id': 5,
        'name': 'Legacy custom exercise',
        'equipment': 'Dumbbell',
      });
      await oldDb.insert('workout_templates', {
        'id': 42,
        'name': 'Unscheduled legacy routine',
        'created': 123,
      });
      await oldDb.insert('template_exercises', {
        'id': 9,
        'template': 42,
        'exercise': 5,
        'position': 2,
        'target_sets': 4,
        'target_reps': 8,
      });
      await oldDb.insert('workout_sessions', {
        'id': 21,
        'template': 42,
        'name': 'Historical workout',
        'day': '2026-01-05',
        'started': 1000,
        'ended': 2000,
        'notes': 'Keep this note',
      });
      await oldDb.insert('workout_session_exercises', {
        'id': 31,
        'session': 21,
        'exercise': 5,
        'position': 2,
      });
      await oldDb.insert('workout_sets', {
        'id': 41,
        'session': 21,
        'exercise': 5,
        'set_no': 1,
        'reps': 8,
        'load': 1200,
        'effort': 8.5,
      });
      await oldDb.insert('personal_logs', {
        'kind': 'water',
        'day': '2026-01-05',
        'name': 'Water',
        'quantity': 1,
        'minute': 44,
        'logged_at': 9876,
      });
      await oldDb.insert('measurements', {
        'day': '2026-01-05',
        'weight': 70000,
        'measured_at': 9877,
      });
      await oldDb.execute('PRAGMA user_version=6');
      await oldDb.close();

      final upgraded = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: schemaVersion,
          onUpgrade: Store.migrate,
          onOpen: Store.repair,
        ),
      );
      try {
        expect((await upgraded.rawQuery('PRAGMA user_version')).single.values,
            [schemaVersion]);
        expect(
          (await upgraded.query('accounts',
                  where: 'name=?', whereArgs: ['Preserved account']))
              .single['opening'],
          12345,
        );
        final routine = (await upgraded.query('workout_templates')).single;
        expect(routine['id'], 42);
        expect(routine['weekday'], isNull);
        expect(routine['banner_asset'], '');
        expect(routine['description'], '');
        expect(routine['muscle_groups'], '');
        expect(routine['estimated_minutes'], 0);
        final legacyExercise = (await upgraded
                .query('exercise_catalog', where: 'id=?', whereArgs: [5]))
            .single;
        expect(legacyExercise['name'], 'Legacy custom exercise');
        expect(legacyExercise['image_asset'], '');
        expect(await upgraded.query('workout_schedule'), isEmpty);
        final plan = (await upgraded.query('template_exercises')).single;
        expect(plan['position'], 2);
        expect(plan['target_sets'], 4);
        expect(plan['target_reps'], 8);
        expect(plan['target_load'], 0);
        expect((await upgraded.query('workout_sessions')).single['weekday'], 1);
        expect((await upgraded.query('workout_sessions')).single['notes'],
            'Keep this note');
        expect((await upgraded.query('workout_session_exercises')).single['id'],
            31);
        expect((await upgraded.query('workout_sets')).single['effort'], 8.5);
        expect((await upgraded.query('workout_sets')).single['load'], 1200);
        expect(
            (await upgraded.query('personal_logs')).single['logged_at'], 9876);
        expect(
            (await upgraded.query('measurements')).single['measured_at'], 9877);
        expect(await upgraded.query('body_measurements'), isEmpty);
        expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        expect((await upgraded.rawQuery('PRAGMA quick_check')).single.values,
            ['ok']);
      } finally {
        await upgraded.close();
      }
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('repair merges interrupted persistent backups and can be repeated',
      () async {
    final db = await factory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: (database, version) => Store.migrate(database, 0, version),
        onUpgrade: Store.migrate,
        onOpen: Store.repair,
      ),
    );
    try {
      await db.insert('workout_templates', {
        'id': 1,
        'name': 'Primary routine',
        'created': 100,
      });
      await db.execute('''
        CREATE TABLE xtrack_workout_templates_backup(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          created INTEGER NOT NULL,
          image_path TEXT,
          description TEXT,
          muscle_groups TEXT,
          estimated_minutes INTEGER
        )
      ''');
      await db.insert('xtrack_workout_templates_backup', {
        'id': 1,
        'name': 'Primary routine',
        'created': 100,
        'image_path': 'local/merged-banner.webp',
      });
      await db.insert('xtrack_workout_templates_backup', {
        'id': 2,
        'name': 'Interrupted routine',
        'created': 200,
        'image_path': 'local/banner.webp',
        'description': 'Preserve backup row',
        'muscle_groups': 'Back',
        'estimated_minutes': 45,
      });
      await db.execute('''
        CREATE TEMP TABLE xtrack_workout_templates_backup(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          created INTEGER NOT NULL,
          image_path TEXT
        )
      ''');
      await db.execute('''
        INSERT INTO temp.xtrack_workout_templates_backup
        (id,name,created,image_path)
        VALUES(3,'Temporary backup routine',300,'local/temp-banner.webp')
      ''');
      await db.insert('workout_schedule', {
        'weekday': 2,
        'template': 1,
        'rest': 0,
      });

      await Store.repair(db);
      await Store.repair(db);

      expect(await db.query('workout_templates', orderBy: 'id'), [
        {
          'id': 1,
          'name': 'Primary routine',
          'weekday': null,
          'banner_asset': 'local/merged-banner.webp',
          'created': 100,
          'description': '',
          'muscle_groups': '',
          'estimated_minutes': 0,
          'training_location': 'gym',
        },
        {
          'id': 2,
          'name': 'Interrupted routine',
          'weekday': null,
          'banner_asset': 'local/banner.webp',
          'created': 200,
          'description': 'Preserve backup row',
          'muscle_groups': 'Back',
          'estimated_minutes': 45,
          'training_location': 'gym',
        },
        {
          'id': 3,
          'name': 'Temporary backup routine',
          'weekday': null,
          'banner_asset': 'local/temp-banner.webp',
          'created': 300,
          'description': '',
          'muscle_groups': '',
          'estimated_minutes': 0,
          'training_location': 'gym',
        },
      ]);
      expect((await db.query('workout_schedule')).single['template'], 1);
      expect(
        await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE name='xtrack_workout_templates_backup'"),
        isEmpty,
      );
      expect(
        await db.rawQuery(
            "SELECT name FROM sqlite_temp_master WHERE name='xtrack_workout_templates_backup'"),
        isEmpty,
      );
    } finally {
      await db.close();
    }
  });

  test('upgrade from a workout schema without weekday preserves routines',
      () async {
    final db = await factory.openDatabase(inMemoryDatabasePath);
    try {
      await _createLegacyWorkoutTables(db, withWeekday: false);
      await db.execute('''
        CREATE TABLE workout_schedule(
          weekday INTEGER PRIMARY KEY, template INTEGER, rest INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute(
          'CREATE TABLE user_records(id INTEGER PRIMARY KEY, value TEXT)');
      await db.insert('exercise_catalog', {
        'id': 5,
        'name': 'Existing custom exercise',
        'equipment': 'Dumbbell',
      });
      await db.insert('workout_templates', {
        'id': 42,
        'name': 'Unscheduled routine',
        'banner_asset': 'local-image.jpg',
        'created': 123,
      });
      await db.insert('workout_schedule', {
        'weekday': 3,
        'template': 42,
        'rest': 0,
      });
      await db.insert('template_exercises', {
        'id': 9,
        'template': 42,
        'exercise': 5,
        'position': 0,
        'target_sets': 3,
        'target_reps': 8,
        'target_load': 1200,
      });
      await db.insert('workout_sessions', {
        'id': 21,
        'template': 42,
        'name': 'Previous workout',
        'weekday': 2,
        'day': '2026-01-05',
        'started': 1000,
        'ended': 2000,
      });
      await db.insert('workout_session_exercises', {
        'id': 31,
        'session': 21,
        'exercise': 5,
        'position': 0,
      });
      await db.insert('workout_sets', {
        'id': 41,
        'session': 21,
        'exercise': 5,
        'set_no': 1,
        'reps': 8,
        'load': 1200,
        'elapsed_seconds': 30,
        'completed_at': 2000,
      });
      await db.insert('user_records', {'id': 7, 'value': 'keep'});

      await Store.migrate(db, 7, schemaVersion);

      final routine =
          (await db.query('workout_templates', where: 'id=?', whereArgs: [42]))
              .single;
      expect(routine['name'], 'Unscheduled routine');
      expect(routine['banner_asset'], 'local-image.jpg');
      expect(routine['created'], 123);
      expect(routine['weekday'], isNull);
      expect(await db.query('workout_schedule'), [
        {
          'weekday': 3,
          'template': 42,
          'rest': 0,
          'home_template': null,
          'home_rest': 0
        }
      ]);
      expect(
          (await db.query('template_exercises')).single['target_load'], 1200);
      expect((await db.query('workout_sessions')).single['ended'], 2000);
      expect((await db.query('workout_session_exercises')).single['id'], 31);
      expect((await db.query('workout_sets')).single['elapsed_seconds'], 30);
      expect(
        (await db.query('exercise_catalog', where: 'id=?', whereArgs: [5]))
            .single['name'],
        'Existing custom exercise',
      );
      expect((await db.query('user_records')).single['value'], 'keep');
    } finally {
      await db.close();
    }
  });

  test('upgrade copies only existing weekday assignments into schedule',
      () async {
    final db = await factory.openDatabase(inMemoryDatabasePath);
    try {
      await _createLegacyWorkoutTables(db, withWeekday: true);
      await db.insert('exercise_catalog', {
        'id': 5,
        'name': 'Existing exercise',
      });
      await db.insert('workout_templates', {
        'id': 12,
        'name': 'Monday routine',
        'weekday': 1,
        'created': 123,
      });
      await Store.migrate(db, 7, schemaVersion);

      expect(await db.query('workout_schedule'), [
        {
          'weekday': 1,
          'template': 12,
          'rest': 0,
          'home_template': null,
          'home_rest': 0
        }
      ]);
      expect(await db.query('workout_templates'), hasLength(1));
    } finally {
      await db.close();
    }
  });

  test('current-version repair restores a missing table and is repeatable',
      () async {
    final db = await factory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: (database, version) => Store.migrate(database, 0, version),
        onUpgrade: Store.migrate,
        onOpen: Store.repair,
      ),
    );
    try {
      await db.insert('accounts', {
        'name': 'Keep this account',
        'type': 'Cash',
        'opening': 900,
        'icon': 'Wallet',
        'color': 'Green',
      });
      await db.execute('DROP TABLE body_measurements');
      await db.execute('ALTER TABLE accounts DROP COLUMN maturityMinute');

      await Store.repair(db);
      await Store.repair(db);

      expect(
        (await db.query(
          'accounts',
          where: 'name=?',
          whereArgs: ['Keep this account'],
        ))
            .single['opening'],
        900,
      );
      expect(
        (await db.rawQuery('PRAGMA table_info(body_measurements)'))
            .map((row) => row['name']),
        containsAll([
          'day',
          'chest',
          'waist',
          'left_arm',
          'right_arm',
          'shoulder',
          'thigh'
        ]),
      );
      expect(
        (await db.rawQuery('PRAGMA table_info(accounts)'))
            .map((row) => row['name']),
        contains('maturityMinute'),
      );
      await db
          .insert('body_measurements', {'day': '2026-12-02', 'waist': 80.0});
      expect((await db.query('body_measurements')).single['waist'], 80.0);
    } finally {
      await db.close();
    }
  });
}
