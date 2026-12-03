import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/core/vault.dart';
import 'package:xtrack/main.dart';

class _ImageTestStore extends Store {
  @override
  Future<void> change(String table, int id, RowData fields) async {
    final row = rows(table).firstWhere((value) => value['id'] == id);
    row.addAll(fields);
    notifyListeners();
  }
}

Future<String> _writeTestImage(Directory directory, String name) async {
  final path = '${directory.path}${Platform.pathSeparator}$name.png';
  await File(path).writeAsBytes(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNQaPj/HwAFAgKfdqhGyQAAAABJRU5ErkJggg==',
    ),
  );
  return path;
}

void main() {
  Future<void> pumpGym(WidgetTester tester, Store store) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: const MaterialApp(
        home: Scaffold(body: SafeArea(child: GymDashboard())),
      ),
    ));
    await tester.pump();
  }

  testWidgets('exercise selection survives search and excludes existing rows',
      (tester) async {
    final store = Store()
      ..data = {
        'exercise_catalog': [
          for (final (id, name) in [
            (1, 'Bench Press'),
            (2, 'Cable Row'),
            (3, 'Squat')
          ])
            {'id': id, 'name': name, 'equipment': '', 'archived': 0},
        ],
      };
    Set<int>? result;
    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () async {
                        result = await Navigator.of(context).push<Set<int>>(
                          MaterialPageRoute(
                              builder: (_) =>
                                  const ExerciseLibrary(excluded: {3})),
                        );
                      },
                      child: const Text('Open picker'),
                    ),
                  ))),
    ));
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();
    expect(find.text('Squat'), findsNothing);
    await tester.tap(find.text('Bench Press'));
    await tester.enterText(find.byType(TextField), 'row');
    await tester.pumpAndSettle();
    expect(find.text('Bench Press'), findsNothing);
    await tester.tap(find.text('Cable Row'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.text('Add Selected'));
    await tester.pumpAndSettle();
    expect(result, {1, 2});
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'exercise and routine edits keep IDs and save on a compact screen',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = Store();
    late int template;
    await tester.runAsync(() async {
      sqfliteFfiInit();
      store.db =
          await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
      await Store.migrate(store.db, 0, schemaVersion);
      template = await store.db
          .insert('workout_templates', {'name': 'Push B', 'created': 20});
      await store.db
          .insert('workout_schedule', {'weekday': 1, 'template': template});
      final exercises = await store.db.query('exercise_catalog', limit: 2);
      for (var i = 0; i < exercises.length; i++) {
        await store.db.insert('template_exercises', {
          'template': template,
          'exercise': exercises[i]['id'],
          'position': i,
        });
      }
      await store.refresh();
    });
    addTearDown(store.db.close);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: MaterialApp(navigatorKey: navigator, home: const Scaffold()),
    ));

    Future<void> save(String label) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final button = find.widgetWithText(FilledButton, label);
      await tester.scrollUntilVisible(button, 250,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      if (button.hitTestable().evaluate().isEmpty) {
        await tester.drag(find.byType(ListView).first, const Offset(0, -200));
        await tester.pumpAndSettle();
      }
      await tester.tap(button.hitTestable());
      await tester.pump();
      await tester.pumpAndSettle();
    }

    navigator.currentState!
        .push<int>(MaterialPageRoute(builder: (_) => const ExerciseEditor()));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Exercise name'), 'My press');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await save('Save Exercise');
    final created = store
        .rows('exercise_catalog')
        .singleWhere((row) => row['name'] == 'My press');
    expect(created['built_in'], 0);

    navigator.currentState!.push<int>(
        MaterialPageRoute(builder: (_) => ExerciseEditor(exercise: created)));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Exercise name'),
        'My incline press');
    await save('Save Exercise');
    expect(
        store
            .rows('exercise_catalog')
            .singleWhere((row) => row['id'] == created['id'])['name'],
        'My incline press');

    navigator.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => WorkoutPlanPage(template)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit Routine'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Routine name'), 'Push B revised');
    final thursday = find.widgetWithText(FilterChip, 'Thursday');
    await tester.scrollUntilVisible(thursday, 150,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(thursday);
    await save('Save Routine');
    expect(
        store.rows('workout_templates').single,
        allOf(containsPair('id', template),
            containsPair('name', 'Push B revised')));
    expect(store.rows('workout_schedule').map((row) => row['weekday']),
        unorderedEquals([1, 4]));
    expect(
        store
            .rows('workout_schedule')
            .every((row) => row['template'] == template),
        isTrue);
    await tester.ensureVisible(find.byType(ReorderableListView));
    final before =
        store.rows('template_exercises').map((row) => row['id']).toList();
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorder(0, 2);
    await tester.pump();
    await tester.pumpAndSettle();
    final updated = [...store.rows('template_exercises')]
      ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
    expect(updated.map((row) => row['id']), before.reversed);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty Gym dashboard renders on a compact viewport',
      (tester) async {
    final store = Store()..data = {for (final table in tables) table: []};
    await pumpGym(tester, store);

    expect(tester.takeException(), isNull);
    expect(find.text('No workout assigned for today.'), findsOneWidget);
    expect(find.text('Create Workout Routine'), findsOneWidget);
    expect(find.text('Assign Workout'), findsOneWidget);
    expect(find.text('Browse Exercises'), findsOneWidget);
  });

  testWidgets('assigned workout and tabs render; exercise search works',
      (tester) async {
    final today = DateTime.now().weekday;
    final store = Store()
      ..data = {
        for (final table in tables) table: <RowData>[],
        'workout_schedule': [
          {'weekday': today, 'template': 3, 'rest': 0}
        ],
        'workout_templates': [
          {
            'id': 3,
            'name': 'Push A',
            'weekday': today,
            'banner_asset': '',
            'muscle_groups': 'Chest, Triceps',
            'estimated_minutes': 45,
          }
        ],
        'exercise_catalog': [
          {
            'id': 5,
            'name': 'Bench Press',
            'equipment': 'Barbell',
            'unit': 'kg',
            'muscle_group': 'Chest',
            'archived': 0,
          }
        ],
        'template_exercises': [
          {
            'id': 7,
            'template': 3,
            'exercise': 5,
            'position': 0,
            'target_sets': 3,
            'target_reps': 8,
            'target_load': 4000,
          }
        ],
      };
    await pumpGym(tester, store);

    expect(tester.takeException(), isNull);
    expect(find.text('Push A'), findsNWidgets(2));
    expect(find.text('Start workout'), findsOneWidget);

    await tester.tap(find.text('Exercises'));
    await tester.pumpAndSettle();
    expect(find.text('Bench Press'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'bench');
    await tester.pumpAndSettle();
    expect(find.text('Bench Press'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('History'));
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Workout history'), findsOneWidget);
    await tester.ensureVisible(find.text('Progress'));
    await tester.tap(find.text('Progress'));
    await tester.pumpAndSettle();
    expect(find.text('Exercise progress'), findsOneWidget);
    expect(find.text('Bench Press'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('active workout and summary pages render on a compact viewport',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now().millisecondsSinceEpoch;
    final store = Store()
      ..data = {
        for (final table in tables) table: <RowData>[],
        'workout_sessions': [
          {
            'id': 1,
            'template': 2,
            'name': 'Push A',
            'weekday': DateTime.now().weekday,
            'day': '2026-03-19',
            'banner_asset': '',
            'started': now,
            'ended': null,
            'active_exercise': 5,
            'rest_until': null,
          }
        ],
        'workout_session_exercises': [
          {'id': 3, 'session': 1, 'exercise': 5, 'position': 0}
        ],
        'workout_sets': [
          {
            'id': 4,
            'session': 1,
            'exercise': 5,
            'set_no': 1,
            'reps': 8,
            'load': 4000,
            'elapsed_seconds': 0,
            'started_at': now,
            'completed_at': null,
          }
        ],
        'exercise_catalog': [
          {
            'id': 5,
            'name': 'Bench Press',
            'equipment': 'Barbell',
            'unit': 'kg',
            'muscle_group': 'Chest',
            'archived': 0,
          }
        ],
      };

    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: const MaterialApp(home: WorkoutSessionPage(1)),
    ));
    await tester.pump();
    expect(find.text('Bench Press'), findsOneWidget);
    expect(find.text('Finish workout'), findsOneWidget);
    expect(tester.takeException(), isNull);

    store.data['workout_sessions']!.single['ended'] = now + 1000;
    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: const MaterialApp(home: WorkoutSummaryPage(1)),
    ));
    await tester.pump();
    expect(find.text('Workout summary'), findsOneWidget);
    expect(find.text('Session totals'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('exercise image picker supports preview cancellation',
      (tester) async {
    final directory = (await tester
        .runAsync(() => Directory.systemTemp.createTemp('xtrack-image-')))!;
    addTearDown(() async {
      await tester.runAsync(() => directory.delete(recursive: true));
    });
    final imagePath =
        (await tester.runAsync(() => _writeTestImage(directory, 'exercise')))!;

    final store = _ImageTestStore()
      ..data = {
        for (final table in tables) table: <RowData>[],
        'exercise_catalog': [
          {
            'id': 5,
            'name': 'Bench Press',
            'equipment': 'Barbell',
            'unit': 'kg',
            'muscle_group': 'Chest',
            'archived': 0,
            'image_asset': '',
          }
        ],
      };
    var acknowledged = false;
    var deleted = false;
    var pickerRequests = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Vault.device, (call) async {
      if (call.method == 'pickWorkoutImage') {
        pickerRequests++;
        return imagePath;
      }
      if (call.method == 'acknowledgeRecoveredWorkoutImage') {
        acknowledged = true;
        return true;
      }
      if (call.method == 'deleteWorkoutImage') {
        deleted = true;
        return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(Vault.device, null));

    await pumpGym(tester, store);
    await tester.tap(find.text('Exercises'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Exercise options'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Choose image'));
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pump();
    expect(pickerRequests, 1);
    expect(find.text('Preview image'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(store.rows('exercise_catalog').single['image_asset'], '');
    expect(deleted, isTrue);
    expect(acknowledged, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('camera permission denial can be retried', (tester) async {
    final directory = (await tester
        .runAsync(() => Directory.systemTemp.createTemp('xtrack-camera-')))!;
    addTearDown(() async {
      await tester.runAsync(() => directory.delete(recursive: true));
    });
    final imagePath =
        (await tester.runAsync(() => _writeTestImage(directory, 'camera')))!;

    final store = _ImageTestStore()
      ..data = {
        for (final table in tables) table: <RowData>[],
        'exercise_catalog': [
          {
            'id': 5,
            'name': 'Bench Press',
            'equipment': 'Barbell',
            'unit': 'kg',
            'muscle_group': 'Chest',
            'archived': 0,
            'image_asset': '',
          }
        ],
      };
    var cameraRequests = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Vault.device, (call) async {
      if (call.method == 'takeWorkoutImage') {
        cameraRequests++;
        if (cameraRequests == 1) {
          throw PlatformException(code: 'camera_permission_denied');
        }
        return imagePath;
      }
      if (call.method == 'acknowledgeRecoveredWorkoutImage') return true;
      if (call.method == 'deleteWorkoutImage') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(Vault.device, null));

    await pumpGym(tester, store);
    await tester.tap(find.text('Exercises'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Exercise options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo'));
    await tester.pumpAndSettle();
    expect(find.text('Camera permission required'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Retry'));
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pump();
    expect(find.text('Preview image'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(cameraRequests, 2);
    expect(store.rows('exercise_catalog').single['image_asset'], '');
    expect(tester.takeException(), isNull);
  });
}
