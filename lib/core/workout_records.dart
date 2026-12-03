part of 'store.dart';

Map<String, dynamic> workoutMetadata(Object? raw) {
  if (raw is! String || raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : {};
  } on FormatException {
    return {};
  }
}

String workoutTracking(RowData exercise) {
  final value = exercise['tracking_type'] as String?;
  if (value != null && value.isNotEmpty) return value;
  return exercise['unit'] == 'bodyweight' ? 'reps' : 'weight';
}

RowData workoutSnapshot(RowData exercise, [RowData? plan]) => {
      for (final field in [
        'name',
        'muscle_group',
        'target_regions',
        'secondary_groups',
        'equipment',
        'image_asset',
        'unit',
        'training_location',
        'movement_pattern',
      ])
        field: exercise[field],
      'tracking_type': workoutTracking(exercise),
      if (plan != null) ...{
        'target_sets': plan['target_sets'],
        'target_reps': plan['target_reps'],
        'target_load': plan['target_load'],
        'rest_seconds': plan['rest_seconds'],
      },
    };

Future<void> _backfillWorkoutSnapshots(DatabaseExecutor db) async {
  final missing = await db.rawQuery('''
    SELECT se.id AS snapshot_id, e.* FROM workout_session_exercises se
    JOIN exercise_catalog e ON e.id=se.exercise WHERE se.snapshot=''
  ''');
  for (final row in missing) {
    await db.update('workout_session_exercises',
        {'snapshot': jsonEncode(workoutSnapshot(row))},
        where: 'id=?', whereArgs: [row['snapshot_id']]);
  }
}

Future<void> _observeWorkoutDay(Transaction tx) async {
  final now = DateTime.now();
  final day = await tx
      .query('workout_schedule', where: 'weekday=?', whereArgs: [now.weekday]);
  final assignment = day.firstOrNull;
  for (final location in trainingLocations.keys) {
    final home = location == 'home';
    final template = assignment?[home ? 'home_template' : 'template'];
    final rest = assignment?[home ? 'home_rest' : 'rest'] == 1;
    final key = '${location}_schedule_${dayKey(now)}';
    if (!rest && template == null) {
      await tx.delete('settings', where: 'key=?', whereArgs: [key]);
    } else {
      await tx.insert('settings',
          {'key': key, 'value': rest ? 'rest' : 'training:$template'},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
}

int workoutMilliseconds(RowData session, int now, {bool active = false}) {
  final end = session['ended'] as int? ?? now;
  final start = session['started'] as int? ?? end;
  final paused = session['paused_at'] as int?;
  return (end -
          start -
          (active
              ? (session['paused_ms'] as int? ?? 0) +
                  (paused == null ? 0 : (end - paused).clamp(0, end))
              : 0))
      .clamp(0, 1 << 53);
}

bool isManualWorkout(RowData session) => session['manual_key'] != null;
bool isActiveWorkout(RowData session) =>
    session['ended'] == null && !isManualWorkout(session);
bool isCompletedWorkout(RowData session) => !isActiveWorkout(session);

int compareWorkoutHistory(RowData a, RowData b) {
  final date = (b['day'] as String).compareTo(a['day'] as String);
  if (date != 0) return date;
  final aEnd = a['ended'] as int?;
  final bEnd = b['ended'] as int?;
  if (aEnd != null && bEnd != null) {
    final finish = bEnd.compareTo(aEnd);
    if (finish != 0) return finish;
  }
  if (aEnd != null || bEnd != null) return aEnd != null ? -1 : 1;
  return (b['id'] as int).compareTo(a['id'] as int);
}

int? recordedWorkoutSeconds(RowData session, {int? now}) {
  if (isManualWorkout(session)) {
    return session['duration_estimated'] == 1
        ? null
        : session['duration_seconds'] as int?;
  }
  return workoutMilliseconds(
          session, now ?? DateTime.now().millisecondsSinceEpoch,
          active: true) ~/
      1000;
}

bool isCompletedWorkoutSet(RowData set) =>
    set['completed_at'] != null || set['manual'] == 1;

double? workoutLoadKg(RowData set, RowData exercise) {
  final load = set['load'] as int?;
  return load == null
      ? null
      : load / 100 * (exercise['unit'] == 'lb' ? 0.45359237 : 1);
}

double workoutVolumeKg(RowData set, RowData exercise) =>
    workoutTracking(exercise) == 'weight' &&
            exercise['unit'] != 'bodyweight' &&
            isCompletedWorkoutSet(set) &&
            set['load'] != null &&
            set['reps'] != null
        ? workoutLoadKg(set, exercise)! * (set['reps'] as int)
        : 0;

int workoutSetSeconds(RowData set, int now) {
  final started = set['started_at'] as int?;
  return (set['elapsed_seconds'] as int? ?? 0) +
      (started == null ? 0 : ((now - started) ~/ 1000).clamp(0, 1 << 31));
}

class WorkoutRecords {
  WorkoutRecords(this.store);
  final Store store;

  Future<int> start(int? templateId,
      {int? timestamp,
      String? location,
      bool replaceScheduledGym = false,
      List<RowData>? temporaryPlan}) async {
    late int id;
    await store.write((t) async {
      final active = await t.query('workout_sessions',
          where: 'ended IS NULL AND manual_key IS NULL',
          orderBy: 'started DESC, id DESC',
          limit: 1);
      if (active.isNotEmpty) {
        id = active.first['id'] as int;
        return;
      }
      final routine = templateId == null
          ? null
          : (await t.query('workout_templates',
                  where: 'id=?', whereArgs: [templateId]))
              .firstOrNull;
      final plan = temporaryPlan ??
          await t.query('template_exercises',
              where: 'template=?',
              whereArgs: [templateId],
              orderBy: 'position,id');
      if ((temporaryPlan == null && routine == null) || plan.isEmpty) {
        throw StateError('Add exercises to the routine before starting.');
      }
      if (location != null &&
          (!trainingLocations.containsKey(location) ||
              (routine != null &&
                  !locationIncludes(routineLocation(routine), location)))) {
        throw StateError(
            'This routine is unavailable at the selected location.');
      }
      final started = timestamp ?? DateTime.now().millisecondsSinceEpoch;
      final date = DateTime.fromMillisecondsSinceEpoch(started);
      id = await t.insert('workout_sessions', {
        'template': templateId,
        'name': routine?['name'] ?? 'Temporary home workout',
        'weekday': date.weekday,
        'day': dayKey(date),
        'banner_asset': routine?['banner_asset'] ?? '',
        'description': routine?['description'] ?? '',
        'planned_minutes': routine?['estimated_minutes'],
        'started': started,
        'training_location': location,
        'replaces_gym_template':
            await _gymRoutineReplaced(t, date, location, replaceScheduledGym),
        'active_exercise': plan.first['exercise'],
      });
      for (final item in plan) {
        final exerciseId = item['exercise'];
        final exercise = (await t.query('exercise_catalog',
                where: 'id=?', whereArgs: [exerciseId]))
            .single;
        await t.insert('workout_session_exercises', {
          'session': id,
          'exercise': exerciseId,
          'position': item['position'],
          'snapshot': jsonEncode(workoutSnapshot(exercise, item)),
        });
        for (var index = 1; index <= (item['target_sets'] as int); index++) {
          await t.insert('workout_sets', {
            'session': id,
            'exercise': exerciseId,
            'set_no': index,
            'reps': item['target_reps'],
            'load': item['target_load'],
          });
        }
      }
    });
    return id;
  }

  Future<void> replaceExercise(int sessionId, int original, int replacement,
          {bool permanent = false, int? timestamp}) =>
      _active(sessionId, (t, session, now) async {
        final item = (await t.query('workout_session_exercises',
                where: 'session=? AND exercise=? AND replaced_by IS NULL',
                whereArgs: [sessionId, original]))
            .firstOrNull;
        final exercise = (await t.query('exercise_catalog',
                where: 'id=? AND archived=0', whereArgs: [replacement]))
            .firstOrNull;
        final existing = await t.query('workout_session_exercises',
            columns: ['id'],
            where: 'session=? AND exercise=?',
            whereArgs: [sessionId, replacement]);
        if (item == null || exercise == null || existing.isNotEmpty) {
          throw StateError(
              'Choose an exercise that is available and not already in this workout.');
        }
        final snapshot = workoutMetadata(item['snapshot']);
        final oldSets = await t.query('workout_sets',
            where: 'session=? AND exercise=?',
            whereArgs: [sessionId, original]);
        final remaining =
            oldSets.where((set) => !isCompletedWorkoutSet(set)).length;
        final position = item['position'] as int;
        final reps = workoutTracking(exercise) == workoutTracking(snapshot)
            ? snapshot['target_reps'] as int? ?? 10
            : 10;
        final rest = snapshot['rest_seconds'] as int? ?? 90;
        if (permanent) {
          final template = session['template'];
          final conflict = await t.query('template_exercises',
              columns: ['id'],
              where: 'template=? AND exercise=?',
              whereArgs: [template, replacement]);
          if (conflict.isNotEmpty ||
              await t.update(
                      'template_exercises',
                      {
                        'exercise': replacement,
                        'target_load': 0,
                        'target_reps': reps
                      },
                      where: 'template=? AND exercise=?',
                      whereArgs: [template, original]) !=
                  1) {
            throw StateError(
                'The saved routine changed. Replace for this workout only or edit the routine.');
          }
        }
        await _stopSets(t, sessionId, now);
        await _settleRest(t, session, now);
        await t.delete('workout_sets',
            where:
                'session=? AND exercise=? AND completed_at IS NULL AND elapsed_seconds=0',
            whereArgs: [sessionId, original]);
        await t.update('workout_session_exercises',
            {'skipped': 1, 'replaced_by': replacement},
            where: 'id=?', whereArgs: [item['id']]);
        await t.rawUpdate(
            'UPDATE workout_session_exercises SET position=position+1 WHERE session=? AND position>?',
            [sessionId, position]);
        final plannedSets = remaining > 0 ? remaining : 1;
        await t.insert('workout_session_exercises', {
          'session': sessionId,
          'exercise': replacement,
          'position': position + 1,
          'snapshot': jsonEncode(workoutSnapshot(exercise, {
            'target_sets': plannedSets,
            'target_reps': reps,
            'target_load': 0,
            'rest_seconds': rest,
          })),
        });
        for (var number = 1; number <= plannedSets; number++) {
          await t.insert('workout_sets', {
            'session': sessionId,
            'exercise': replacement,
            'set_no': number,
            'reps': reps,
            'load': 0,
          });
        }
        await t.update('workout_sessions',
            {'active_exercise': replacement, 'paused_set': null},
            where: 'id=?', whereArgs: [sessionId]);
      }, timestamp: timestamp);

  Future<void> _active(
          int id, Future<void> Function(Transaction, RowData, int) action,
          {int? timestamp}) =>
      store.write((t) async {
        final session = (await t.query('workout_sessions',
                where: 'id=? AND ended IS NULL AND manual_key IS NULL',
                whereArgs: [id]))
            .firstOrNull;
        if (session != null)
          await action(
              t, session, timestamp ?? DateTime.now().millisecondsSinceEpoch);
      });

  Future<void> _stopSets(Transaction t, int session, int now) async {
    final running = await t.query('workout_sets',
        where: 'session=? AND started_at IS NOT NULL AND completed_at IS NULL',
        whereArgs: [session]);
    for (final row in running) {
      await t.update('workout_sets',
          {'started_at': null, 'elapsed_seconds': workoutSetSeconds(row, now)},
          where: 'id=?', whereArgs: [row['id']]);
    }
  }

  Future<void> _settleRest(Transaction t, RowData session, int now) async {
    final set = session['rest_set'];
    final started = session['rest_started'] as int?;
    if (set != null && started != null) {
      final row = (await t.query('workout_sets',
              where: 'id=? AND session=?', whereArgs: [set, session['id']]))
          .firstOrNull;
      if (row != null) {
        final details = workoutMetadata(row['details']);
        details['rest_seconds'] = (details['rest_seconds'] as int? ?? 0) +
            ((now - started) ~/ 1000).clamp(0, 1 << 31);
        await t.update('workout_sets', {'details': jsonEncode(details)},
            where: 'id=?', whereArgs: [set]);
      }
    }
    await t.update(
        'workout_sessions',
        {
          'rest_started': null,
          'rest_until': null,
          'rest_set': null,
          'rest_remaining': null,
        },
        where: 'id=?',
        whereArgs: [session['id']]);
  }

  Future<void> select(int id, int exercise, {bool? skipped, int? timestamp}) =>
      _active(id, (t, row, now) async {
        if (row['active_exercise'] != exercise || skipped == true) {
          await _stopSets(t, id, now);
        }
        if (skipped != null) {
          await t.update(
              'workout_session_exercises', {'skipped': skipped ? 1 : 0},
              where: 'session=? AND exercise=?', whereArgs: [id, exercise]);
        }
        await t.update(
            'workout_sessions',
            {
              'active_exercise': exercise,
              if (row['active_exercise'] != exercise || skipped == true)
                'paused_set': null
            },
            where: 'id=?',
            whereArgs: [id]);
      }, timestamp: timestamp);

  Future<void> setTimer(int id, int setId,
          {required bool complete, int? timestamp}) =>
      _active(id, (t, session, now) async {
        if (session['paused_at'] != null) return;
        final set = (await t.query('workout_sets',
                where: 'id=? AND session=? AND completed_at IS NULL',
                whereArgs: [setId, id]))
            .firstOrNull;
        if (set == null || set['exercise'] != session['active_exercise'])
          return;
        if (!complete && set['started_at'] != null) return;
        final exercise = (await t.query('workout_session_exercises',
                where: 'session=? AND exercise=?',
                whereArgs: [id, set['exercise']]))
            .single;
        if (exercise['skipped'] == 1) return;
        final snapshot = workoutMetadata(exercise['snapshot']);
        await _settleRest(t, session, now);
        await _stopSets(t, id, now);
        final rest = snapshot['rest_seconds'] as int? ?? 90;
        final details = workoutMetadata(set['details']);
        final manual = details['manual_seconds'] as int?;
        final timedSeconds = workoutSetSeconds(set, now);
        final elapsed = timedSeconds > 0 ? timedSeconds : manual ?? 0;
        final tracking = workoutTracking(snapshot);
        if (complete &&
            (tracking == 'duration' || tracking == 'distance') &&
            elapsed == 0) {
          throw StateError(
              'Start the timer or enter a duration before completing this set.');
        }
        await t.update(
            'workout_sets',
            complete
                ? {
                    'completed_at': now,
                    'started_at': null,
                    'elapsed_seconds': elapsed
                  }
                : {'started_at': now},
            where: 'id=?',
            whereArgs: [setId]);
        if (complete && rest > 0) {
          await t.update(
              'workout_sessions',
              {
                'rest_started': now,
                'rest_until': now + rest * 1000,
                'rest_set': setId,
              },
              where: 'id=?',
              whereArgs: [id]);
        }
      }, timestamp: timestamp);

  Future<void> rest(int id, {int extraSeconds = 0, int? timestamp}) =>
      _active(id, (t, session, now) async {
        final until = session['rest_until'] as int?;
        if (until == null || session['paused_at'] != null) return;
        if (extraSeconds <= 0) {
          await _settleRest(t, session, now);
        } else if (until > now) {
          await t.update(
              'workout_sessions', {'rest_until': until + extraSeconds * 1000},
              where: 'id=?', whereArgs: [id]);
        }
      }, timestamp: timestamp);

  Future<void> pause(int id, {int? timestamp}) =>
      _active(id, (t, session, now) async {
        final paused = session['paused_at'] as int?;
        if (paused == null) {
          final running = (await t.query('workout_sets',
                  columns: ['id'],
                  where:
                      'session=? AND started_at IS NOT NULL AND completed_at IS NULL',
                  whereArgs: [id],
                  limit: 1))
              .firstOrNull;
          await _stopSets(t, id, now);
          final until = session['rest_until'] as int?;
          final remaining = until == null ? 0 : (until - now).clamp(0, 1 << 53);
          await _settleRest(t, session, now);
          await t.update(
              'workout_sessions',
              {
                'paused_at': now,
                'paused_set': running?['id'],
                if (remaining > 0) ...{
                  'rest_remaining': remaining,
                  'rest_set': session['rest_set']
                },
              },
              where: 'id=?',
              whereArgs: [id]);
        } else {
          final remaining = session['rest_remaining'] as int?;
          final pausedSet = session['paused_set'];
          if (pausedSet != null) {
            await t.update('workout_sets', {'started_at': now},
                where: 'id=? AND session=? AND completed_at IS NULL',
                whereArgs: [pausedSet, id]);
          }
          await t.update(
              'workout_sessions',
              {
                'paused_at': null,
                'paused_set': null,
                'paused_ms': (session['paused_ms'] as int) +
                    (now - paused).clamp(0, 1 << 53),
                'rest_remaining': null,
                if (remaining != null) ...{
                  'rest_started': now,
                  'rest_until': now + remaining
                },
              },
              where: 'id=?',
              whereArgs: [id]);
        }
      }, timestamp: timestamp);

  Future<void> addSet(int id, int exercise) =>
      _active(id, (t, session, now) async {
        final rows = await t.query('workout_sets',
            where: 'session=? AND exercise=?',
            whereArgs: [id, exercise],
            orderBy: 'set_no DESC',
            limit: 1);
        final item = (await t.query('workout_session_exercises',
                where: 'session=? AND exercise=?', whereArgs: [id, exercise]))
            .firstOrNull;
        if (item == null) return;
        final last = rows.firstOrNull;
        final snapshot = workoutMetadata(item['snapshot']);
        await t.insert('workout_sets', {
          'session': id,
          'exercise': exercise,
          'set_no': (last?['set_no'] as int? ?? 0) + 1,
          'reps': last?['reps'] ?? snapshot['target_reps'] ?? 10,
          'load': last?['load'] ?? snapshot['target_load'] ?? 0,
        });
      });

  Future<void> changeSet(int id, int setId, RowData fields,
          {bool historical = false}) =>
      store.write((t) async {
        final session =
            (await t.query('workout_sessions', where: 'id=?', whereArgs: [id]))
                .firstOrNull;
        if (session == null ||
            isManualWorkout(session) ||
            isCompletedWorkout(session) != historical) return;
        await t.update('workout_sets', fields,
            where:
                'id=? AND session=?${historical ? ' AND completed_at IS NOT NULL' : ''}',
            whereArgs: [setId, id]);
      });

  Future<void> removeOrUndo(int id, int setId, {required bool remove}) =>
      _active(id, (t, session, now) async {
        if (session['rest_set'] == setId) await _settleRest(t, session, now);
        if (remove) {
          await t.delete('workout_sets',
              where: 'id=? AND session=?', whereArgs: [setId, id]);
        } else {
          final row = (await t.query('workout_sets',
                  where: 'id=? AND session=?', whereArgs: [setId, id]))
              .firstOrNull;
          if (row == null) return;
          final details = workoutMetadata(row['details'])
            ..remove('rest_seconds');
          await t.update('workout_sets',
              {'completed_at': null, 'details': jsonEncode(details)},
              where: 'id=? AND session=?', whereArgs: [setId, id]);
        }
      });

  Future<void> finish(int id, String notes, {int? timestamp}) =>
      _active(id, (t, session, now) async {
        await _stopSets(t, id, now);
        await _settleRest(t, session, now);
        final paused = session['paused_at'] as int?;
        await t.update(
            'workout_sessions',
            {
              'ended': now,
              'notes': notes,
              'paused_at': null,
              'paused_set': null,
              'paused_ms': (session['paused_ms'] as int? ?? 0) +
                  (paused == null ? 0 : (now - paused).clamp(0, 1 << 53)),
            },
            where: 'id=?',
            whereArgs: [id]);
      }, timestamp: timestamp);

  Future<void> delete(int id, {required bool historical}) =>
      store.write((t) async {
        final condition = historical
            ? '(ended IS NOT NULL OR manual_key IS NOT NULL)'
            : '(ended IS NULL AND manual_key IS NULL)';
        final rows = await t.query('workout_sessions',
            where: 'id=? AND $condition', whereArgs: [id]);
        if (rows.isEmpty) return;
        await t.delete('workout_sets', where: 'session=?', whereArgs: [id]);
        await t.delete('workout_session_exercises',
            where: 'session=?', whereArgs: [id]);
        await t.delete('workout_sessions', where: 'id=?', whereArgs: [id]);
      });
}
