import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  test(
      'v18 keeps legacy schedule and history and persists independent home training',
      () async {
    final folder = await Directory.systemTemp.createTemp('xtrack-locations');
    final path = '${folder.path}/gym.sqlite';
    Future<Database> open(int version) => databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
          version: version,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
          onCreate: (db, version) => Store.migrate(db, 0, version),
          onUpgrade: Store.migrate,
          onOpen: (db) async {
            if (version == schemaVersion) await Store.repair(db);
          },
        ));
    var db = await open(17);
    addTearDown(() async {
      if (db.isOpen) await db.close();
      await folder.delete(recursive: true);
    });
    final weekday = DateTime.now().weekday;
    final gym = await db
        .insert('workout_templates', {'name': 'Gym push', 'created': 1});
    final original = await db.insert('exercise_catalog', {
      'name': 'Phase Six Chest Press',
      'equipment': 'Machine',
      'tracking_type': 'weight',
      'muscle_group': 'Chest',
      'image_asset': 'local/phase-six.webp',
    });
    await db.insert('template_exercises', {
      'template': gym,
      'exercise': original,
      'target_sets': 3,
      'target_load': 5000,
    });
    await db.insert('workout_schedule', {'weekday': weekday, 'template': gym});
    final legacyId = await db.insert('workout_sessions', {
      'template': gym,
      'name': 'Legacy session',
      'day': '2024-07-12',
      'started': 1000,
      'ended': 10000,
      'notes': 'Keep this',
    });
    final legacy = (await db.query('workout_sessions')).single;
    await db.close();

    db = await open(schemaVersion);
    final store = Store()..db = db;
    await store.refresh();
    final migrated = store.rows('workout_sessions').single;
    for (final key in legacy.keys) {
      expect(migrated[key], legacy[key], reason: key);
    }
    expect(actualWorkoutLocation(migrated), isNull);
    expect(store.scheduledRoutine(weekday, 'gym')?['id'], gym);
    expect(store.scheduledRoutine(weekday, 'home'), isNull);
    expect(
        store
            .rows('exercise_catalog')
            .firstWhere((row) => row['id'] == original)['image_asset'],
        'local/phase-six.webp');

    late int home;
    late int pushup;
    late int dumbbell;
    await store.write((t) async {
      home = await t.insert('workout_templates', {
        'name': 'Home push',
        'created': 2,
        'training_location': 'home',
      });
      pushup = await t.insert('exercise_catalog', {
        'name': 'Phase Six Push-Up',
        'equipment': 'Bodyweight',
        'unit': 'bodyweight',
        'tracking_type': 'reps',
        'training_location': 'both',
        'muscle_group': 'Chest',
      });
      dumbbell = await t.insert('exercise_catalog', {
        'name': 'Phase Six Flat Dumbbell Bench Press',
        'equipment': 'Dumbbell',
        'tracking_type': 'weight',
        'training_location': 'both',
        'muscle_group': 'Chest',
      });
      await t
          .insert('template_exercises', {'template': home, 'exercise': pushup});
      await setWorkoutAssignment(t, weekday,
          location: 'home', templateId: home);
      await setWorkoutAssignment(t, weekday % 7 + 1,
          location: 'home', templateId: home);
    });
    expect(store.scheduledRoutine(weekday, 'gym')?['id'], gym);
    expect(store.scheduledRoutine(weekday, 'home')?['id'], home);
    expect(store.scheduledRoutine(weekday % 7 + 1, 'home')?['id'], home);
    await store.write((t) =>
        setWorkoutAssignment(t, weekday % 7 + 1, location: 'home', rest: true));
    expect(store.workoutDay(weekday % 7 + 1)?['home_rest'], 1);
    await store.saveExerciseAlternatives(original, {dumbbell});
    final source = store
        .rows('exercise_catalog')
        .singleWhere((row) => row['id'] == original);
    List<RowData> suggestions() =>
        store.recommendedExercises(source, location: 'home');
    expect(suggestions().any((row) => row['id'] == dumbbell), isFalse);
    expect(suggestions().any((row) => row['id'] == pushup), isTrue);
    await store.saveHomeEquipment({'Dumbbells'});
    expect(suggestions().any((row) => row['id'] == dumbbell), isFalse);
    await store.saveHomeEquipment({'Dumbbells', 'Exercise bench'});
    expect(suggestions().first['id'], dumbbell);
    await store.saveExerciseAlternatives(original, {pushup});
    expect(suggestions().first['id'], pushup);
    expect(store.alternativesFor(original), {pushup});

    final records = WorkoutRecords(store);
    final live = await records.start(gym, location: 'gym');
    final set =
        store.rows('workout_sets').firstWhere((row) => row['session'] == live);
    await records.setTimer(live, set['id'] as int, complete: true);
    final completed =
        store.rows('workout_sets').singleWhere((row) => row['id'] == set['id']);
    await records.replaceExercise(live, original, pushup);
    expect(
        store
            .rows('template_exercises')
            .singleWhere((row) => row['template'] == gym)['exercise'],
        original);
    final preserved =
        store.rows('workout_sets').singleWhere((row) => row['id'] == set['id']);
    for (final key in completed.keys.where((key) => key != 'details')) {
      expect(preserved[key], completed[key], reason: key);
    }
    expect(preserved['exercise'], original);
    expect(preserved['load'], 5000);
    expect(
        store
            .rows('workout_sets')
            .where((row) => row['session'] == live && row['exercise'] == pushup)
            .map((row) => row['load']),
        [0, 0]);
    await records.finish(live, 'Temporary replacement');

    final second = await records.start(gym, location: 'gym');
    await records.replaceExercise(second, original, dumbbell, permanent: true);
    final saved = store
        .rows('template_exercises')
        .singleWhere((row) => row['template'] == gym);
    expect(saved['exercise'], dumbbell);
    expect(saved['target_load'], 0);
    await records.finish(second, '');

    final manual = await records.saveManual(
        ManualWorkoutInput(
          day: today,
          routineId: home,
          exercises: null,
          trainingLocation: 'home',
          replaceScheduledGym: true,
        ),
        requestKey: 'manual-home-phase6');
    final done = store
        .rows('workout_sessions')
        .singleWhere((row) => row['id'] == manual);
    expect(actualWorkoutLocation(done), 'home');
    expect(done['started'], isNull);
    expect(done['ended'], isNull);
    expect(workoutFulfillsAssignment(done, 'gym', gym), isTrue);
    expect(
        workoutFulfillsAssignment(
            {...done, 'replaces_gym_template': null}, 'gym', gym),
        isFalse);
    expect(workoutFulfillsAssignment(done, 'home', home), isTrue);

    final before = store.rows('workout_templates').length;
    final temporary =
        await records.start(null, location: 'home', temporaryPlan: [
      {
        'exercise': pushup,
        'position': 0,
        'target_sets': 2,
        'target_reps': 8,
        'target_load': 0,
        'rest_seconds': 60
      },
    ]);
    expect(store.rows('workout_templates').length, before);
    expect(
        store
            .rows('workout_sessions')
            .singleWhere((row) => row['id'] == temporary)['template'],
        isNull);
    await records.finish(temporary, '');

    await db.close();
    db = await open(schemaVersion);
    final reopened = Store()..db = db;
    await reopened.refresh();
    expect(reopened.scheduledRoutine(weekday, 'gym')?['id'], gym);
    expect(reopened.scheduledRoutine(weekday, 'home')?['id'], home);
    expect(reopened.alternativesFor(original), {pushup});
    expect(
        reopened.rows('workout_sessions').any((row) => row['id'] == legacyId),
        isTrue);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  testWidgets('a home routine can be created and edited in the routine library',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(380, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = Store();
    await tester.runAsync(() async {
      store.db =
          await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
      await Store.migrate(store.db, 0, schemaVersion);
      await store.refresh();
    });
    addTearDown(store.db.close);
    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: const MaterialApp(home: WorkoutRoutinesPage()),
    ));
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).hitTestable().last);
      await tester.pumpAndSettle();
    }

    await tap('Create routine');
    await tester.enterText(find.byType(TextFormField), 'Home strength');
    await tap('Continue');
    await tap('Home');
    await tap('Skip');
    final id = store.rows('workout_templates').single['id'];
    expect(store.rows('workout_templates').single['training_location'], 'home');
    await tap('Edit Routine');
    await tester.enterText(find.widgetWithText(TextFormField, 'Routine name'),
        'Home strength revised');
    await tap('Home');
    await tap('Gym and Home');
    await tester.scrollUntilVisible(find.text('Save Routine'), 200,
        scrollable: find.byType(Scrollable).first);
    await tap('Save Routine');
    final routine = store.rows('workout_templates').single;
    expect(routine['id'], id);
    expect(routine['name'], 'Home strength revised');
    expect(routine['training_location'], 'both');
  });

  testWidgets(
      'Home preview has a useful empty state and shows the assigned routine before starting',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = Store()..data = {for (final table in tables) table: []};
    final day = <String, dynamic>{
      'weekday': DateTime.now().weekday,
      'template': 1,
      'rest': 0
    };
    store.data['workout_schedule'] = [day];
    store.data['workout_templates'] = [
      {
        'id': 1,
        'name': 'Gym plan',
        'estimated_minutes': 0,
        'training_location': 'gym'
      },
      {
        'id': 2,
        'name': 'Home plan',
        'estimated_minutes': 0,
        'training_location': 'home'
      },
    ];
    store.data['template_exercises'] = [
      {'template': 1, 'exercise': 1, 'position': 0, 'target_sets': 3},
      {'template': 2, 'exercise': 2, 'position': 0, 'target_sets': 2},
    ];
    store.data['exercise_catalog'] = [
      {
        'id': 1,
        'name': 'Machine press',
        'equipment': 'Machine',
        'muscle_group': 'Chest'
      },
      {
        'id': 2,
        'name': 'Push-Up',
        'equipment': 'Bodyweight',
        'muscle_group': 'Chest'
      },
    ];
    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: const MaterialApp(home: Scaffold(body: GymDashboard())),
    ));
    Future<void> chooseHome() async {
      await tester.tap(find.text('Start workout'));
      await tester.pumpAndSettle();
      expect(find.text('Where are you working out today?'), findsOneWidget);
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
    }

    await chooseHome();
    expect(find.text('No home workout assigned for today.'), findsOneWidget);
    expect(find.text('Select an existing home routine'), findsOneWidget);
    await tester.tap(find.text('Build a temporary home workout'));
    await tester.pumpAndSettle();
    expect(find.text('Temporary home workout'), findsOneWidget);
    expect(find.textContaining('Push-Up'), findsOneWidget);
    expect(store.rows('workout_sessions'), isEmpty);
    expect(store.rows('workout_templates'), hasLength(2));

    await tester.pageBack();
    await tester.pumpAndSettle();
    day['home_template'] = 2;
    await chooseHome();
    expect(find.text('Home plan'), findsOneWidget);
    expect(find.text('2 planned sets'), findsOneWidget);
    expect(store.rows('workout_sessions'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'history and progress filter actual locations and count gym substitution',
      (tester) async {
    final store = Store()..data = {for (final table in tables) table: []};
    store.data['workout_schedule'] = [
      {'weekday': DateTime.now().weekday, 'template': 1}
    ];
    store.data['workout_sessions'] = [
      {
        'id': 1,
        'template': 1,
        'name': 'Gym entry',
        'day': today,
        'training_location': 'gym',
        'started': 1000,
        'ended': 11000
      },
      {
        'id': 2,
        'template': 2,
        'name': 'Home entry',
        'day': today,
        'training_location': 'home',
        'manual_key': 'home',
        'replaces_gym_template': 1
      },
      {
        'id': 3,
        'name': 'Unspecified entry',
        'day': today,
        'started': 1000,
        'ended': 2000
      },
    ];
    Future<void> mount(Widget child) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [storeProvider.overrideWith((_) => store)],
        child: MaterialApp(home: Scaffold(body: child)),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> selectHome() async {
      await tester.tap(find.text('All locations'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home').last);
      await tester.pumpAndSettle();
    }

    await mount(const GymHistory(header: SizedBox()));
    await selectHome();
    expect(find.text('Home entry'), findsOneWidget);
    expect(find.text('Gym entry'), findsNothing);
    expect(find.text('Unspecified entry'), findsNothing);

    store.data['workout_sessions']!.removeAt(0);
    await mount(const GymProgress(header: SizedBox()));
    expect(find.textContaining('Consistency · 1/1'), findsOneWidget);
    expect(find.text('Home: 1 workouts'), findsOneWidget);
    await selectHome();
    expect(find.text('1 workouts · 1 training days'), findsOneWidget);
    expect(find.text('Duration: Not Tracked'), findsOneWidget);
  });
}
