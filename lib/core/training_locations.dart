part of 'store.dart';

const trainingLocations = {'gym': 'Gym', 'home': 'Home'};
const routineLocations = {...trainingLocations, 'both': 'Gym and Home'};
const homeEquipmentOptions = [
  'Dumbbells',
  'Barbell',
  'Weight plates',
  'Resistance bands',
  'Exercise bench',
  'Pull-up bar',
  'Dip bars',
  'Ab roller',
  'Kettlebell',
  'Skipping rope',
  'Exercise mat',
];

String? actualWorkoutLocation(RowData row) {
  final location = row['training_location'] ??
      (row['location'] as String?)?.trim().toLowerCase();
  return trainingLocations.containsKey(location) ? location as String : null;
}

String routineLocation(RowData row) =>
    row['training_location'] as String? ?? 'gym';
bool locationIncludes(String classification, String location) =>
    classification == location || classification == 'both';

String exerciseLocation(RowData row) {
  final saved = row['training_location'] as String?;
  if (routineLocations.containsKey(saved)) return saved!;
  final kit = exerciseNameKey(row['equipment'] as String? ?? '');
  return {
    'machine',
    'cable',
    'smith machine',
    'treadmill',
    'exercise bike',
    'stationary bike'
  }.contains(kit)
      ? 'gym'
      : 'both';
}

Set<String> requiredHomeEquipment(RowData row) {
  final kit = exerciseNameKey(row['equipment'] as String? ?? '');
  final name = exerciseNameKey(row['name'] as String? ?? '');
  const known = {
    'dumbbell': 'Dumbbells',
    'dumbbells': 'Dumbbells',
    'barbell': 'Barbell',
    'weight plate': 'Weight plates',
    'weight plates': 'Weight plates',
    'resistance band': 'Resistance bands',
    'resistance bands': 'Resistance bands',
    'bench': 'Exercise bench',
    'exercise bench': 'Exercise bench',
    'pull up bar': 'Pull-up bar',
    'dip bars': 'Dip bars',
    'ab roller': 'Ab roller',
    'kettlebell': 'Kettlebell',
    'skipping rope': 'Skipping rope',
    'jump rope': 'Skipping rope',
    'exercise mat': 'Exercise mat',
  };
  return {
    if (!{'', 'none', 'bodyweight', 'body weight'}.contains(kit))
      known[kit] ?? 'Other: ${row['equipment']}',
    if (kit == 'barbell') 'Weight plates',
    if (RegExp(r'\b(bench|incline|decline)\b').hasMatch(name) &&
        (kit == 'dumbbell' || kit == 'barbell' || kit == 'bodyweight'))
      'Exercise bench',
    if (RegExp(r'\b(pull up|chin up|hanging)\b').hasMatch(name) &&
        kit != 'machine')
      'Pull-up bar',
    if (RegExp(r'\bdips?\b').hasMatch(name) &&
        !name.contains('bench') &&
        kit != 'machine')
      'Dip bars',
    if (name.contains('jump rope') || name.contains('skipping rope'))
      'Skipping rope',
  };
}

Set<String> missingHomeEquipment(RowData exercise, Set<String> available) {
  final keys = available.map(exerciseNameKey).toSet();
  return requiredHomeEquipment(exercise)
      .where((item) => !keys.contains(exerciseNameKey(item)))
      .toSet();
}

String exerciseMovement(RowData exercise) {
  final saved = (exercise['movement_pattern'] as String? ?? '').trim();
  if (saved.isNotEmpty) return saved;
  final name = exerciseNameKey(exercise['name'] as String? ?? '');
  const patterns = {
    'Horizontal push': ['bench press', 'chest press', 'push up'],
    'Vertical push': ['overhead press', 'shoulder press', 'military press'],
    'Horizontal pull': ['row'],
    'Vertical pull': ['pull up', 'chin up', 'pulldown', 'pull down'],
    'Squat': ['squat', 'leg press', 'lunge', 'step up'],
    'Hip hinge': ['deadlift', 'good morning', 'hip hinge'],
    'Elbow flexion': ['curl'],
  };
  for (final entry in patterns.entries) {
    if (entry.value.any((term) => (' $name ').contains(' $term ')))
      return entry.key;
  }
  return '';
}

extension TrainingLocations on Store {
  Set<String> get homeEquipment {
    final setting = data['settings']
        ?.where((row) => row['key'] == 'home_equipment')
        .firstOrNull;
    final value = workoutMetadata(setting?['value'])['items'];
    return value is List ? value.whereType<String>().toSet() : {};
  }

  Future<void> saveHomeEquipment(Set<String> equipment) => setting(
      'home_equipment', jsonEncode({'items': equipment.toList()..sort()}));

  RowData? workoutDay(int weekday) => rows('workout_schedule')
      .where((row) => row['weekday'] == weekday)
      .firstOrNull;

  RowData? scheduledRoutine(int weekday, String location) {
    final day = workoutDay(weekday);
    final id = day?[location == 'home' ? 'home_template' : 'template'];
    return id == null
        ? null
        : rows('workout_templates').where((row) => row['id'] == id).firstOrNull;
  }

  Set<int> alternativesFor(int exercise) =>
      (data['exercise_alternatives'] ?? const <RowData>[])
          .where((row) => row['exercise'] == exercise)
          .map((row) => row['alternative'] as int)
          .toSet();

  Future<void> saveExerciseAlternatives(int exercise, Set<int> alternatives) =>
      write((t) async {
        await t.delete('exercise_alternatives',
            where: 'exercise=?', whereArgs: [exercise]);
        for (final id in alternatives) {
          await t.insert('exercise_alternatives',
              {'exercise': exercise, 'alternative': id});
        }
      });

  List<RowData> recommendedExercises(
    RowData source, {
    required String location,
    Set<int> excluded = const {},
    bool requireEquipment = true,
  }) {
    final linked =
        source['id'] is int ? alternativesFor(source['id'] as int) : <int>{};
    final available = homeEquipment;
    final movement = exerciseMovement(source);
    final primary = source['muscle_group'];
    Set<String> regions(RowData row) => workoutMetadata(row['target_regions'])
        .values
        .whereType<List>()
        .expand((values) => values.whereType<String>())
        .toSet();
    final targets = regions(source);
    final ranked = <(RowData, int)>[];
    for (final candidate in rows('exercise_catalog')) {
      final id = candidate['id'] as int;
      if (id == source['id'] ||
          excluded.contains(id) ||
          candidate['archived'] == 1 ||
          !locationIncludes(exerciseLocation(candidate), location) ||
          (location == 'home' &&
              requireEquipment &&
              missingHomeEquipment(candidate, available).isNotEmpty)) continue;
      final explicit = linked.contains(id);
      final pattern =
          movement.isNotEmpty && exerciseMovement(candidate) == movement;
      final sameGroup = primary != null && primary == candidate['muscle_group'];
      final overlap = targets.intersection(regions(candidate)).length;
      if (!explicit && !pattern && !sameGroup && overlap == 0) continue;
      ranked.add((
        candidate,
        (explicit ? 100 : 0) +
            (pattern ? 12 : 0) +
            (sameGroup ? 8 : 0) +
            overlap * 3 +
            (workoutTracking(source) == workoutTracking(candidate) ? 2 : 0)
      ));
    }
    ranked.sort((a, b) {
      final score = b.$2.compareTo(a.$2);
      return score != 0
          ? score
          : (a.$1['name'] as String).compareTo(b.$1['name'] as String);
    });
    return ranked.map((entry) => entry.$1).toList();
  }
}

Future<void> setWorkoutAssignment(
  Transaction t,
  int weekday, {
  required String location,
  int? templateId,
  bool rest = false,
}) async {
  if (!trainingLocations.containsKey(location))
    throw ArgumentError('Choose Gym or Home.');
  if (templateId != null) {
    final routine = (await t
            .query('workout_templates', where: 'id=?', whereArgs: [templateId]))
        .firstOrNull;
    if (routine == null ||
        !locationIncludes(routineLocation(routine), location)) {
      throw StateError('Choose a routine available at this location.');
    }
  }
  final changes = <String, Object?>{
    location == 'home' ? 'home_template' : 'template': templateId,
    location == 'home' ? 'home_rest' : 'rest': rest ? 1 : 0,
  };
  if (await t.update('workout_schedule', changes,
          where: 'weekday=?', whereArgs: [weekday]) ==
      0) {
    await t.insert('workout_schedule', {'weekday': weekday, ...changes});
  }
  await t.delete('workout_schedule',
      where:
          'weekday=? AND template IS NULL AND rest=0 AND home_template IS NULL AND home_rest=0',
      whereArgs: [weekday]);
}

Future<int?> _gymRoutineReplaced(
    Transaction t, DateTime date, String? location, bool replace) async {
  if (!replace || location != 'home') return null;
  if (dayKey(date) == today) {
    final row = (await t.query('workout_schedule',
            where: 'weekday=?', whereArgs: [date.weekday]))
        .firstOrNull;
    return row?['rest'] == 1 ? null : row?['template'] as int?;
  }
  final row = (await t.query('settings',
          where: 'key=?', whereArgs: ['gym_schedule_${dayKey(date)}']))
      .firstOrNull;
  final status = row?['value'] as String? ?? '';
  return status.startsWith('training:')
      ? int.tryParse(status.substring(9))
      : null;
}

bool workoutFulfillsAssignment(
    RowData session, String location, int templateId) {
  if (!isCompletedWorkout(session)) return false;
  final actual = actualWorkoutLocation(session);
  if (location == 'gym' &&
      actual == 'home' &&
      session['replaces_gym_template'] == templateId) return true;
  return session['template'] == templateId &&
      (actual == location || (actual == null && location == 'gym'));
}
