import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/main.dart';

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
}
