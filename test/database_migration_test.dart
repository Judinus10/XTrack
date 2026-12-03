import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DatabaseFactory factory;

  setUpAll(() {
    sqfliteFfiInit();
    factory = databaseFactoryFfi;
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

  test('upgrade from a workout schema without weekday preserves routines',
      () async {
    final db = await factory.openDatabase(inMemoryDatabasePath);
    try {
      await db.execute('''
        CREATE TABLE workout_templates(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          banner_asset TEXT NOT NULL DEFAULT '',
          created INTEGER NOT NULL
        )
      ''');
      await db.execute(
          'CREATE TABLE user_records(id INTEGER PRIMARY KEY, value TEXT)');
      await db.insert('workout_templates', {
        'id': 42,
        'name': 'Unscheduled routine',
        'banner_asset': 'local-image.jpg',
        'created': 123,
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
      expect(await db.query('workout_schedule'), isEmpty);
      expect((await db.query('user_records')).single['value'], 'keep');
    } finally {
      await db.close();
    }
  });

  test('upgrade copies only existing weekday assignments into schedule',
      () async {
    final db = await factory.openDatabase(inMemoryDatabasePath);
    try {
      await db.execute('''
        CREATE TABLE workout_templates(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          weekday INTEGER NOT NULL,
          banner_asset TEXT NOT NULL DEFAULT '',
          created INTEGER NOT NULL
        )
      ''');
      await db.insert('workout_templates', {
        'id': 12,
        'name': 'Monday routine',
        'weekday': 1,
        'created': 123,
      });

      await Store.migrate(db, 7, schemaVersion);

      expect(await db.query('workout_schedule'), [
        {'weekday': 1, 'template': 12, 'rest': 0}
      ]);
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
