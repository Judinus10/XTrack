import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/core/metrics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DatabaseFactory factory;
  setUpAll(() {
    sqfliteFfiInit();
    factory = databaseFactoryFfi;
  });

  test('restarts, timers, all tracking types and historical snapshots',
      () async {
    final folder = await Directory.systemTemp.createTemp('xtrack-phase3');
    final path = '${folder.path}/workouts.sqlite';
    addTearDown(() => folder.delete(recursive: true));
    Future<Database> open() => factory.openDatabase(path,
        options: OpenDatabaseOptions(
          version: schemaVersion,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
          onCreate: (db, version) => Store.migrate(db, 0, version),
          onUpgrade: Store.migrate,
          onOpen: Store.repair,
        ));
    var db = await open();
    addTearDown(() async {
      if (db.isOpen) await db.close();
    });
    var store = Store()..db = db;
    var records = WorkoutRecords(store);
    final template = await db.insert('workout_templates', {
      'name': 'Test routine',
      'created': 1,
      'description': 'Original plan',
      'estimated_minutes': 40,
    });
    final types = ['weight', 'reps', 'assisted', 'duration', 'distance'];
    final exercises = <int>[];
    for (var i = 0; i < types.length; i++) {
      final id = await db.insert('exercise_catalog', {
        'name': 'Workout fixture ${types[i]}',
        'unit': i == 0 ? 'lb' : 'kg',
        'tracking_type': types[i],
        'muscle_group': 'Chest',
        'target_regions': '{"Chest":["Upper chest","Middle chest"]}',
      });
      exercises.add(id);
      await db.insert('template_exercises', {
        'template': template,
        'exercise': id,
        'position': i,
        'target_sets': i == 0 ? 2 : 1,
        'rest_seconds': 45,
      });
    }
    final started = DateTime(2026, 12, 1, 9).millisecondsSinceEpoch;
    int time(int seconds) => started + seconds * 1000;
    final starts = await Future.wait([
      records.start(template, timestamp: started),
      records.start(template, timestamp: started),
    ]);
    expect(starts.toSet(), hasLength(1));
    final id = starts.first;
    List<RowData> sets(int exercise) => store
        .rows('workout_sets')
        .where((row) => row['exercise'] == exercise)
        .toList()
      ..sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int));
    RowData session() => store.rows('workout_sessions').single;
    final first = sets(exercises[0]).first['id'] as int;
    final second = sets(exercises[0]).last['id'] as int;
    await records.changeSet(id, first, {'load': 2000, 'reps': 15});
    await records.changeSet(id, second, {'load': 2250, 'reps': 10});
    await records.setTimer(id, first, complete: false, timestamp: time(2));
    await records.pause(id, timestamp: time(12));
    expect(session()['paused_set'], first);
    expect(sets(exercises[0]).first['elapsed_seconds'], 10);
    store.dispose();
    await db.close();
    db = await open();
    store = Store()..db = db;
    records = WorkoutRecords(store);
    await store.refresh();
    expect(session()['paused_at'], time(12));
    expect(session()['active_exercise'], exercises[0]);
    expect(sets(exercises[0]).last['load'], 2250);
    await records.pause(id, timestamp: time(42));
    await records.setTimer(id, first, complete: true, timestamp: time(47));
    expect(sets(exercises[0]).first['elapsed_seconds'], 15);
    expect(session()['rest_until'], time(92));
    await records.rest(id, extraSeconds: 30, timestamp: time(50));
    expect(session()['rest_until'], time(122));
    await records.rest(id, timestamp: time(57));
    expect(workoutMetadata(sets(exercises[0]).first['details'])['rest_seconds'],
        10);
    await records.setTimer(id, second, complete: false, timestamp: time(57));
    await records.setTimer(id, second, complete: true, timestamp: time(67));
    await records.removeOrUndo(id, second, remove: false);
    expect(sets(exercises[0]).last['completed_at'], isNull);
    await records.setTimer(id, second, complete: true, timestamp: time(68));
    await records.addSet(id, exercises[0]);
    expect(sets(exercises[0]), hasLength(3));
    await records.removeOrUndo(id, sets(exercises[0]).last['id'] as int,
        remove: true);
    for (var i = 1; i < types.length; i++) {
      final exercise = exercises[i];
      final set = sets(exercise).single['id'] as int;
      await records.select(id, exercise, timestamp: time(80 + i));
      if (i == 1) {
        await records.select(id, exercise, skipped: true, timestamp: time(82));
        expect(
            store
                .rows('workout_session_exercises')
                .firstWhere((r) => r['exercise'] == exercise)['skipped'],
            1);
        await records.setTimer(id, set, complete: true, timestamp: time(83));
        expect(sets(exercise).single['completed_at'], isNull);
        await records.select(id, exercise, skipped: false, timestamp: time(84));
      }
      await records.changeSet(id, set, {
        'load': i == 2 ? 1200 : 0,
        'reps': 8,
        if (i >= 3)
          'details':
              jsonEncode({'manual_seconds': 45, if (i == 4) 'metres': 500}),
      });
      await records.setTimer(id, set, complete: true, timestamp: time(90 + i));
      expect(sets(exercise).single['completed_at'], time(90 + i));
      if (i >= 3) expect(sets(exercise).single['elapsed_seconds'], 45);
    }
    await records.finish(id, 'Kept notes', timestamp: time(120));
    await records.finish(id, 'Duplicate tap', timestamp: time(140));
    expect(session()['notes'], 'Kept notes');
    expect(workoutMilliseconds(session(), time(200), active: true), 90000);
    expect(workoutMilliseconds(session(), time(200)), 120000);
    await store.change('workout_templates', template,
        {'name': 'Changed', 'description': 'New plan'});
    await store.change(
        'exercise_catalog', exercises[0], {'unit': 'kg', 'name': 'Renamed'});
    final snapshot = workoutMetadata(store
        .rows('workout_session_exercises')
        .firstWhere((row) => row['exercise'] == exercises[0])['snapshot']);
    expect(snapshot['unit'], 'lb');
    expect(snapshot['name'], 'Workout fixture weight');
    expect(snapshot['rest_seconds'], 45);
    expect(session()['name'], 'Test routine');
    expect(session()['description'], 'Original plan');
    expect(
        sets(exercises[0]).fold<double>(
            0, (sum, row) => sum + workoutVolumeKg(row, snapshot)),
        closeTo(525 * 0.45359237, 0.0001));
    await records.changeSet(id, first, {'reps': 16}, historical: true);
    expect(sets(exercises[0]).first['reps'], 16);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    store.dispose();
  });

  test('volume uses completed conventional load without doubling dumbbells',
      () {
    const exercise = {
      'tracking_type': 'weight',
      'unit': 'kg',
      'equipment': 'Dumbbell'
    };
    final values = [
      {'load': 2000, 'reps': 15, 'completed_at': 1},
      {'load': 2000, 'reps': 13, 'completed_at': 2},
      {'load': 2250, 'reps': 10, 'completed_at': 3},
      {'load': 8000, 'reps': 20, 'completed_at': null},
    ];
    expect(
        values.fold<double>(
            0, (sum, set) => sum + workoutVolumeKg(set, exercise)),
        785);
    for (final type in ['reps', 'assisted', 'duration', 'distance']) {
      expect(
          workoutVolumeKg(values.first, {'unit': 'kg', 'tracking_type': type}),
          0);
    }
  });
}
