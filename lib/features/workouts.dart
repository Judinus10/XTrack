part of '../main.dart';

const workoutDayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
String workoutDayName(int day) => workoutDayNames[(day - 1).clamp(0, 6).toInt()];

Widget workoutBanner(String? path, {double radius = 16}) {
  final file = path == null || path.isEmpty || path.startsWith('assets/') ? null : File(path);
  final exists = file?.existsSync() ?? false;
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: AspectRatio(
      // Infographics are wide. Contain keeps every label, exercise, and edge visible.
      aspectRatio: 1.5,
      child: ColoredBox(
        color: const Color(0xff10263b),
        child: exists
            ? Image.file(file!, fit: BoxFit.contain, alignment: Alignment.center,
                errorBuilder: (_, __, ___) => const _BannerPlaceholder())
            : const _BannerPlaceholder(),
      ),
    ),
  );
}

class _BannerPlaceholder extends StatelessWidget {
  const _BannerPlaceholder();
  @override Widget build(BuildContext c) => const Center(child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [Icon(Icons.add_photo_alternate_outlined, color: Colors.white70, size: 38), SizedBox(height: 8), Text('Upload your workout image', style: TextStyle(color: Colors.white70))],
  ));
}

Future<String?> pickWorkoutBanner(BuildContext c) async {
  try {
    return await Vault.device.invokeMethod<String>('pickWorkoutImage');
  } catch (e) {
    if (c.mounted) message(c, e);
    return null;
  }
}

Future<void> setupWorkoutDay(BuildContext c, Store s, int weekday, {RowData? existing}) async {
  final defaultName = switch (weekday) {1 => 'Push A', 2 => 'Pull A', 3 => 'Legs A', 4 => 'Push B', 5 => 'Pull B', 6 => 'Legs B', _ => 'Optional workout'};
  final name = await prompt(c, 'Workout name', initial: existing?['name'] ?? defaultName);
  if (name == null || name.trim().isEmpty || !c.mounted) return;
  final image = await pickWorkoutBanner(c);
  if (image == null || !c.mounted) return;
  if (existing == null) {
    await s.save('workout_templates', {
      'name': name.trim(), 'weekday': weekday, 'banner_asset': image,
      'created': DateTime.now().millisecondsSinceEpoch,
    });
  } else {
    await s.change('workout_templates', existing['id'], {'name': name.trim(), 'banner_asset': image});
  }
}

Future<void> createExercise(BuildContext c, Store s) async {
  final name = await prompt(c, 'Exercise name');
  if (name == null || name.trim().isEmpty || !c.mounted) return;
  if (s.rows('exercise_catalog').any((e) => (e['name'] as String).trim().toLowerCase() == name.trim().toLowerCase())) {
    message(c, 'That exercise is already in your library.');
    return;
  }
  final equipment = await prompt(c, 'Equipment (optional)');
  if (equipment == null || !c.mounted) return;
  final unit = await choose(c, 'Weight unit', ['kg', 'lb', 'bodyweight']);
  if (unit == null || !c.mounted) return;
  await s.save('exercise_catalog', {'name': name.trim(), 'equipment': equipment.trim(), 'unit': unit, 'archived': 0});
}

Future<int?> _askPositiveInt(BuildContext c, String title, String initial, {int max = 100}) async {
  final value = await prompt(c, title, initial: initial);
  if (value == null) return null;
  final parsed = int.tryParse(value);
  if (parsed == null || parsed < 1 || parsed > max) throw StateError('Enter a value between 1 and $max.');
  return parsed;
}

Future<void> addExerciseToWorkout(BuildContext c, Store s, RowData template) async {
  var available = s.rows('exercise_catalog').where((e) => e['archived'] == 0).toList();
  if (available.isEmpty) {
    if (await confirm(c, 'Create an exercise first?', 'Add each exercise to your library once, then reuse it in your weekly workouts.') && c.mounted) {
      await createExercise(c, s);
      available = s.rows('exercise_catalog').where((e) => e['archived'] == 0).toList();
    }
  }
  if (available.isEmpty || !c.mounted) return;
  final labels = available.map((e) => '${e['name']} · ${e['equipment'].toString().isEmpty ? e['unit'] : e['equipment']}').toList();
  final selected = await choose(c, 'Choose an exercise', labels);
  if (selected == null || !c.mounted) return;
  final exercise = available[labels.indexOf(selected)];
  if (s.rows('template_exercises').any((r) => r['template'] == template['id'] && r['exercise'] == exercise['id'])) {
    message(c, 'That exercise is already in this workout.');
    return;
  }
  final sets = await _askPositiveInt(c, 'Sets', '3', max: 20);
  if (sets == null || !c.mounted) return;
  final reps = await _askPositiveInt(c, 'Reps per set', '10');
  if (reps == null || !c.mounted) return;
  final unit = exercise['unit'] as String;
  final loadText = unit == 'bodyweight' ? '0' : await prompt(c, 'Starting weight ($unit)', initial: '0');
  if (loadText == null || !c.mounted) return;
  final load = unit == 'bodyweight' ? 0 : minor(loadText);
  if (load == null || load < 0) throw StateError('Enter a valid non-negative weight.');
  final position = s.rows('template_exercises').where((r) => r['template'] == template['id']).length;
  await s.save('template_exercises', {
    'template': template['id'], 'exercise': exercise['id'], 'position': position,
    'target_sets': sets, 'target_reps': reps, 'target_load': load,
  });
}

Future<void> editWorkoutExercise(BuildContext c, Store s, RowData plan) async {
  final exercise = s.rows('exercise_catalog').where((e) => e['id'] == plan['exercise']).firstOrNull;
  if (exercise == null) return;
  final sets = await _askPositiveInt(c, 'Sets', '${plan['target_sets']}', max: 20);
  if (sets == null || !c.mounted) return;
  final reps = await _askPositiveInt(c, 'Reps per set', '${plan['target_reps']}');
  if (reps == null || !c.mounted) return;
  final unit = exercise['unit'] as String;
  final weight = unit == 'bodyweight' ? 0 : minor(await prompt(c, 'Starting weight ($unit)', initial: decimal(plan['target_load'])) ?? '');
  if (weight == null || weight < 0) throw StateError('Enter a valid non-negative weight.');
  await s.change('template_exercises', plan['id'], {'target_sets': sets, 'target_reps': reps, 'target_load': weight});
}

Future<void> reorderWorkoutExercises(Store s, List<RowData> rows, int oldIndex, int newIndex) async {
  if (newIndex > oldIndex) newIndex--;
  final reordered = [...rows]..removeAt(oldIndex)..insert(newIndex, rows[oldIndex]);
  await s.write((t) async {
    for (var i = 0; i < reordered.length; i++) {
      await t.update('template_exercises', {'position': i}, where: 'id=?', whereArgs: [reordered[i]['id']]);
    }
  });
}

Future<void> startWorkout(BuildContext c, Store s, RowData template) async {
  final planned = s.rows('template_exercises').where((r) => r['template'] == template['id']).toList()
    ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
  if (planned.isEmpty) { message(c, 'Add your exercises and set targets before starting.'); return; }
  final current = s.rows('workout_sessions').where((r) => r['ended'] == null).firstOrNull;
  if (current != null) { if (c.mounted) await open<void>(c, WorkoutSessionPage(current['id'])); return; }
  final started = DateTime.now().millisecondsSinceEpoch;
  var sessionId = 0;
  await s.write((t) async {
    sessionId = await t.insert('workout_sessions', {
      'template': template['id'], 'name': template['name'], 'weekday': template['weekday'],
      'day': today, 'banner_asset': template['banner_asset'], 'started': started,
      'active_exercise': planned.first['exercise'],
    });
    for (final plan in planned) {
      final exerciseId = plan['exercise'] as int;
      await t.insert('workout_session_exercises', {'session': sessionId, 'exercise': exerciseId, 'position': plan['position']});
      final prior = await t.rawQuery('''SELECT ws.id FROM workout_sessions ws
        JOIN workout_session_exercises se ON se.session=ws.id
        WHERE se.exercise=? AND ws.ended IS NOT NULL ORDER BY ws.started DESC LIMIT 1''', [exerciseId]);
      List<RowData> oldSets = [];
      if (prior.isNotEmpty) {
        oldSets = await t.query('workout_sets', where: 'session=? AND exercise=?', whereArgs: [prior.first['id'], exerciseId], orderBy: 'set_no');
      }
      final count = plan['target_sets'] as int;
      for (var i = 0; i < count; i++) {
        final old = i < oldSets.length ? oldSets[i] : null;
        await t.insert('workout_sets', {
          'session': sessionId, 'exercise': exerciseId, 'set_no': i + 1,
          'reps': old?['reps'] ?? plan['target_reps'],
          'load': old?['load'] ?? plan['target_load'],
          'started_at': i == 0 && exerciseId == planned.first['exercise'] ? started : null,
        });
      }
    }
  });
  if (c.mounted) await open<void>(c, WorkoutSessionPage(sessionId));
}

class WorkoutSchedulePage extends ConsumerWidget {
  const WorkoutSchedulePage({super.key});
  @override Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    return screen('Workout schedule', feed([
      panel(c, [heading('Your weekly workouts'), note('Set up each training day once. XTrack selects today’s routine automatically.'),
        for (var day = 1; day <= 7; day++) Builder(builder: (_) {
          final template = s.rows('workout_templates').where((r) => r['weekday'] == day).firstOrNull;
          final count = template == null ? 0 : s.rows('template_exercises').where((r) => r['template'] == template['id']).length;
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(backgroundColor: day == DateTime.now().weekday ? green.withAlpha(22) : null, foregroundColor: day == DateTime.now().weekday ? green : null, child: Text('${day}')),
            title: Text(template?['name'] ?? workoutDayName(day)),
            subtitle: Text(template == null ? (day == 7 ? 'Rest day · optional routine' : 'No workout set up') : '$count ${count == 1 ? 'exercise' : 'exercises'} · ${workoutDayName(day)}'),
            trailing: Icon(template == null ? Icons.add : Icons.chevron_right),
            onTap: () async {
              if (template == null) {
                await setupWorkoutDay(c, s, day);
                final created = s.rows('workout_templates').where((r) => r['weekday'] == day).firstOrNull;
                if (created != null && c.mounted) await open<void>(c, WorkoutPlanPage(created['id']));
              }
              else await open<void>(c, WorkoutPlanPage(template['id']));
            },
          );
        }),
      ]),
      panel(c, [heading('Exercise library', action: FilledButton.tonalIcon(onPressed: () => createExercise(c, s), icon: const Icon(Icons.add), label: const Text('Add'))),
        if (s.rows('exercise_catalog').isEmpty) note('Add your exercises once, then select them in any day’s routine.'),
        for (final e in s.rows('exercise_catalog').where((e) => e['archived'] == 0)) ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.fitness_center, color: green), title: Text(e['name']), subtitle: Text('${e['equipment'].isEmpty ? 'Exercise' : e['equipment']} · ${e['unit']}'), trailing: IconButton(tooltip: 'Progress', icon: const Icon(Icons.show_chart), onPressed: () => open<void>(c, ExerciseProgress(e['id'])))),
      ]),
    ]));
  }
}

class WorkoutPlanPage extends ConsumerWidget {
  const WorkoutPlanPage(this.templateId, {super.key});
  final int templateId;
  @override Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final template = s.rows('workout_templates').where((r) => r['id'] == templateId).firstOrNull;
    if (template == null) return screen('Workout', feed([note('This workout was removed.')]));
    final items = s.rows('template_exercises').where((r) => r['template'] == templateId).toList()..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
    final active = s.rows('workout_sessions').where((r) => r['template'] == templateId && r['ended'] == null).firstOrNull;
    final totalSets = items.fold<int>(0, (n, r) => n + (r['target_sets'] as int));
    return screen(template['name'], feed([
      panel(c, [
        Stack(alignment: Alignment.bottomRight, children: [workoutBanner(template['banner_asset']), Padding(padding: const EdgeInsets.all(8), child: FilledButton.tonalIcon(onPressed: () async { final image = await pickWorkoutBanner(c); if (image != null) await s.change('workout_templates', templateId, {'banner_asset': image}); }, icon: const Icon(Icons.upload_file_outlined), label: const Text('Upload image')))]),
        const SizedBox(height: 12),
        note('${workoutDayName(template['weekday'])} · ${items.length} ${items.length == 1 ? 'exercise' : 'exercises'} · $totalSets sets'),
        FilledButton.icon(onPressed: items.isEmpty ? null : () => startWorkout(c, s, template), icon: Icon(active == null ? Icons.play_arrow : Icons.play_circle_outline), label: Text(active == null ? 'Start workout' : 'Continue workout')),
      ]),
      panel(c, [heading('Exercise plan', action: FilledButton.tonalIcon(onPressed: () => addExerciseToWorkout(c, s, template), icon: const Icon(Icons.add), label: const Text('Add exercise'))),
        if (items.isEmpty) note('Add your exercises and choose sets, reps, and starting weights.'),
        ReorderableListView.builder(
          shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), itemCount: items.length,
          onReorder: (a, b) => guard(c, () => reorderWorkoutExercises(s, items, a, b)),
          itemBuilder: (ctx, i) {
            final plan = items[i];
            final ex = s.rows('exercise_catalog').where((e) => e['id'] == plan['exercise']).firstOrNull;
            if (ex == null) return const SizedBox.shrink(key: ValueKey('missing'));
            final load = ex['unit'] == 'bodyweight' ? 'Bodyweight' : '${decimal(plan['target_load'])} ${ex['unit']}';
            return ListTile(
              key: ValueKey(plan['id']), contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.drag_handle), title: Text(ex['name']),
              subtitle: Text('${plan['target_sets']} sets × ${plan['target_reps']} reps · $load'),
              trailing: PopupMenuButton<String>(onSelected: (v) { if (v == 'edit') guard(c, () => editWorkoutExercise(c, s, plan)); if (v == 'remove') guard(c, () => s.remove('template_exercises', plan['id'])); }, itemBuilder: (_) => const [PopupMenuItem(value: 'edit', child: Text('Edit sets, reps and weight')), PopupMenuItem(value: 'remove', child: Text('Remove exercise'))]),
            );
          },
        ),
      ]),
      if (active != null) panel(c, [heading('Workout in progress'), FilledButton.tonal(onPressed: () => open<void>(c, WorkoutSessionPage(active['id'])), child: const Text('Continue workout'))]),
    ]));
  }
}

String _durationText(int seconds) {
  final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60, s = seconds % 60;
  return h > 0 ? '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

class WorkoutSessionPage extends ConsumerStatefulWidget {
  const WorkoutSessionPage(this.sessionId, {super.key});
  final int sessionId;
  @override ConsumerState<WorkoutSessionPage> createState() => _WorkoutSessionState();
}

class _WorkoutSessionState extends ConsumerState<WorkoutSessionPage> {
  Timer? ticker;
  final reps = <int, TextEditingController>{};
  final loads = <int, TextEditingController>{};
  bool busy = false;
  @override void initState() { super.initState(); ticker = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() {}); }); }
  @override void dispose() { ticker?.cancel(); for (final c in reps.values) { c.dispose(); } for (final c in loads.values) { c.dispose(); } super.dispose(); }

  void hydrate(Iterable<RowData> rows) {
    for (final r in rows) {
      final id = r['id'] as int;
      reps.putIfAbsent(id, () => TextEditingController(text: '${r['reps']}'));
      loads.putIfAbsent(id, () => TextEditingController(text: decimal(r['load'])));
    }
  }

  Future<bool> _saveInputs(Store s, List<RowData> rows) async {
    final values = <int, ({int reps, int load})>{};
    for (final row in rows.where((r) => r['completed_at'] == null)) {
      final id = row['id'] as int;
      final rep = int.tryParse(reps[id]?.text ?? '');
      final load = minor(loads[id]?.text ?? '');
      if (rep == null || rep < 1 || load == null || load < 0) { message(context, 'Enter valid reps and a non-negative weight for every unfinished set.'); return false; }
      values[id] = (reps: rep, load: load);
    }
    await s.write((t) async { for (final e in values.entries) { await t.update('workout_sets', {'reps': e.value.reps, 'load': e.value.load}, where: 'id=?', whereArgs: [e.key]); } });
    return true;
  }

  Future<void> _selectExercise(Store s, RowData session, List<RowData> allSets, int exerciseId) async {
    if (session['active_exercise'] == exerciseId) return;
    if (!await _saveInputs(s, allSets) || !mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await s.write((t) async {
      final activeId = session['active_exercise'] as int?;
      if (activeId != null) {
        final running = allSets.where((r) => r['exercise'] == activeId && r['completed_at'] == null && r['started_at'] != null).firstOrNull;
        if (running != null) {
          final seconds = (running['elapsed_seconds'] as int) + ((now - (running['started_at'] as int)) ~/ 1000).clamp(0, 86400).toInt();
          await t.update('workout_sets', {'elapsed_seconds': seconds, 'started_at': null}, where: 'id=?', whereArgs: [running['id']]);
        }
      }
      final next = allSets.where((r) => r['exercise'] == exerciseId && r['completed_at'] == null).toList()..sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int));
      if (next.isNotEmpty && next.first['started_at'] == null) await t.update('workout_sets', {'started_at': now}, where: 'id=?', whereArgs: [next.first['id']]);
      await t.update('workout_sessions', {'active_exercise': exerciseId}, where: 'id=?', whereArgs: [widget.sessionId]);
    });
  }

  Future<void> _completeSet(Store s, RowData session, List<RowData> allSets, List<RowData> exerciseOrder, RowData activeSet) async {
    if (!await _saveInputs(s, allSets) || !mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final currentId = activeSet['exercise'] as int;
    final activeStarted = activeSet['started_at'] as int? ?? now;
    final elapsed = (activeSet['elapsed_seconds'] as int) + ((now - activeStarted) ~/ 1000).clamp(0, 86400).toInt();
    final currentSets = allSets.where((r) => r['exercise'] == currentId).toList()..sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int));
    final nextSet = currentSets.where((r) => r['completed_at'] == null && r['id'] != activeSet['id']).firstOrNull;
    RowData? nextExercise;
    if (nextSet == null) {
      final currentIndex = exerciseOrder.indexWhere((r) => r['exercise'] == currentId);
      final after = [...exerciseOrder.skip(currentIndex + 1), ...exerciseOrder.take(currentIndex + 1)];
      for (final item in after) {
        if (allSets.any((r) => r['exercise'] == item['exercise'] && r['completed_at'] == null && r['id'] != activeSet['id'])) { nextExercise = item; break; }
      }
    }
    await s.write((t) async {
      await t.update('workout_sets', {'completed_at': now, 'elapsed_seconds': elapsed, 'started_at': null}, where: 'id=?', whereArgs: [activeSet['id']]);
      if (nextSet != null) {
        await t.update('workout_sets', {'started_at': now}, where: 'id=?', whereArgs: [nextSet['id']]);
      } else if (nextExercise != null) {
        final candidate = allSets.where((r) => r['exercise'] == nextExercise!['exercise'] && r['completed_at'] == null && r['id'] != activeSet['id']).toList()..sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int));
        if (candidate.isNotEmpty) await t.update('workout_sets', {'started_at': now}, where: 'id=?', whereArgs: [candidate.first['id']]);
        await t.update('workout_sessions', {'active_exercise': nextExercise['exercise']}, where: 'id=?', whereArgs: [widget.sessionId]);
      }
    });
  }

  Future<void> _changeBanner(Store s, RowData session) async {
    final asset = await pickWorkoutBanner(context);
    if (asset == null || !mounted) return;
    await s.change('workout_sessions', widget.sessionId, {'banner_asset': asset});
    final templateId = session['template'] as int?;
    if (templateId != null) await s.change('workout_templates', templateId, {'banner_asset': asset});
  }

  @override Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final session = s.rows('workout_sessions').where((r) => r['id'] == widget.sessionId).firstOrNull;
    if (session == null) return screen('Workout', feed([note('This workout session is no longer available.')]));
    final finished = session['ended'] != null;
    final order = s.rows('workout_session_exercises').where((r) => r['session'] == widget.sessionId).toList()..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
    final allSets = s.rows('workout_sets').where((r) => r['session'] == widget.sessionId).toList();
    hydrate(allSets);
    final activeExercise = session['active_exercise'] as int?;
    final selectedExercise = order.where((r) => r['exercise'] == activeExercise).firstOrNull ?? order.firstOrNull;
    final exerciseId = selectedExercise?['exercise'] as int?;
    final exercise = exerciseId == null ? null : s.rows('exercise_catalog').where((e) => e['id'] == exerciseId).firstOrNull;
    final exerciseSets = exerciseId == null ? <RowData>[] : (allSets.where((r) => r['exercise'] == exerciseId).toList()..sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int)));
    final activeSet = exerciseSets.where((r) => r['completed_at'] == null).firstOrNull;
    final started = session['started'] as int;
    final ended = session['ended'] as int?;
    final elapsed = (((ended ?? DateTime.now().millisecondsSinceEpoch) - started) ~/ 1000).clamp(0, 7 * 86400).toInt();
    final completedSets = allSets.where((r) => r['completed_at'] != null).length;
    final totalSets = allSets.length;
    final completedExercises = order.where((e) => allSets.where((r) => r['exercise'] == e['exercise']).every((r) => r['completed_at'] != null)).length;

    Future<void> saveProgress() async { if (await _saveInputs(s, allSets) && c.mounted) message(c, 'Progress saved. The workout timer is still running.'); }
    Future<void> finishWorkout() async {
      if (!await confirm(c, 'Finish this workout?', 'The automatic timer will stop and your completed sets and workout duration will be saved.')) return;
      if (!c.mounted || !await _saveInputs(s, allSets)) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final current = allSets.where((r) => r['exercise'] == session['active_exercise'] && r['completed_at'] == null && r['started_at'] != null).firstOrNull;
      await s.write((t) async {
        if (current != null) {
          final setSeconds = (current['elapsed_seconds'] as int) + ((now - (current['started_at'] as int)) ~/ 1000).clamp(0, 86400).toInt();
          await t.update('workout_sets', {'elapsed_seconds': setSeconds, 'started_at': null}, where: 'id=?', whereArgs: [current['id']]);
        }
        await t.update('workout_sessions', {'ended': now}, where: 'id=?', whereArgs: [widget.sessionId]);
      });
      if (c.mounted) Navigator.pop(c);
    }

    return Scaffold(
      appBar: AppBar(title: Text('${session['name']} · ${workoutDayName(session['weekday'])}')),
      body: SafeArea(child: feed([
        panel(c, [
          Stack(alignment: Alignment.bottomRight, children: [workoutBanner(session['banner_asset']), Padding(padding: const EdgeInsets.all(8), child: FilledButton.tonalIcon(onPressed: finished ? null : () => _changeBanner(s, session), icon: const Icon(Icons.upload_file_outlined), label: const Text('Upload banner')))]),
          const SizedBox(height: 12),
          Row(children: [const Icon(Icons.timer_outlined, color: green), const SizedBox(width: 8), Text(_durationText(elapsed), style: Theme.of(c).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)), const SizedBox(width: 10), const Expanded(child: Text('Timer tracks automatically until you finish.'))]),
          const SizedBox(height: 10),
          Text('$completedExercises of ${order.length} exercises · $completedSets of $totalSets sets'),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: totalSets == 0 ? 0 : completedSets / totalSets, color: green, minHeight: 7, borderRadius: BorderRadius.circular(8)),
        ]),
        if (exercise != null) panel(c, [
          Row(children: [Expanded(child: heading(exercise['name'])), IconButton(tooltip: 'Exercise progress', onPressed: () => open<void>(c, ExerciseProgress(exercise['id'])), icon: const Icon(Icons.show_chart))]),
          if (exercise['equipment'].toString().isNotEmpty) note('${exercise['equipment']} · ${exercise['unit']}'),
          if (activeSet != null && !finished) Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: green.withAlpha(18), borderRadius: BorderRadius.circular(14)), child: Row(children: [const Icon(Icons.timer, color: green), const SizedBox(width: 8), Text('Set ${activeSet['set_no']} time · ${_durationText((activeSet['elapsed_seconds'] as int) + (activeSet['started_at'] == null ? 0 : ((DateTime.now().millisecondsSinceEpoch - (activeSet['started_at'] as int)) ~/ 1000)))}', style: const TextStyle(fontWeight: FontWeight.w700))])),
          for (final set in exerciseSets) _WorkoutSetRow(
            row: set, repController: reps[set['id']]!, loadController: loads[set['id']]!,
            unit: exercise['unit'], isActive: set['id'] == activeSet?['id'], readOnly: finished || set['completed_at'] != null,
            onComplete: set['id'] == activeSet?['id'] && !finished ? () => guard(c, () => _completeSet(s, session, allSets, order, set)) : null,
          ),
          if (activeSet == null) note('All sets for this exercise are complete. Select another exercise below or finish the workout.'),
        ]),
        panel(c, [heading('Exercises · tap to switch'),
          for (final item in order) Builder(builder: (_) {
            final ex = s.rows('exercise_catalog').where((r) => r['id'] == item['exercise']).firstOrNull;
            if (ex == null) return const SizedBox.shrink();
            final sets = allSets.where((r) => r['exercise'] == item['exercise']).toList();
            final done = sets.where((r) => r['completed_at'] != null).length;
            final selected = item['exercise'] == exerciseId;
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(backgroundColor: selected ? green.withAlpha(22) : null, foregroundColor: selected ? green : null, child: Text('${item['position'] + 1}')),
              title: Text(ex['name'], style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.normal)),
              subtitle: Text('$done/${sets.length} sets'),
              trailing: selected ? const Icon(Icons.radio_button_checked, color: green) : const Icon(Icons.chevron_right),
              onTap: finished || selected ? null : () => guard(c, () => _selectExercise(s, session, allSets, item['exercise'])),
            );
          }),
        ]),
      ])),
      bottomNavigationBar: finished ? null : SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Row(children: [
        Expanded(child: OutlinedButton(onPressed: busy ? null : () => guard(c, saveProgress), child: const Text('Save progress'))),
        const SizedBox(width: 10),
        Expanded(child: FilledButton.icon(onPressed: busy ? null : () => guard(c, finishWorkout), icon: const Icon(Icons.check), label: const Text('Finish workout'))),
      ]))),
    );
  }
}

class _WorkoutSetRow extends StatelessWidget {
  const _WorkoutSetRow({required this.row, required this.repController, required this.loadController, required this.unit, required this.isActive, required this.readOnly, this.onComplete});
  final RowData row;
  final TextEditingController repController, loadController;
  final String unit;
  final bool isActive, readOnly;
  final VoidCallback? onComplete;
  @override Widget build(BuildContext c) {
    final done = row['completed_at'] != null;
    final elapsed = _durationText(row['elapsed_seconds'] as int);
    return Container(
      margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: done ? green.withAlpha(18) : null, borderRadius: BorderRadius.circular(14), border: Border.all(color: isActive ? green : Theme.of(c).dividerColor, width: isActive ? 1.5 : 1)),
      child: Column(children: [
        Row(children: [Expanded(child: Text('Set ${row['set_no']}', style: const TextStyle(fontWeight: FontWeight.w700))), if (done) Row(children: [const Icon(Icons.check_circle, color: green, size: 18), const SizedBox(width: 4), Text('Done · $elapsed')]) else if (isActive) const Text('Current set', style: TextStyle(color: green, fontWeight: FontWeight.w700)) else const Text('Up next')]),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: TextField(controller: repController, readOnly: readOnly, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Reps', isDense: true))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: loadController, readOnly: readOnly || unit == 'bodyweight', keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: unit == 'bodyweight' ? 'Load' : 'Weight ($unit)', isDense: true))),
          if (onComplete != null) ...[const SizedBox(width: 8), IconButton.filled(onPressed: onComplete, tooltip: 'Complete set', icon: const Icon(Icons.check))],
        ]),
      ]),
    );
  }
}

class ExerciseProgress extends ConsumerWidget {
  const ExerciseProgress(this.exerciseId, {super.key});
  final int exerciseId;
  @override Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final exercise = s.rows('exercise_catalog').where((r) => r['id'] == exerciseId).firstOrNull;
    if (exercise == null) return screen('Exercise progress', feed([note('Exercise not found.')]));
    final sessions = s.rows('workout_sessions').where((session) => session['ended'] != null && s.rows('workout_session_exercises').any((e) => e['session'] == session['id'] && e['exercise'] == exerciseId)).toList()..sort((a, b) => (a['started'] as int).compareTo(b['started'] as int));
    final points = <FlSpot>[];
    for (var i = 0; i < sessions.length; i++) {
      final sets = s.rows('workout_sets').where((r) => r['session'] == sessions[i]['id'] && r['exercise'] == exerciseId).toList();
      if (sets.isNotEmpty) points.add(FlSpot(i.toDouble(), sets.map((r) => r['load'] as int).reduce((a, b) => a > b ? a : b) / 100));
    }
    return screen('${exercise['name']} progress', feed([
      panel(c, [heading('Weight over completed sessions'), if (points.isEmpty) note('Complete a workout with this exercise to start the chart.'), if (points.isNotEmpty) SizedBox(height: 210, child: LineChart(LineChartData(minX: 0, maxX: (points.length - 1).clamp(1, 1 << 20).toDouble(), titlesData: const FlTitlesData(show: false), gridData: const FlGridData(show: false), borderData: FlBorderData(show: false), lineBarsData: [LineChartBarData(spots: points, color: green, barWidth: 3, dotData: const FlDotData(show: true))])))]),
      panel(c, [heading('Recent workouts'), for (final session in sessions.reversed.take(12)) Builder(builder: (_) { final sets = s.rows('workout_sets').where((r) => r['session'] == session['id'] && r['exercise'] == exerciseId).toList(); return ListTile(contentPadding: EdgeInsets.zero, title: Text(session['day']), subtitle: Text('${sets.length} sets'), trailing: Text('${decimal(sets.map((r) => r['load'] as int).fold<int>(0, (a, b) => a > b ? a : b))} ${exercise['unit']}')); })]),
    ]));
  }
}
