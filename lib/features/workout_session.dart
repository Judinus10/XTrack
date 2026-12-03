part of '../main.dart';

class _GymSession {
  _GymSession(this.row, this.exercises, this.sets);
  final RowData row;
  final List<RowData> exercises, sets;
  int get id => row['id'] as int;
  late final Map<Object?, List<RowData>> _byExercise = _groupByExercise();
  Map<Object?, List<RowData>> _groupByExercise() {
    final groups = <Object?, List<RowData>>{};
    for (final row in sets) {
      groups.putIfAbsent(row['exercise'], () => []).add(row);
    }
    return groups;
  }

  List<RowData> forExercise(Object? id) => _byExercise[id] ?? const [];
  bool get manual => isManualWorkout(row);
  late final List<RowData> completed =
      sets.where(isCompletedWorkoutSet).toList();
  bool exerciseDone(RowData item) {
    if (manual) return item['skipped'] != 1;
    final planned = forExercise(item['exercise']);
    return item['skipped'] != 1 &&
        planned.isNotEmpty &&
        planned.every((set) => set['completed_at'] != null);
  }

  int get finishedExercises => exercises.where(exerciseDone).length;
  bool performed(Object? id) => manual
      ? exercises.any((item) => item['exercise'] == id && exerciseDone(item))
      : forExercise(id).any(isCompletedWorkoutSet);
  int get performedExercises => manual
      ? finishedExercises
      : completed.map((set) => set['exercise']).toSet().length;
  int get skipped => exercises.where((item) => item['skipped'] == 1).length;
}

class _GymData {
  _GymData(Store store) {
    final catalog = {
      for (final row in store.rows('exercise_catalog')) row['id']: row
    };
    final exerciseRows = <Object?, List<RowData>>{};
    final sets = <Object?, List<RowData>>{};
    for (final row in store.rows('workout_session_exercises')) {
      final snapshot = workoutMetadata(row['snapshot']);
      exerciseRows.putIfAbsent(row['session'], () => []).add({
        ...row,
        'definition': snapshot.isEmpty
            ? workoutSnapshot(catalog[row['exercise']] ?? {})
            : snapshot,
      });
    }
    for (final row in store.rows('workout_sets')) {
      sets.putIfAbsent(row['session'], () => []).add(row);
    }
    for (final row in store.rows('workout_sessions')) {
      final exercises = exerciseRows[row['id']] ?? [];
      exercises.sort(
          (a, b) => (a['position'] as int).compareTo(b['position'] as int));
      final sessionSets = sets[row['id']] ?? [];
      sessionSets
          .sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int));
      // Partial legacy records may contain sets without a corresponding exercise row.
      for (final id in sessionSets.map((set) => set['exercise']).toSet()) {
        if (!exercises.any((exercise) => exercise['exercise'] == id)) {
          exercises.add({
            'exercise': id,
            'definition': workoutSnapshot(catalog[id] ?? {})
          });
        }
      }
      sessions.add(_GymSession(row, exercises, sessionSets));
    }
    sessions.sort((a, b) => compareWorkoutHistory(a.row, b.row));
  }
  final sessions = <_GymSession>[];
  Iterable<_GymSession> get history =>
      sessions.where((session) => isCompletedWorkout(session.row));
}

RowData _definition(RowData item) => item['definition'] as RowData;
String _exerciseName(RowData definition) =>
    definition['name'] as String? ?? 'Exercise';
String _setUnit(RowData exercise) => exercise['unit'] == 'lb' ? 'lb' : 'kg';
bool _usesReps(String type) => ['weight', 'reps', 'assisted'].contains(type);
String _gymNumber(num number) =>
    number.toStringAsFixed(number == number.round() ? 0 : 2);

class _GymTotals {
  _GymTotals(Iterable<_GymSession> sessions) {
    for (final session in sessions) {
      workouts++;
      days.add(session.row['day']);
      final duration = recordedWorkoutSeconds(session.row);
      if (duration != null) {
        seconds += duration;
        durations++;
      }
      for (final item in session.exercises) {
        final exercise = _definition(item);
        for (final set in session.forExercise(item['exercise'])) {
          if (!isCompletedWorkoutSet(set)) continue;
          sets++;
          if (_usesReps(workoutTracking(exercise)))
            reps += set['reps'] as int? ?? 0;
          hasVolume = hasVolume ||
              (workoutTracking(exercise) == 'weight' &&
                  exercise['unit'] != 'bodyweight' &&
                  set['load'] != null &&
                  set['reps'] != null);
          volume += workoutVolumeKg(set, exercise);
        }
      }
    }
  }
  int workouts = 0, seconds = 0, durations = 0, sets = 0, reps = 0;
  double volume = 0;
  bool hasVolume = false;
  final days = <Object?>{};
}

String _setResult(RowData set, RowData exercise) {
  final type = workoutTracking(exercise);
  final details = workoutMetadata(set['details']);
  final load = set['load'] as int?;
  return [
    if (type == 'assisted' && load != null)
      '${decimal(load)} ${_setUnit(exercise)} assistance'
    else if (load != null && (type == 'weight' || (type == 'reps' && load > 0)))
      '${decimal(load)} ${_setUnit(exercise)}${type == 'reps' ? ' added' : ''}',
    if (_usesReps(type) && set['reps'] != null) '${set['reps']} reps',
    if (details['metres'] case final num metres when metres > 0)
      '${_gymNumber(metres / 1000)} km',
    if (details['speed'] case final num speed) '${_gymNumber(speed)} km/h',
    if (details['incline'] case final num incline)
      '${_gymNumber(incline)}% incline',
    if (set['elapsed_seconds'] case final int seconds)
      _durationText(seconds)
    else
      'Not Tracked',
    if (details['rest_seconds'] case final int rest)
      '${_durationText(rest)} rest',
    if (details['notes'] case final String text when text.isNotEmpty) text,
  ].join(' · ');
}

class _SetEditor extends StatefulWidget {
  const _SetEditor(this.set, this.exercise, {required this.historical});
  final RowData set, exercise;
  final bool historical;
  @override
  State<_SetEditor> createState() => _SetEditorState();
}

class _SetEditorState extends State<_SetEditor> {
  final form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> fields;
  late final Map<String, dynamic> details;
  String get type => workoutTracking(widget.exercise);
  bool get completed => widget.set['completed_at'] != null;
  bool get cardio =>
      type == 'distance' || widget.exercise['muscle_group'] == 'Cardio';

  @override
  void initState() {
    super.initState();
    final set = widget.set;
    details = workoutMetadata(set['details']);
    final seconds = completed
        ? set['elapsed_seconds'] as int?
        : details['manual_seconds'] as int?;
    fields = {
      if (_usesReps(type)) ...{
        'Reps': TextEditingController(text: '${set['reps']}'),
        '${type == 'assisted' ? 'Assistance' : type == 'reps' ? 'Added weight (optional)' : 'Weight'} · ${_setUnit(widget.exercise)}':
            TextEditingController(
                text: type == 'reps' && set['load'] == 0
                    ? ''
                    : decimal(set['load'])),
      },
      if (!_usesReps(type) || completed) ...{
        'Minutes': TextEditingController(
            text: seconds == null ? '' : '${seconds ~/ 60}'),
        'Seconds': TextEditingController(
            text: seconds == null ? '' : '${seconds % 60}'),
      },
      if (cardio) ...{
        'Distance (km)': TextEditingController(
            text: details['metres'] == null
                ? ''
                : '${(details['metres'] as num) / 1000}'),
        'Speed (km/h)':
            TextEditingController(text: details['speed']?.toString()),
        'Incline (%)':
            TextEditingController(text: details['incline']?.toString()),
        'Notes': TextEditingController(text: details['notes'] as String?),
      },
      if (widget.historical)
        'Rest seconds':
            TextEditingController(text: details['rest_seconds']?.toString()),
    };
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!(form.currentState?.validate() ?? false)) return;
    num? read(String name) => num.tryParse(fields[name]?.text.trim() ?? '');
    final includesDuration = fields.containsKey('Minutes');
    final duration = read('Minutes') != null || read('Seconds') != null
        ? (read('Minutes')?.toInt() ?? 0) * 60 + (read('Seconds')?.toInt() ?? 0)
        : null;
    if (includesDuration && !completed) {
      if (duration == null) {
        details.remove('manual_seconds');
      } else {
        details['manual_seconds'] = duration;
      }
    }
    if (cardio) {
      for (final (field, key, factor) in [
        ('Distance (km)', 'metres', 1000),
        ('Speed (km/h)', 'speed', 1),
        ('Incline (%)', 'incline', 1),
      ]) {
        final value = read(field);
        if (value == null) {
          details.remove(key);
        } else {
          details[key] = value * factor;
        }
      }
      details['notes'] = fields['Notes']?.text.trim() ?? '';
    }
    if (widget.historical)
      details['rest_seconds'] = read('Rest seconds')?.toInt() ?? 0;
    Navigator.pop(context, <String, Object?>{
      if (_usesReps(type)) ...{
        'reps': read('Reps')?.toInt(),
        'load': ((read(fields.keys.elementAt(1)) ?? 0) * 100).round(),
      },
      if (completed && duration != null) 'elapsed_seconds': duration,
      'details': jsonEncode(details),
    });
  }

  @override
  Widget build(BuildContext c) => AlertDialog(
        title: Text('Edit set ${widget.set['set_no']}'),
        content: Form(
            key: form,
            child: SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (fields.containsKey('Minutes') && !completed)
                  note('Leave duration blank to use the set timer.'),
                if (type == 'weight' &&
                    _exerciseEquipmentName(widget.exercise) == 'Dumbbell')
                  note(
                      'Enter the weight of one dumbbell. It is counted once per rep.'),
                for (final entry in fields.entries)
                  TextFormField(
                    controller: entry.value,
                    decoration: InputDecoration(labelText: entry.key),
                    keyboardType: entry.key == 'Notes'
                        ? TextInputType.text
                        : const TextInputType.numberWithOptions(
                            decimal: true, signed: true),
                    validator: (value) {
                      if (entry.key == 'Notes') return null;
                      final text = value?.trim() ?? '';
                      if (text.isEmpty && entry.key != 'Reps') return null;
                      final n = num.tryParse(text);
                      if (n == null ||
                          !n.isFinite ||
                          n.abs() > 10000000 ||
                          (entry.key != 'Incline (%)' && n < 0))
                        return 'Enter a valid value';
                      if (['Reps', 'Minutes', 'Seconds', 'Rest seconds']
                              .contains(entry.key) &&
                          (n != n.toInt() ||
                              (entry.key == 'Reps' && n < 1) ||
                              (entry.key == 'Seconds' && n >= 60)))
                        return 'Enter a valid whole number';
                      return null;
                    },
                  ),
              ],
            ))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Save set')),
        ],
      );
}

Future<void> _editGymSet(
    BuildContext c, Store s, int id, RowData set, RowData exercise,
    {bool historical = false}) async {
  final fields = await showDialog<RowData>(
      context: c,
      builder: (_) => _SetEditor(set, exercise, historical: historical));
  if (fields != null) {
    await WorkoutRecords(s)
        .changeSet(id, set['id'] as int, fields, historical: historical);
  }
}

class WorkoutSessionPage extends ConsumerStatefulWidget {
  const WorkoutSessionPage(this.sessionId,
      {this.reviewOnOpen = false, super.key});
  final int sessionId;
  final bool reviewOnOpen;
  @override
  ConsumerState<WorkoutSessionPage> createState() => _WorkoutSessionState();
}

class _WorkoutSessionState extends ConsumerState<WorkoutSessionPage> {
  final clock = ValueNotifier(DateTime.now().millisecondsSinceEpoch);
  late final Timer ticker;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    ticker = Timer.periodic(const Duration(seconds: 1),
        (_) => clock.value = DateTime.now().millisecondsSinceEpoch);
    if (widget.reviewOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          final store = ref.read(storeProvider);
          final session = _GymData(store)
              .sessions
              .where((row) => row.id == widget.sessionId)
              .firstOrNull;
          if (session != null && isActiveWorkout(session.row))
            _run(() => _finish(store, session));
        }
      });
    }
  }

  @override
  void dispose() {
    ticker.cancel();
    clock.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await guard(context, action);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _finish(Store store, _GymSession session) async {
    var text = session.row['notes'] as String? ?? '';
    final totals = _GymTotals([session]);
    final now = DateTime.now().millisecondsSinceEpoch;
    final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text('Finish ${session.row['name']}?'),
              content: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                        '${_durationText(workoutMilliseconds(session.row, now) ~/ 1000)} elapsed · ${_durationText(totals.seconds)} active'),
                    Text(
                        '${session.finishedExercises} exercises complete · ${totals.sets} sets · ${totals.reps} reps'),
                    Text(
                        '${_gymNumber(totals.volume)} kg volume · ${session.skipped} skipped'),
                    if (totals.sets < session.sets.length)
                      note(
                          'Some sets are unfinished. You can still save this workout.'),
                    TextFormField(
                        initialValue: text,
                        onChanged: (value) => text = value,
                        maxLines: 3,
                        decoration:
                            const InputDecoration(labelText: 'Workout notes')),
                  ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c),
                    child: const Text('Continue Workout')),
                TextButton(
                    onPressed: () => Navigator.pop(c, 'discard'),
                    child: const Text('Discard Workout')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, 'save'),
                    child: const Text('Finish and Save')),
              ],
            ));
    if (!mounted || choice == null) return;
    final records = WorkoutRecords(store);
    if (choice == 'discard') {
      if (!await confirm(context, 'Discard this workout?',
          'All entries from this active session will be removed.')) return;
      await records.delete(session.id, historical: false);
      if (mounted) Navigator.pop(context);
    } else {
      await records.finish(session.id, text.trim());
      if (mounted)
        Navigator.pushReplacement<void, void>(context,
            MaterialPageRoute(builder: (_) => WorkoutSummaryPage(session.id)));
    }
  }

  @override
  Widget build(BuildContext c) {
    final store = ref.watch(storeProvider);
    final data = _GymData(store);
    final session =
        data.sessions.where((item) => item.id == widget.sessionId).firstOrNull;
    if (session == null)
      return screen('Workout', feed([note('Workout unavailable.')]));
    if (isCompletedWorkout(session.row)) return WorkoutSummaryPage(session.id);
    final records = WorkoutRecords(store);
    final paused = session.row['paused_at'] != null;
    final order = session.exercises;
    final item = order
            .where((row) => row['exercise'] == session.row['active_exercise'])
            .firstOrNull ??
        order.firstOrNull;
    final index = order.indexOf(item ?? {});
    final exercise = item == null ? <String, Object?>{} : _definition(item);
    final id = item?['exercise'] as int?;
    final sets = session.forExercise(id);
    final skipped = item?['skipped'] == 1;
    final replaced = item?['replaced_by'] != null;
    final image = exercise['image_asset'] as String?;
    final prior = data.history
        .where((row) => row.forExercise(id).any(isCompletedWorkoutSet))
        .firstOrNull;
    void select(RowData row) =>
        _run(() => records.select(session.id, row['exercise'] as int));
    return Scaffold(
      appBar: AppBar(title: Text(session.row['name'] as String), actions: [
        IconButton(
            tooltip: paused ? 'Resume timer' : 'Pause workout',
            onPressed:
                busy ? null : () => _run(() => records.pause(session.id)),
            icon: Icon(paused ? Icons.play_arrow : Icons.pause)),
      ]),
      body: SafeArea(
          child: feed([
        panel(c, [
          Text('${session.row['day']} · ${_workoutLocationLabel(session.row)}'),
          ValueListenableBuilder<int>(
              valueListenable: clock,
              builder: (_, now, __) => Text(
                  '${_durationText(workoutMilliseconds(session.row, now) ~/ 1000)} elapsed · '
                  '${_durationText(workoutMilliseconds(session.row, now, active: true) ~/ 1000)} active${paused ? ' · Paused' : ''}',
                  style: Theme.of(c).textTheme.headlineSmall)),
          Text(
              '${session.finishedExercises} of ${order.length} exercises · ${session.completed.length} of ${session.sets.length} sets'),
          LinearProgressIndicator(
              value: session.sets.isEmpty
                  ? 0
                  : session.completed.length / session.sets.length),
          ValueListenableBuilder<int>(
              valueListenable: clock,
              builder: (_, now, __) {
                final remaining = paused
                    ? session.row['rest_remaining'] as int? ?? 0
                    : (session.row['rest_until'] as int? ?? now) - now;
                if (remaining <= 0) return const SizedBox.shrink();
                return Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(
                          'Rest · ${_durationText((remaining / 1000).ceil())}'),
                      TextButton(
                          onPressed: paused || busy
                              ? null
                              : () => _run(() => records.rest(session.id)),
                          child: const Text('Skip rest')),
                      TextButton(
                          onPressed: paused || busy
                              ? null
                              : () => _run(() =>
                                  records.rest(session.id, extraSeconds: 30)),
                          child: const Text('+30 sec')),
                    ]);
              }),
        ]),
        if (id != null)
          panel(c, [
            heading(_exerciseName(exercise)),
            Text('Exercise ${index + 1} of ${order.length}'),
            note([
              _exerciseGroup(exercise, _exerciseRegions(exercise)),
              ..._exerciseRegions(exercise)[
                      _exerciseGroup(exercise, _exerciseRegions(exercise))] ??
                  [],
              _exerciseEquipmentName(exercise),
              exerciseTracking[workoutTracking(exercise)] ?? '',
            ].join(' · ')),
            if (image != null && image.isNotEmpty)
              GestureDetector(
                  onTap: () => open<void>(
                      c, WorkoutImageViewer(image, title: 'Exercise image')),
                  child: workoutBanner(image)),
            if (prior != null)
              ExpansionTile(
                  title: const Text('Previous performance'),
                  subtitle: Text(prior.row['day'] as String),
                  children: [
                    for (final set
                        in prior.forExercise(id).where(isCompletedWorkoutSet))
                      ListTile(
                          title: Text(_setResult(
                              set,
                              _definition(prior.exercises.firstWhere(
                                  (row) => row['exercise'] == id))))),
                  ]),
            Wrap(spacing: 8, children: [
              OutlinedButton(
                  onPressed: busy || index <= 0
                      ? null
                      : () => select(order[index - 1]),
                  child: const Text('Previous')),
              OutlinedButton(
                  onPressed: busy || index >= order.length - 1
                      ? null
                      : () => select(order[index + 1]),
                  child: const Text('Next')),
              if (!replaced)
                TextButton(
                    onPressed: busy
                        ? null
                        : () => _run(() =>
                            records.select(session.id, id, skipped: !skipped)),
                    child: Text(skipped ? 'Unskip exercise' : 'Skip exercise')),
              if (!replaced)
                TextButton.icon(
                  onPressed: busy
                      ? null
                      : () => _run(() =>
                          _replaceActiveExercise(c, store, session, item!)),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Replace exercise'),
                ),
              if (replaced) const Text('Replaced in this workout'),
            ]),
            for (final set in sets)
              Builder(builder: (_) {
                final setId = set['id'] as int;
                final done = set['completed_at'] != null;
                final running = set['started_at'] != null;
                return Card(
                    child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            heading(
                                'Set ${set['set_no']}${done ? ' · Completed' : ''}',
                                action: PopupMenuButton<String>(
                                  onSelected: (value) => _run(() async {
                                    if (value == 'edit') {
                                      await _editGymSet(
                                          c, store, session.id, set, exercise);
                                    } else if (value == 'undo') {
                                      await records.removeOrUndo(
                                          session.id, setId,
                                          remove: false);
                                    } else if (!done ||
                                        await confirm(
                                            c,
                                            'Remove completed set?',
                                            'Its results will be removed from this workout.')) {
                                      await records.removeOrUndo(
                                          session.id, setId,
                                          remove: true);
                                    }
                                  }),
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(
                                        value: 'edit', child: Text('Edit set')),
                                    if (done)
                                      const PopupMenuItem(
                                          value: 'undo',
                                          child: Text('Undo completion')),
                                    const PopupMenuItem(
                                        value: 'remove',
                                        child: Text('Remove set')),
                                  ],
                                )),
                            Text(_setResult(set, exercise)),
                            if (running)
                              ValueListenableBuilder<int>(
                                  valueListenable: clock,
                                  builder: (_, now, __) => Text(
                                      'Set timer · ${_durationText(workoutSetSeconds(set, now))}')),
                            if (!done)
                              Wrap(spacing: 6, children: [
                                TextButton(
                                    onPressed: busy
                                        ? null
                                        : () => _run(() => _editGymSet(c, store,
                                            session.id, set, exercise)),
                                    child: const Text('Edit set')),
                                if (!running)
                                  TextButton(
                                      onPressed: busy || paused || skipped
                                          ? null
                                          : () => _run(() => records.setTimer(
                                              session.id, setId,
                                              complete: false)),
                                      child: const Text('Start set')),
                                FilledButton.tonal(
                                    onPressed: busy || paused || skipped
                                        ? null
                                        : () => _run(() => records.setTimer(
                                            session.id, setId,
                                            complete: true)),
                                    child: const Text('Complete set')),
                              ]),
                          ],
                        )));
              }),
            TextButton.icon(
                onPressed: busy || skipped
                    ? null
                    : () => _run(() => records.addSet(session.id, id)),
                icon: const Icon(Icons.add),
                label: const Text('Add set')),
          ]),
        ExpansionTile(title: const Text('Session exercises'), children: [
          for (final row in order)
            ListTile(
              title: Text(_exerciseName(_definition(row))),
              subtitle: Text(row['skipped'] == 1
                  ? 'Skipped'
                  : session.exerciseDone(row)
                      ? 'Completed'
                      : session.forExercise(row['exercise']).any((set) =>
                              set['completed_at'] != null ||
                              set['started_at'] != null ||
                              ((set['elapsed_seconds'] as int?) ?? 0) > 0)
                          ? 'In progress'
                          : 'Not started'),
              selected: row == item,
              onTap: busy ? null : () => select(row),
            ),
        ]),
      ])),
      bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton(
                onPressed:
                    busy ? null : () => _run(() => _finish(store, session)),
                child: const Text('Finish workout')),
          )),
    );
  }
}
