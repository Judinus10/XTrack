part of 'store.dart';

class ManualWorkoutInput {
  const ManualWorkoutInput({
    required this.day,
    required this.routineId,
    required this.exercises,
    this.sets = const {},
    this.notes = '',
    this.location = '',
    this.trainingLocation,
    this.replaceScheduledGym = false,
    this.durationSeconds,
    this.estimated = false,
  });

  final String day;
  final int? routineId;
  // Null means the entire routine was performed.
  final Set<int>? exercises;
  final Map<int, List<ManualWorkoutSet>> sets;
  final String notes, location;
  final String? trainingLocation;
  final bool replaceScheduledGym;
  final int? durationSeconds;
  final bool estimated;
}

class ManualWorkoutSet {
  const ManualWorkoutSet({this.reps, this.load});
  final int? reps, load;
}

class ManualWorkoutDuplicate implements Exception {
  const ManualWorkoutDuplicate();
}

class ManualWorkoutActive implements Exception {
  const ManualWorkoutActive(this.sessionId);
  final int sessionId;
}

extension ManualWorkoutRecords on WorkoutRecords {
  Future<int> saveManual(
    ManualWorkoutInput input, {
    required String requestKey,
    int? editingId,
    bool allowDuplicate = false,
  }) async {
    late int id;
    await store.write((t) async {
      if (requestKey.isEmpty)
        throw ArgumentError('Missing workout request key.');
      if (editingId == null) {
        final saved = await t.query('workout_sessions',
            columns: ['id'], where: 'manual_key=?', whereArgs: [requestKey]);
        if (saved.isNotEmpty) {
          id = saved.single['id'] as int;
          return;
        }
      }
      final original = editingId == null
          ? null
          : (await t.query('workout_sessions',
                  where: 'id=? AND manual_key IS NOT NULL',
                  whereArgs: [editingId]))
              .firstOrNull;
      if (editingId != null && original == null) {
        throw StateError('This manual workout is no longer available.');
      }
      if (original == null ||
          original['day'] != input.day ||
          original['template'] != input.routineId) {
        final active = (await t.query('workout_sessions',
                columns: ['id'],
                where: 'ended IS NULL AND manual_key IS NULL',
                orderBy: 'started DESC, id DESC',
                limit: 1))
            .firstOrNull;
        if (active != null) throw ManualWorkoutActive(active['id'] as int);
      }

      final date = DateTime.tryParse(input.day);
      if (date == null ||
          dayKey(date) != input.day ||
          date.isBefore(DateTime(1900)) ||
          input.day.compareTo(today) > 0) {
        throw ArgumentError('Select a workout date through today.');
      }
      if (input.durationSeconds != null && input.durationSeconds! <= 0) {
        throw ArgumentError('Enter a positive workout duration.');
      }

      final useSavedRoutine =
          original != null && input.routineId == original['template'];
      final routine = useSavedRoutine
          ? original
          : (await t.query('workout_templates',
                  where: 'id=?', whereArgs: [input.routineId]))
              .firstOrNull;
      if (routine == null)
        throw StateError('Select an existing workout routine.');
      if (input.trainingLocation != null &&
          (!trainingLocations.containsKey(input.trainingLocation) ||
              (!useSavedRoutine &&
                  !locationIncludes(
                      routineLocation(routine), input.trainingLocation!)))) {
        throw StateError(
            'Choose a routine available at this training location.');
      }
      final exercises = useSavedRoutine
          ? await t.query('workout_session_exercises',
              where: 'session=?',
              whereArgs: [editingId],
              orderBy: 'position,id')
          : await t.query('template_exercises',
              where: 'template=?',
              whereArgs: [input.routineId],
              orderBy: 'position,id');
      final available = exercises.map((row) => row['exercise'] as int).toSet();
      final performed = input.exercises ?? available;
      if (performed.isEmpty || !available.containsAll(performed)) {
        throw StateError('Select at least one exercise from this routine.');
      }
      for (final entry in input.sets.entries) {
        if (!performed.contains(entry.key) ||
            entry.value.any((set) =>
                (set.reps != null && set.reps! <= 0) ||
                (set.load != null && set.load! < 0))) {
          throw ArgumentError(
              'Check the detailed sets for the completed exercises.');
        }
      }

      if (!allowDuplicate &&
          (original == null ||
              original['day'] != input.day ||
              original['template'] != input.routineId)) {
        final duplicate = await t.query('workout_sessions',
            columns: ['id'],
            where:
                'day=? AND (ended IS NOT NULL OR manual_key IS NOT NULL) AND '
                '(template=? OR (template IS NULL AND name=?))',
            whereArgs: [input.day, input.routineId, routine['name']],
            limit: 1);
        if (duplicate.isNotEmpty) throw const ManualWorkoutDuplicate();
      }
      final record = <String, Object?>{
        'template': input.routineId,
        'name': routine['name'],
        'weekday': date.weekday,
        'day': input.day,
        'banner_asset': routine['banner_asset'],
        'description': routine['description'],
        'planned_minutes': useSavedRoutine
            ? routine['planned_minutes']
            : routine['estimated_minutes'],
        'notes': input.notes.trim(),
        'location': input.location.trim(),
        'training_location': input.trainingLocation,
        'replaces_gym_template': input.replaceScheduledGym &&
                original?['day'] == input.day &&
                input.trainingLocation == 'home' &&
                original?['replaces_gym_template'] != null
            ? original!['replaces_gym_template']
            : await _gymRoutineReplaced(
                t, date, input.trainingLocation, input.replaceScheduledGym),
        'manual_mode': input.exercises == null ? 'entire' : 'selected',
        'duration_seconds': input.durationSeconds,
        'duration_estimated':
            input.durationSeconds != null && input.estimated ? 1 : 0,
      };
      if (editingId == null) {
        id = await t
            .insert('workout_sessions', {...record, 'manual_key': requestKey});
      } else {
        id = editingId;
        await t
            .update('workout_sessions', record, where: 'id=?', whereArgs: [id]);
        await t.delete('workout_sets', where: 'session=?', whereArgs: [id]);
        if (!useSavedRoutine) {
          await t.delete('workout_session_exercises',
              where: 'session=?', whereArgs: [id]);
        }
      }
      for (final item in exercises) {
        final exerciseId = item['exercise'] as int;
        final skipped = performed.contains(exerciseId) ? 0 : 1;
        if (useSavedRoutine) {
          await t.update('workout_session_exercises', {'skipped': skipped},
              where: 'id=?', whereArgs: [item['id']]);
        } else {
          final exercise = (await t.query('exercise_catalog',
                  where: 'id=?', whereArgs: [exerciseId]))
              .single;
          await t.insert('workout_session_exercises', {
            'session': id,
            'exercise': exerciseId,
            'position': item['position'],
            'snapshot': jsonEncode(workoutSnapshot(exercise, item)),
            'skipped': skipped,
          });
        }
        for (final (index, set)
            in (input.sets[exerciseId] ?? const <ManualWorkoutSet>[]).indexed) {
          await t.insert('workout_sets', {
            'session': id,
            'exercise': exerciseId,
            'set_no': index + 1,
            'manual': 1,
            'reps': set.reps,
            'load': set.load,
            'elapsed_seconds': null,
          });
        }
      }
    });
    return id;
  }
}
