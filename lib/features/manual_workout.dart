part of '../main.dart';

Future<void> _resolveActiveWorkout(BuildContext context, int id) async {
  final choice = await choose(context, 'Workout already in progress', [
    'Resume workout',
    'Review and end workout',
  ]);
  if (choice == null || !context.mounted) return;
  await open<void>(context,
      WorkoutSessionPage(id, reviewOnOpen: choice == 'Review and end workout'));
}

Future<void> _openManualWorkout(BuildContext context, Store store,
    {int? routineId}) async {
  final active =
      store.rows('workout_sessions').where(isActiveWorkout).firstOrNull;
  if (active != null) {
    await _resolveActiveWorkout(context, active['id'] as int);
    return;
  }
  final id =
      await open<int>(context, _ManualWorkoutPage(initialRoutineId: routineId));
  if (id != null && context.mounted) {
    await open<void>(context, WorkoutSummaryPage(id, historical: true));
  }
}

String _workoutDurationLabel(RowData row) {
  if (!isManualWorkout(row)) {
    return '${_durationText(recordedWorkoutSeconds(row)!)} active';
  }
  final duration = row['duration_seconds'] as int?;
  if (duration == null) return 'Not Tracked';
  return '${_durationText(duration)} (${row['duration_estimated'] == 1 ? 'estimated' : 'actual'})';
}

String _workoutMethod(RowData row) =>
    isManualWorkout(row) ? 'Manually Recorded Workout' : 'Tracked Workout';

class _ManualSetDraft {
  _ManualSetDraft([RowData? set])
      : reps = set?['reps']?.toString() ?? '',
        load = set?['load'] == null ? '' : decimal(set!['load']);

  String reps, load;

  ManualWorkoutSet read(String exercise, int index) {
    final repetitions = int.tryParse(reps.trim());
    final weight = minor(load);
    if (reps.trim().isNotEmpty && (repetitions == null || repetitions < 1)) {
      throw ArgumentError(
          '$exercise, set $index: enter a positive whole number of reps.');
    }
    if (load.trim().isNotEmpty && (weight == null || weight < 0)) {
      throw ArgumentError(
          '$exercise, set $index: enter a non-negative weight with up to two decimal places.');
    }
    return ManualWorkoutSet(reps: repetitions, load: weight);
  }
}

class _ManualWorkoutPage extends ConsumerStatefulWidget {
  const _ManualWorkoutPage({this.initialRoutineId, this.session});

  final int? initialRoutineId;
  final _GymSession? session;

  @override
  ConsumerState<_ManualWorkoutPage> createState() => _ManualWorkoutPageState();
}

class _ManualWorkoutPageState extends ConsumerState<_ManualWorkoutPage> {
  static const savedRoutine = 'saved';
  final requestKey = base64UrlEncode(Vault.random(18));
  late String day = widget.session?.row['day'] as String? ?? today;
  late String routine = widget.session != null
      ? savedRoutine
      : widget.initialRoutineId?.toString() ?? '';
  late bool entire = widget.session?.row['manual_mode'] != 'selected';
  late String notes = widget.session?.row['notes'] as String? ?? '';
  late String location = widget.session?.row['location'] as String? ?? '';
  late String trainingLocation = widget.session == null
      ? 'gym'
      : actualWorkoutLocation(widget.session!.row) ?? '';
  late bool replaceGym = widget.session?.row['replaces_gym_template'] != null;
  late String minutes = widget.session?.row['duration_seconds'] == null
      ? ''
      : ((widget.session!.row['duration_seconds'] as int) ~/ 60).toString();
  late bool estimated = widget.session?.row['duration_estimated'] == 1;
  late final selected = <int>{
    for (final row in widget.session?.exercises ?? <RowData>[])
      if (row['skipped'] != 1) row['exercise'] as int,
  };
  late final sets = <int, List<_ManualSetDraft>>{
    for (final row in widget.session?.exercises ?? <RowData>[])
      row['exercise'] as int: [
        for (final set in widget.session!.forExercise(row['exercise']))
          _ManualSetDraft(set),
      ],
  };
  bool saving = false;

  int? get routineId => routine == savedRoutine
      ? widget.session!.row['template'] as int?
      : int.tryParse(routine);

  List<(int, RowData)> plan(Store store) {
    if (routine == savedRoutine) {
      return [
        for (final row in widget.session!.exercises)
          (row['exercise'] as int, _definition(row)),
      ];
    }
    final catalog = {
      for (final row in store.rows('exercise_catalog')) row['id']: row
    };
    final rows = store
        .rows('template_exercises')
        .where((row) => row['template'] == routineId)
        .toList()
      ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
    return [
      for (final row in rows)
        if (catalog[row['exercise']] case final exercise?)
          (row['exercise'] as int, exercise),
    ];
  }

  Future<void> save(Store store, List<(int, RowData)> exercises) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final duration = int.tryParse(minutes.trim());
      if (minutes.trim().isNotEmpty &&
          (duration == null || duration <= 0 || duration > 10080)) {
        throw ArgumentError('Enter workout duration as 1–10080 whole minutes.');
      }
      final performed = {
        for (final (id, _) in exercises)
          if (entire || selected.contains(id)) id,
      };
      final input = ManualWorkoutInput(
        day: day,
        routineId: routineId,
        exercises: entire ? null : performed,
        location: location,
        trainingLocation: trainingLocation.isEmpty ? null : trainingLocation,
        replaceScheduledGym: replaceGym,
        notes: notes,
        durationSeconds: duration == null ? null : duration * 60,
        estimated: estimated,
        sets: {
          for (final (id, exercise) in exercises)
            if (performed.contains(id) && (sets[id]?.isNotEmpty ?? false))
              id: [
                for (final (index, draft) in sets[id]!.indexed)
                  draft.read(_exerciseName(exercise), index + 1),
              ],
        },
      );
      Future<int> persist({bool allowDuplicate = false}) =>
          WorkoutRecords(store).saveManual(input,
              requestKey: requestKey,
              editingId: widget.session?.id,
              allowDuplicate: allowDuplicate);
      int id;
      try {
        id = await persist();
      } on ManualWorkoutDuplicate {
        if (!mounted ||
            !await confirm(context, 'Workout already recorded',
                'This routine already has a completed workout on ${input.day}. Save an additional session?'))
          return;
        id = await persist(allowDuplicate: true);
      }
      if (mounted) Navigator.pop(context, id);
    } on ManualWorkoutActive catch (conflict) {
      if (mounted) await _resolveActiveWorkout(context, conflict.sessionId);
    } catch (error) {
      if (mounted) message(context, error);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(storeProvider);
    final assignedExercises =
        store.rows('template_exercises').map((row) => row['template']).toSet();
    final routines = <String, String>{
      '': 'Select routine',
      if (widget.session != null)
        savedRoutine: widget.session!.row['name'] as String,
      for (final row in store.rows('workout_templates'))
        if (assignedExercises.contains(row['id']) &&
            (trainingLocation.isEmpty ||
                locationIncludes(routineLocation(row), trainingLocation)) &&
            row['id'] != widget.session?.row['template'])
          row['id'].toString(): row['name'] as String,
    };
    final exercises =
        routines.containsKey(routine) ? plan(store) : <(int, RowData)>[];
    final gymScheduled = day == today
        ? store.scheduledRoutine(DateTime.now().weekday, 'gym') != null
        : store.pref('gym_schedule_$day', '').startsWith('training:');
    final performed = exercises
        .where((item) => entire || selected.contains(item.$1))
        .toList();
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.session == null
              ? 'Mark Workout as Done'
              : 'Edit manual workout')),
      body: SafeArea(
        child: feed([
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_today_outlined),
            title: const Text('Workout date'),
            subtitle: Text(day),
            onTap: saving
                ? null
                : () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: DateTime.parse(day),
                      firstDate: DateTime(1900),
                      lastDate: DateTime.now(),
                    );
                    if (date != null && mounted) {
                      setState(() {
                        day = dayKey(date);
                        replaceGym = false;
                      });
                    }
                  },
          ),
          _exerciseDropdown('Training location', trainingLocation, {
            if (widget.session != null) '': 'Unspecified',
            ...trainingLocations,
          }, (value) {
            if (saving || value == trainingLocation) return;
            setState(() {
              trainingLocation = value;
              replaceGym = false;
              if (routine != savedRoutine) {
                final scheduled =
                    store.scheduledRoutine(DateTime.parse(day).weekday, value);
                routine =
                    value.isEmpty ? '' : scheduled?['id']?.toString() ?? '';
                selected.clear();
                sets.clear();
              }
            });
          }),
          if (trainingLocation == 'home' && (gymScheduled || replaceGym))
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                  'Complete this in place of my scheduled gym workout'),
              value: replaceGym,
              onChanged:
                  saving ? null : (value) => setState(() => replaceGym = value),
            ),
          _exerciseDropdown('Workout routine',
              routines.containsKey(routine) ? routine : '', routines, (value) {
            if (saving || value == routine) return;
            setState(() {
              routine = value;
              selected.clear();
              sets.clear();
            });
          }),
          if (routines.length == 1)
            note('Add exercises to a workout routine before recording it.'),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: location,
            enabled: !saving,
            onChanged: (value) => location = value,
            decoration:
                const InputDecoration(labelText: 'Venue name (optional)'),
          ),
          if (exercises.isNotEmpty) ...[
            RadioListTile<bool>(
              contentPadding: EdgeInsets.zero,
              title: const Text('Completed entire workout'),
              value: true,
              groupValue: entire,
              onChanged: saving ? null : (_) => setState(() => entire = true),
            ),
            RadioListTile<bool>(
              contentPadding: EdgeInsets.zero,
              title: const Text('Select completed exercises'),
              value: false,
              groupValue: entire,
              onChanged: saving ? null : (_) => setState(() => entire = false),
            ),
            if (!entire) ...[
              Wrap(spacing: 8, children: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => setState(() =>
                          selected.addAll(exercises.map((item) => item.$1))),
                  child: const Text('Select All'),
                ),
                TextButton(
                  onPressed: saving ? null : () => setState(selected.clear),
                  child: const Text('Deselect All'),
                ),
              ]),
              for (final (id, exercise) in exercises)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_exerciseName(exercise)),
                  value: selected.contains(id),
                  onChanged: saving
                      ? null
                      : (checked) => setState(() {
                            if (checked == true) {
                              selected.add(id);
                            } else {
                              selected.remove(id);
                            }
                          }),
                ),
            ],
            if (performed.isNotEmpty)
              ExpansionTile(
                key: ValueKey('details-$routine'),
                tilePadding: EdgeInsets.zero,
                title: const Text('Detailed sets (optional)'),
                subtitle: Text(
                    '${performed.fold<int>(0, (count, item) => count + (sets[item.$1]?.length ?? 0))} sets entered'),
                children: [
                  for (final (id, exercise) in performed)
                    _setInputs(id, exercise),
                ],
              ),
          ],
          const SizedBox(height: 12),
          TextFormField(
            initialValue: minutes,
            enabled: !saving,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
                labelText: 'Duration in minutes (optional)'),
            onChanged: (value) => setState(() => minutes = value),
          ),
          if (minutes.trim().isNotEmpty)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Estimated duration'),
              value: estimated,
              onChanged:
                  saving ? null : (value) => setState(() => estimated = value),
            ),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: notes,
            enabled: !saving,
            minLines: 2,
            maxLines: 4,
            decoration:
                const InputDecoration(labelText: 'Workout notes (optional)'),
            onChanged: (value) => notes = value,
          ),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: FilledButton(
          onPressed:
              saving || performed.isEmpty ? null : () => save(store, exercises),
          child: Text(saving ? 'Saving…' : 'Save Completed Workout'),
        ),
      ),
    );
  }

  Widget _setInputs(int id, RowData exercise) {
    final rows = sets[id] ?? const <_ManualSetDraft>[];
    final type = workoutTracking(exercise);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Divider(),
      heading(_exerciseName(exercise)),
      for (final (index, draft) in rows.indexed)
        Column(
          key: ObjectKey(draft),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Set ${index + 1}'),
              trailing: IconButton(
                tooltip: 'Remove set ${index + 1}',
                onPressed:
                    saving ? null : () => setState(() => rows.remove(draft)),
                icon: const Icon(Icons.close),
              ),
            ),
            if (_usesReps(type))
              Row(children: [
                Expanded(
                    child: TextFormField(
                  initialValue: draft.reps,
                  enabled: !saving,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Reps'),
                  onChanged: (value) => draft.reps = value,
                )),
                const SizedBox(width: 8),
                Expanded(
                    child: TextFormField(
                  initialValue: draft.load,
                  enabled: !saving,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: type == 'assisted' ? 'Assistance' : 'Weight',
                    suffixText: _setUnit(exercise),
                  ),
                  onChanged: (value) => draft.load = value,
                )),
              ]),
          ],
        ),
      TextButton.icon(
        onPressed: saving
            ? null
            : () => setState(
                () => sets.putIfAbsent(id, () => []).add(_ManualSetDraft())),
        icon: const Icon(Icons.add),
        label: const Text('Add completed set'),
      ),
    ]);
  }
}
