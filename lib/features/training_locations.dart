part of '../main.dart';

Future<String?> _chooseTrainingClassification(
    BuildContext context, String title,
    {String? compatibleWith}) async {
  final label = await choose(context, title, [
    for (final entry in routineLocations.entries)
      if (compatibleWith == null || locationIncludes(entry.key, compatibleWith))
        entry.value,
  ]);
  return routineLocations.entries
      .where((entry) => entry.value == label)
      .firstOrNull
      ?.key;
}

Future<RowData?> _pickLocatedRoutine(
    BuildContext context, Store store, String location) async {
  final routines = store
      .rows('workout_templates')
      .where((row) => locationIncludes(routineLocation(row), location))
      .toList();
  if (routines.isEmpty) {
    message(
        context, 'No routines available for ${trainingLocations[location]}.');
    return null;
  }
  final labels =
      routines.map((row) => '${row['name']} (#${row['id']})').toList();
  final label = await choose(
      context, 'Choose ${trainingLocations[location]} routine', labels);
  return label == null ? null : routines[labels.indexOf(label)];
}

Future<void> _editWorkoutAssignment(
    BuildContext context, Store store, int weekday, String location) async {
  final routine = store.scheduledRoutine(weekday, location);
  final assigned = routine != null ||
      store.workoutDay(weekday)?[location == 'home' ? 'home_rest' : 'rest'] ==
          1;
  final choice = await choose(
      context, '${workoutDayName(weekday)} · ${trainingLocations[location]}', [
    routine == null ? 'Assign routine' : 'Replace routine',
    if (routine != null) 'Edit assigned routine',
    if (assigned) 'Remove assignment',
    'Mark as rest day',
    'Create new routine',
  ]);
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'Edit assigned routine':
      await open<void>(context, WorkoutPlanPage(routine!['id'] as int));
    case 'Create new routine':
      final created = await createWorkoutRoutine(context, store,
          assignedWeekday: weekday, location: location);
      if (created != null && context.mounted) {
        await open<void>(context, WorkoutPlanPage(created['id'] as int));
      }
    case 'Remove assignment':
    case 'Mark as rest day':
      await store.write((t) => setWorkoutAssignment(t, weekday,
          location: location, rest: choice == 'Mark as rest day'));
    default:
      final chosen = await _pickLocatedRoutine(context, store, location);
      if (chosen != null) {
        await store.write((t) => setWorkoutAssignment(t, weekday,
            location: location, templateId: chosen['id'] as int));
      }
  }
}

class _HomeEquipmentPage extends ConsumerStatefulWidget {
  const _HomeEquipmentPage();

  @override
  ConsumerState<_HomeEquipmentPage> createState() => _HomeEquipmentPageState();
}

class _HomeEquipmentPageState extends ConsumerState<_HomeEquipmentPage> {
  late final selected = {...ref.read(storeProvider).homeEquipment};
  late final other = TextEditingController(
      text: selected
          .where((item) => item.startsWith('Other: '))
          .map((item) => item.substring(7))
          .join(', '));
  bool saving = false;

  @override
  void dispose() {
    other.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.read(storeProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Home equipment')),
      body: feed([
        CheckboxListTile(
          title: const Text('No equipment'),
          value: !selected.any(homeEquipmentOptions.contains) &&
              other.text.trim().isEmpty,
          onChanged: saving
              ? null
              : (_) => setState(() {
                    selected.clear();
                    other.clear();
                  }),
        ),
        for (final item in homeEquipmentOptions)
          CheckboxListTile(
            title: Text(item),
            value: selected.contains(item),
            onChanged: saving
                ? null
                : (checked) => setState(() {
                      if (checked == true) {
                        selected.add(item);
                      } else {
                        selected.remove(item);
                      }
                    }),
          ),
        TextField(
          controller: other,
          enabled: !saving,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
              labelText: 'Other equipment',
              helperText: 'Separate names with commas'),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: saving
              ? null
              : () => guard(context, () async {
                    setState(() => saving = true);
                    try {
                      await store.saveHomeEquipment({
                        ...selected.where(homeEquipmentOptions.contains),
                        for (final item in other.text.split(','))
                          if (item.trim().isNotEmpty) 'Other: ${item.trim()}',
                      });
                      if (context.mounted) Navigator.pop(context);
                    } finally {
                      if (mounted) setState(() => saving = false);
                    }
                  }),
          child: const Text('Save home equipment'),
        ),
      ]),
    );
  }
}

class _ExerciseAlternativesPage extends ConsumerWidget {
  const _ExerciseAlternativesPage(this.exercise);
  final RowData exercise;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    final id = exercise['id'] as int;
    final linked = store.alternativesFor(id);
    final choices = store.rows('exercise_catalog');
    Future<void> pick({int? replacing}) async {
      final picked = await open<Set<int>>(
          context,
          ExerciseLibrary(
            excluded: {id, ...linked},
            alternativeFor: exercise,
            single: replacing != null,
          ));
      if (picked == null) return;
      final updated = store.alternativesFor(id);
      updated.remove(replacing);
      await store.saveExerciseAlternatives(id, {...updated, ...picked});
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Exercise alternatives')),
      body: feed([
        heading(exercise['name'] as String),
        if (linked.isEmpty) note('No saved alternatives for this exercise.'),
        for (final row in choices)
          if (linked.contains(row['id']))
            ListTile(
              title: Text(row['name'] as String),
              subtitle: Text(routineLocations[exerciseLocation(row)]!),
              onTap: () =>
                  guard(context, () => pick(replacing: row['id'] as int)),
              trailing: IconButton(
                tooltip: 'Remove alternative',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: () => guard(
                    context,
                    () => store.saveExerciseAlternatives(
                        id, store.alternativesFor(id)..remove(row['id']))),
              ),
            ),
        FilledButton.tonalIcon(
          onPressed: () => guard(context, pick),
          icon: const Icon(Icons.add),
          label: const Text('Add alternatives'),
        ),
      ]),
    );
  }
}

List<RowData> _routinePlan(Store store, Object? id) => store
    .rows('template_exercises')
    .where((row) => row['template'] == id)
    .toList()
  ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));

class _WorkoutLocationPreview extends ConsumerStatefulWidget {
  const _WorkoutLocationPreview(this.location, {this.preferredRoutine});
  final String location;
  final int? preferredRoutine;

  @override
  ConsumerState<_WorkoutLocationPreview> createState() =>
      _WorkoutLocationPreviewState();
}

class _WorkoutLocationPreviewState
    extends ConsumerState<_WorkoutLocationPreview> {
  int? selectedRoutine;
  Map<int, int?>? temporary;
  bool replacingGym = false, busy = false;

  void buildTemporary(
      Store store, List<RowData> gymPlan, Map<Object?, RowData> catalog) {
    final selected = <int>{};
    final draft = <int, int?>{};
    for (final item in gymPlan) {
      final id = item['exercise'] as int;
      final source = catalog[id];
      if (source == null) continue;
      final compatible = source['archived'] != 1 &&
          !selected.contains(id) &&
          locationIncludes(exerciseLocation(source), 'home') &&
          missingHomeEquipment(source, store.homeEquipment).isEmpty;
      final suggested = compatible
          ? id
          : store
              .recommendedExercises(source,
                  location: 'home', excluded: selected)
              .firstOrNull?['id'] as int?;
      draft[id] = suggested;
      if (suggested != null) selected.add(suggested);
    }
    setState(() => temporary = draft);
  }

  List<RowData> temporaryPlan(List<RowData> gymPlan) => [
        for (final item in gymPlan)
          if (temporary?[item['exercise']] case final int alternative)
            {
              'exercise': alternative,
              'position': item['position'],
              'target_sets': item['target_sets'],
              'target_reps': item['target_reps'],
              'target_load': 0,
              'rest_seconds': item['rest_seconds'],
            },
      ];

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await guard(context, action);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(storeProvider);
    final weekday = DateTime.now().weekday;
    final home = widget.location == 'home';
    final catalog = {
      for (final row in store.rows('exercise_catalog')) row['id']: row
    };
    final routines = {
      for (final row in store.rows('workout_templates')) row['id']: row
    };
    final preferred = routines[selectedRoutine ?? widget.preferredRoutine];
    final routine = preferred != null &&
            locationIncludes(routineLocation(preferred), widget.location)
        ? preferred
        : store.scheduledRoutine(weekday, widget.location);
    final gym = store.scheduledRoutine(weekday, 'gym');
    final gymPlan = gym == null ? <RowData>[] : _routinePlan(store, gym['id']);
    final draft = temporary;
    final plan = draft != null
        ? temporaryPlan(gymPlan)
        : routine == null
            ? <RowData>[]
            : _routinePlan(store, routine['id']);
    return Scaffold(
      appBar:
          AppBar(title: Text('${trainingLocations[widget.location]} workout')),
      body: feed([
        if (routine == null && draft == null)
          heading(home
              ? 'No home workout assigned for today.'
              : 'No gym workout assigned for today.'),
        if (draft != null || routine != null) ...[
          if (draft == null &&
              (routine?['banner_asset'] as String? ?? '').isNotEmpty)
            workoutBanner(routine!['banner_asset']),
          heading(draft != null
              ? 'Temporary home workout'
              : routine!['name'] as String),
          if (plan.isEmpty && draft == null)
            note('Add exercises to this routine before starting.'),
          if (draft == null)
            for (final item in plan)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_exerciseName(catalog[item['exercise']] ?? {})),
                subtitle: Text([
                  '${item['target_sets']} planned sets',
                  if (home)
                    if (catalog[item['exercise']] case final exercise?)
                      ..._homeExerciseWarnings(exercise, store.homeEquipment),
                ].join(' · ')),
              ),
          if (draft != null) ...[
            note(
                'Choose which gym exercises to substitute. Entries without a replacement are left out.'),
            for (final item in gymPlan)
              if (catalog[item['exercise']] case final source?)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(source['name'] as String),
                  subtitle: Text([
                    if (catalog[draft[item['exercise']]]
                        case final alternative?) ...[
                      '${_exerciseName(alternative)} · ${item['target_sets']} planned sets',
                      ..._homeExerciseWarnings(
                          alternative, store.homeEquipment),
                    ] else
                      'Choose a home alternative',
                  ].join(' · ')),
                  trailing: const Icon(Icons.swap_horiz),
                  onTap: busy
                      ? null
                      : () => run(() async {
                            final id = item['exercise'] as int;
                            final options = await open<Set<int>>(
                                context,
                                ExerciseLibrary(
                                  excluded: {
                                    for (final entry in draft.entries)
                                      if (entry.key != id &&
                                          entry.value != null)
                                        entry.value!
                                  },
                                  location: 'home',
                                  alternativeFor: source,
                                  single: true,
                                ));
                            if (options != null && mounted)
                              setState(() => draft[id] = options.single);
                          }),
                ),
            OutlinedButton(
              onPressed: busy || plan.isEmpty
                  ? null
                  : () => run(() async {
                        final name = await prompt(context, 'Home routine name');
                        if (name == null || name.trim().isEmpty) return;
                        late int id;
                        await store.write((t) async {
                          id = await t.insert('workout_templates', {
                            'name': name.trim(),
                            'created': DateTime.now().millisecondsSinceEpoch,
                            'training_location': 'home',
                          });
                          for (final item in plan) {
                            await t.insert('template_exercises',
                                {...item, 'template': id});
                          }
                        });
                        if (mounted)
                          setState(() {
                            selectedRoutine = id;
                            temporary = null;
                          });
                      }),
              child: const Text('Save as reusable home routine'),
            ),
          ],
          if (home && gym != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                  'Use this in place of today’s scheduled gym workout'),
              value: replacingGym,
              onChanged:
                  busy ? null : (value) => setState(() => replacingGym = value),
            ),
          FilledButton.icon(
            onPressed: busy || plan.isEmpty
                ? null
                : () => run(() async {
                      final id = await WorkoutRecords(store).start(
                          draft == null ? routine!['id'] as int : null,
                          location: widget.location,
                          replaceScheduledGym: replacingGym,
                          temporaryPlan: draft == null ? null : plan);
                      if (context.mounted) {
                        await Navigator.pushReplacement<void, void>(
                            context,
                            MaterialPageRoute(
                                builder: (_) => WorkoutSessionPage(id)));
                      }
                    }),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start workout'),
          ),
        ],
        OutlinedButton(
          onPressed: busy
              ? null
              : () => run(() async {
                    final picked = await _pickLocatedRoutine(
                        context, store, widget.location);
                    if (picked != null && mounted)
                      setState(() {
                        selectedRoutine = picked['id'] as int;
                        temporary = null;
                      });
                  }),
          child: Text(home
              ? 'Select an existing home routine'
              : 'Select an existing gym routine'),
        ),
        OutlinedButton(
          onPressed: busy
              ? null
              : () => run(() async {
                    final created = await createWorkoutRoutine(context, store,
                        location: widget.location);
                    if (created == null || !context.mounted) return;
                    setState(() {
                      selectedRoutine = created['id'] as int;
                      temporary = null;
                    });
                    await open<void>(context,
                        WorkoutPlanPage(created['id'] as int, canStart: false));
                  }),
          child: Text(home ? 'Create a home routine' : 'Create a gym routine'),
        ),
        if (home && draft == null && routine == null) ...[
          OutlinedButton(
            onPressed: busy || gymPlan.isEmpty
                ? null
                : () => buildTemporary(store, gymPlan, catalog),
            child: const Text('Build a temporary home workout'),
          ),
          if (gymPlan.isEmpty)
            note(
                'Add a gym routine for today to build a workout from its alternatives.'),
          TextButton(
            onPressed: () => open<void>(context, const _HomeEquipmentPage()),
            child: const Text('Home equipment'),
          ),
        ],
      ]),
    );
  }
}

String _workoutLocationLabel(RowData row) =>
    trainingLocations[actualWorkoutLocation(row)] ?? 'Unspecified location';

List<String> _homeExerciseWarnings(RowData exercise, Set<String> available) {
  final missing = missingHomeEquipment(exercise, available);
  return [
    if (!locationIncludes(exerciseLocation(exercise), 'home'))
      'Gym-only exercise',
    if (missing.isNotEmpty) 'Additional equipment: ${missing.join(', ')}',
  ];
}

Future<void> _replaceActiveExercise(BuildContext context, Store store,
    _GymSession session, RowData item) async {
  final id = item['exercise'] as int;
  final selected = await open<Set<int>>(
      context,
      ExerciseLibrary(
        excluded:
            session.exercises.map((row) => row['exercise'] as int).toSet(),
        location: actualWorkoutLocation(session.row) ?? 'gym',
        alternativeFor: {..._definition(item), 'id': id},
        single: true,
      ));
  if (selected == null || !context.mounted) return;
  final canEditRoutine = store.rows('template_exercises').any((row) =>
      row['template'] == session.row['template'] && row['exercise'] == id);
  final permanent = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Replace exercise'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel')),
        if (canEditRoutine)
          TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Permanently update the saved routine')),
        FilledButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Replace for this workout only')),
      ],
    ),
  );
  if (permanent == null) return;
  await WorkoutRecords(store)
      .replaceExercise(session.id, id, selected.single, permanent: permanent);
}
