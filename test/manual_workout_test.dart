import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/main.dart';

Future<({int routine, int press, int row})> _seed(Database db) async {
  final routine = await db.insert('workout_templates', {
    'name': 'Push B',
    'created': 1,
    'banner_asset': 'local/routine.webp',
  });
  final press = await db.insert('exercise_catalog', {
    'name': 'Manual test press',
    'tracking_type': 'weight',
    'unit': 'kg',
    'image_asset': 'local/press.webp',
  });
  final row = await db.insert('exercise_catalog', {
    'name': 'Manual test row',
    'tracking_type': 'weight',
    'unit': 'kg',
  });
  for (final (position, exercise) in [press, row].indexed) {
    await db.insert('template_exercises', {
      'template': routine,
      'exercise': exercise,
      'position': position,
      'target_sets': 4,
      'target_reps': 12,
      'target_load': 8000,
    });
  }
  return (routine: routine, press: press, row: row);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  test(
      'upgrades v16, preserves tracked records, and saves and edits manual sessions',
      () async {
    final folder = await Directory.systemTemp.createTemp('xtrack-manual');
    final path = '${folder.path}/gym.sqlite';
    Future<Database> open(int version) => databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
          version: version,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
          onCreate: (db, version) => Store.migrate(db, 0, version),
          onUpgrade: Store.migrate,
        ));
    var db = await open(16);
    addTearDown(() async {
      if (db.isOpen) await db.close();
      await folder.delete(recursive: true);
    });
    final seed = await _seed(db);
    var store = Store()..db = db;
    final start = DateTime(2024, 12, 13, 10).millisecondsSinceEpoch;
    final tracked = await db.insert('workout_sessions', {
      'template': seed.routine,
      'name': 'Push B',
      'day': '2024-12-13',
      'started': start,
      'ended': start + 60000,
      'notes': 'Tracked notes',
      'banner_asset': 'local/routine.webp',
      'paused_ms': 1500,
    });
    for (final (position, exercise) in [seed.press, seed.row].indexed) {
      await db.insert('workout_session_exercises', {
        'session': tracked,
        'exercise': exercise,
        'position': position,
        'snapshot': '{"name":"Old name","image_asset":"local/press.webp"}',
      });
    }
    await db.insert('workout_sets', {
      'session': tracked,
      'exercise': seed.press,
      'set_no': 1,
      'reps': 10,
      'load': 6000,
      'elapsed_seconds': 1,
      'completed_at': start + 1000,
      'details': '{"rest_seconds":45}',
    });
    final oldSession = (await db.query('workout_sessions')).single;
    final oldSets = await db.query('workout_sets');
    final oldExercises = await db.query('workout_session_exercises');
    await db.close();

    db = await open(schemaVersion);
    store = Store()..db = db;
    await store.refresh();
    final records = WorkoutRecords(store);
    final upgradedSession = store.rows('workout_sessions').single;
    for (final entry in oldSession.entries) {
      expect(upgradedSession[entry.key], entry.value, reason: entry.key);
    }
    expect(
        store
            .rows('workout_session_exercises')
            .map((row) => {...row}..remove('replaced_by')),
        oldExercises);
    expect(store.rows('workout_sets').map((row) => {...row}..remove('manual')),
        oldSets);
    expect(store.rows('workout_templates').single['banner_asset'],
        'local/routine.webp');

    final full = ManualWorkoutInput(
      day: '2024-12-20',
      routineId: seed.routine,
      exercises: null,
      location: 'Gym',
    );
    final results = await Future.wait([
      records.saveManual(full, requestKey: 'full'),
      records.saveManual(full, requestKey: 'full'),
    ]);
    expect(results.first, results.last);
    final fullId = results.first;
    final summary = store
        .rows('workout_sessions')
        .singleWhere((row) => row['id'] == fullId);
    expect(isCompletedWorkout(summary), isTrue);
    expect(isActiveWorkout(summary), isFalse);
    expect(summary['started'], isNull);
    expect(summary['ended'], isNull);
    expect(summary['duration_seconds'], isNull);
    expect(summary['location'], 'Gym');
    expect(recordedWorkoutSeconds(summary), isNull);
    expect(
        store
            .rows('workout_session_exercises')
            .where((row) => row['session'] == fullId)
            .map((row) => row['skipped']),
        [0, 0]);
    expect(store.rows('workout_sets').where((row) => row['session'] == fullId),
        isEmpty);
    await expectLater(records.saveManual(full, requestKey: 'second'),
        throwsA(isA<ManualWorkoutDuplicate>()));
    final additionalId = await records.saveManual(full,
        requestKey: 'second', allowDuplicate: true);
    expect(additionalId, isNot(fullId));

    final active = await records.start(seed.routine);
    await expectLater(
      records.saveManual(full, requestKey: 'blocked', allowDuplicate: true),
      throwsA(isA<ManualWorkoutActive>()
          .having((error) => error.sessionId, 'session', active)),
    );
    await records.delete(active, historical: false);
    expect(store.rows('workout_sessions').any((row) => row['id'] == fullId),
        isTrue);
    final partial = ManualWorkoutInput(
      day: '2024-12-22',
      routineId: seed.routine,
      exercises: {seed.press},
      notes: 'Backdated',
      durationSeconds: 900,
      estimated: true,
      sets: {
        seed.press: const [
          ManualWorkoutSet(reps: 8, load: 3500),
          ManualWorkoutSet(reps: 6),
          ManualWorkoutSet(load: 5000),
          ManualWorkoutSet(),
        ]
      },
    );
    await records.saveManual(partial, editingId: fullId, requestKey: 'same-id');
    final edited = store
        .rows('workout_sessions')
        .singleWhere((row) => row['id'] == fullId);
    expect(edited['manual_key'], 'full');
    expect(edited['day'], '2024-12-22');
    expect(edited['notes'], 'Backdated');
    expect(edited['duration_seconds'], 900);
    expect(recordedWorkoutSeconds(edited), isNull);
    final manualSets = store
        .rows('workout_sets')
        .where((row) => row['session'] == fullId)
        .toList();
    expect(manualSets.map((row) => row['reps']), [8, 6, null, null]);
    expect(manualSets.map((row) => row['load']), [3500, null, 5000, null]);
    expect(manualSets.every(isCompletedWorkoutSet), isTrue);
    expect(
        manualSets.every((set) =>
            set['elapsed_seconds'] == null &&
            set['started_at'] == null &&
            set['completed_at'] == null),
        isTrue);
    final press = store
        .rows('exercise_catalog')
        .singleWhere((row) => row['id'] == seed.press);
    expect(
        manualSets.map((row) => workoutVolumeKg(row, press)), [280, 0, 0, 0]);
    expect(
        store.rows('workout_session_exercises').singleWhere((row) =>
            row['session'] == fullId && row['exercise'] == seed.row)['skipped'],
        1);
    await records.saveManual(
      ManualWorkoutInput(
          day: partial.day,
          routineId: seed.routine,
          exercises: {seed.press},
          durationSeconds: 1200,
          sets: partial.sets),
      editingId: fullId,
      requestKey: 'same-id',
    );

    await db.close();
    db = await open(schemaVersion);
    store = Store()..db = db;
    await store.refresh();
    final history = store
        .rows('workout_sessions')
        .where(isCompletedWorkout)
        .toList()
      ..sort(compareWorkoutHistory);
    expect(history.map((row) => row['id']), [fullId, additionalId, tracked]);
    expect(recordedWorkoutSeconds(history.first), 1200);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    await WorkoutRecords(store).delete(fullId, historical: true);
    expect(store.rows('workout_sets').where((row) => row['session'] == fullId),
        isEmpty);
    expect(store.rows('workout_sessions').any((row) => row['id'] == tracked),
        isTrue);
  });

  testWidgets(
      'compact Gym saves a manual workout with only the chosen exercise and set',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = Store();
    await tester.runAsync(() async {
      store.db =
          await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
      await Store.migrate(store.db, 0, schemaVersion);
      final seed = await _seed(store.db);
      await store.db.update('workout_templates', {'banner_asset': ''},
          where: 'id=?', whereArgs: [seed.routine]);
      await store.db.insert('workout_schedule', {
        'weekday': DateTime.now().weekday,
        'template': seed.routine,
      });
      await store.refresh();
    });
    addTearDown(store.db.close);
    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: const MaterialApp(home: Scaffold(body: GymDashboard())),
    ));
    expect(find.text('Start workout'), findsOneWidget);
    await tester.tap(find.text('Mark Workout as Done'));
    await tester.pumpAndSettle();
    expect(find.text(today), findsOneWidget);
    expect(find.text('Push B'), findsOneWidget);
    expect(find.text('Add completed set'), findsNothing);
    await tester.tap(find.text('Select completed exercises'));
    await tester.pumpAndSettle();
    FilledButton save() => tester
        .widget(find.widgetWithText(FilledButton, 'Save Completed Workout'));
    expect(save().onPressed, isNull);
    await tester.tap(find.text('Select All'));
    await tester.pumpAndSettle();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.text('Deselect All'));
    await tester.pumpAndSettle();
    expect(save().onPressed, isNull);
    await tester.tap(find.text('Manual test press'));
    await tester.pumpAndSettle();
    expect(save().onPressed, isNotNull);
    final details = find.text('Detailed sets (optional)');
    await tester.scrollUntilVisible(details, 150,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(details.hitTestable());
    await tester.pumpAndSettle();
    final addSet = find.text('Add completed set');
    await tester.scrollUntilVisible(addSet, 150,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(addSet.hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Reps'), '8');
    await tester.enterText(find.widgetWithText(TextFormField, 'Weight'), '25');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Completed Workout'));
    await tester.pumpAndSettle();
    final session = store.rows('workout_sessions').single;
    expect(session['manual_mode'], 'selected');
    expect(session['day'], today);
    expect(session['started'], isNull);
    final set = store.rows('workout_sets').single;
    expect(set['reps'], 8);
    expect(set['load'], 2500);
    expect(find.text('Duration: Not Tracked'), findsOneWidget);
    expect(find.text('Manual test row'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'manual attendance appears in progress, history and Home without fake metrics',
      (tester) async {
    final store = Store()..data = {for (final table in tables) table: []};
    final day = dayKey(DateTime.now());
    final routine = {'id': 1, 'name': 'Push B'};
    final definition = {
      'id': 10,
      'name': 'Press',
      'unit': 'kg',
      'tracking_type': 'weight'
    };
    store.data['workout_templates'] = [routine];
    store.data['workout_schedule'] = [
      {'weekday': DateTime.now().weekday, 'template': 1, 'rest': 0},
    ];
    store.data['exercise_catalog'] = [definition];
    store.data['workout_sessions'] = [
      {
        'id': 1,
        'template': 1,
        'name': 'Push B',
        'day': day,
        'manual_key': 'key',
        'manual_mode': 'entire',
        'location': 'Gym',
        'notes': 'Evening workout'
      },
      {
        'id': 2,
        'template': 1,
        'name': 'Push B',
        'day': day,
        'started': 100000,
        'ended': 700000
      },
    ];
    store.data['workout_session_exercises'] = [
      {'id': 1, 'session': 1, 'exercise': 10, 'position': 0, 'skipped': 0},
    ];
    Future<void> mount(Widget body) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [storeProvider.overrideWith((_) => store)],
        child: MaterialApp(home: Scaffold(body: body)),
      ));
      await tester.pumpAndSettle();
    }

    await mount(const GymProgress(header: SizedBox.shrink()));
    expect(find.text('2 workouts · 1 training days'), findsOneWidget);
    expect(find.text('10:00 active · 10:00 average'), findsOneWidget);
    expect(find.textContaining('Consistency · 1/1'), findsOneWidget);
    await mount(const ExerciseProgress(10));
    expect(find.text('1 session'), findsOneWidget);
    expect(find.text('Last trained $day'), findsOneWidget);
    expect(find.text('Personal records'), findsNothing);
    await mount(const GymHistory(header: SizedBox.shrink()));
    final manual = find.textContaining('Manually Recorded Workout');
    await tester.scrollUntilVisible(manual, 180,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Not Tracked'), findsOneWidget);
    await tester.tap(manual);
    await tester.pumpAndSettle();
    expect(find.text('Duration: Not Tracked'), findsOneWidget);
    expect(find.text('Location: Gym'), findsOneWidget);
    expect(find.text('Press'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await mount(const Dashboard());
    expect(find.text('2 workouts completed today'), findsOneWidget);
    expect(find.text('View today’s workout'), findsOneWidget);
    expect(find.text('Resume workout'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
