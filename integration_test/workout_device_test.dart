import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:xtrack/core/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('encrypted workout survives reopening Android storage',
      (tester) async {
    // Run against the separate application ID described in the Phase 3 report.
    expect(const bool.fromEnvironment('XTRACK_ISOLATED_DEVICE_TEST'), isTrue);
    await tester.runAsync(() async {
      final store = Store();
      await store.init();
      expect(await store.db.rawQuery('PRAGMA cipher_version'), isNotEmpty);
      expect(
          store.rows('workout_sessions').where((row) => row['ended'] == null),
          isEmpty);
      final started = DateTime.now().millisecondsSinceEpoch;
      final exercise = await store.db.insert('exercise_catalog', {
        'name': 'Android workout check $started',
        'tracking_type': 'weight',
        'unit': 'kg',
      });
      final routine = await store.db.insert('workout_templates', {
        'name': 'Android workout check $started',
        'created': started,
      });
      await store.db.insert('template_exercises', {
        'template': routine,
        'exercise': exercise,
        'rest_seconds': 75,
      });
      final records = WorkoutRecords(store);
      final id = await records.start(routine, timestamp: started);
      final set = store
          .rows('workout_sets')
          .firstWhere((row) => row['session'] == id)['id'] as int;
      await records.changeSet(id, set, {'load': 2250, 'reps': 13});
      await records.setTimer(id, set,
          complete: false, timestamp: started + 1000);
      await records.setTimer(id, set,
          complete: true, timestamp: started + 43000);
      await records.pause(id, timestamp: started + 50000);
      await store.db.close();
      final reopened = Store();
      await reopened.init();
      final session = reopened
          .rows('workout_sessions')
          .firstWhere((row) => row['id'] == id);
      expect(session['paused_at'], started + 50000);
      expect(session['rest_remaining'], 68000);
      expect(session['active_exercise'], exercise);
      final saved =
          reopened.rows('workout_sets').firstWhere((row) => row['id'] == set);
      expect(saved['elapsed_seconds'], 42);
      expect(saved['load'], 2250);
      expect(saved['reps'], 13);
      await WorkoutRecords(reopened)
          .finish(id, 'Device test', timestamp: started + 60000);
      expect(
          reopened
              .rows('workout_sessions')
              .firstWhere((row) => row['id'] == id)['ended'],
          started + 60000);
      expect(await reopened.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      await reopened.db.close();
    });
  });
}
