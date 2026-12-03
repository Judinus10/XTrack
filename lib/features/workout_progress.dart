part of '../main.dart';

const _periods = [
  'This Week',
  'Last Week',
  'This Month',
  'Last Month',
  'Last 3 Months',
  'Last 6 Months',
  'This Year',
  'Custom Date Range',
];

DateTimeRange? _gymRange(String period, DateTimeRange? custom, DateTime now) {
  final day = DateUtils.dateOnly(now);
  final monday = shift(day, 1 - day.weekday);
  DateTime month(int offset) => DateTime(day.year, day.month + offset);
  return switch (period) {
    'This Week' => DateTimeRange(start: monday, end: shift(monday, 6)),
    'Last Week' =>
      DateTimeRange(start: shift(monday, -7), end: shift(monday, -1)),
    'This Month' => DateTimeRange(start: month(0), end: shift(month(1), -1)),
    'Last Month' => DateTimeRange(start: month(-1), end: shift(month(0), -1)),
    'Last 3 Months' => DateTimeRange(start: month(-2), end: day),
    'Last 6 Months' => DateTimeRange(start: month(-5), end: day),
    'This Year' =>
      DateTimeRange(start: DateTime(day.year), end: DateTime(day.year, 12, 31)),
    'Custom Date Range' => custom,
    _ => null,
  };
}

bool _withinGymRange(Object? day, DateTimeRange? range) {
  if (range == null) return true;
  final text = day as String;
  return text.compareTo(dayKey(range.start)) >= 0 &&
      text.compareTo(dayKey(range.end)) <= 0;
}

Future<DateTimeRange?> _chooseGymRange(
        BuildContext c, DateTimeRange? initial) =>
    showDateRangePicker(
        context: c,
        firstDate: DateTime(1900),
        lastDate: DateTime(2100),
        initialDateRange: initial);

Widget _gymPeriod(
        String selected, List<String> values, ValueChanged<String> changed) =>
    _exerciseDropdown('Period', selected, _sameLabels(values), changed);

bool _atWorkoutLocation(RowData row, String location) =>
    location.isEmpty || actualWorkoutLocation(row) == location;

Widget _workoutLocationFilter(String value, ValueChanged<String> changed) =>
    _exerciseDropdown('Training location', value,
        {'': 'All locations', ...trainingLocations}, changed);

Widget _historyTile(BuildContext c, _GymSession session) {
  final totals = _GymTotals([session]);
  final row = session.row;
  return ListTile(
    title: Text(row['name'] as String),
    leading: const Icon(Icons.history),
    subtitle: Text([
      '${row['day']} · ${_workoutDurationLabel(row)}',
      _workoutMethod(row),
      _workoutLocationLabel(row),
      if (session.manual) ...[
        session.exercises
            .where(session.exerciseDone)
            .map((item) => _exerciseName(_definition(item)))
            .join(', '),
        if ((row['location'] as String? ?? '').isNotEmpty)
          row['location'] as String,
        if ((row['notes'] as String? ?? '').isNotEmpty) row['notes'] as String,
      ] else
        '${session.finishedExercises} exercises · ${totals.sets} sets'
            '${totals.volume > 0 ? ' · ${_gymNumber(totals.volume)} kg' : ''}',
    ].join('\n')),
    trailing: const Icon(Icons.chevron_right),
    onTap: () =>
        open<void>(c, WorkoutSummaryPage(session.id, historical: true)),
  );
}

class GymHistory extends ConsumerStatefulWidget {
  const GymHistory({required this.header, super.key});
  final Widget header;
  @override
  ConsumerState<GymHistory> createState() => _GymHistoryState();
}

class _GymHistoryState extends ConsumerState<GymHistory> {
  String period = 'All', query = '', routine = '', location = '';
  DateTimeRange? custom;

  @override
  Widget build(BuildContext c) {
    final store = ref.watch(storeProvider);
    final all = _GymData(store).history.toList();
    String routineKey(_GymSession session) =>
        session.row['template']?.toString() ?? 'name:${session.row['name']}';
    final routineLabels = <String, String>{
      '': 'All routines',
      for (final session in all.reversed)
        routineKey(session): session.row['name'] as String,
    };
    final range = _gymRange(period, custom, DateTime.now());
    final filtered = all.where((session) {
      if (!_withinGymRange(session.row['day'], range)) return false;
      if (!_atWorkoutLocation(session.row, location)) return false;
      if (routine.isNotEmpty &&
          routineLabels.containsKey(routine) &&
          routineKey(session) != routine) return false;
      final searchable = exerciseNameKey([
        session.row['name'],
        for (final item in session.exercises)
          if (!session.manual || session.exerciseDone(item))
            _exerciseName(_definition(item)),
      ].join(' '));
      return exerciseNameKey(query).split(' ').every(searchable.contains);
    }).toList();
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: filtered.length + 1,
      itemBuilder: (c, index) {
        if (index > 0) return _historyTile(c, filtered[index - 1]);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          widget.header,
          heading('Workout history'),
          const SizedBox(height: 8),
          TextField(
              decoration: const InputDecoration(
                  labelText: 'Search routine or exercise',
                  prefixIcon: Icon(Icons.search)),
              onChanged: (text) => setState(() => query = text)),
          const SizedBox(height: 8),
          _gymPeriod(period, const [
            'All',
            'This Week',
            'This Month',
            'Last Month',
            'Custom Date Range'
          ], (value) async {
            if (value == 'Custom Date Range') {
              final dates = await _chooseGymRange(c, custom);
              if (!mounted || dates == null) return;
              custom = dates;
            }
            setState(() => period = value);
          }),
          _workoutLocationFilter(
              location, (value) => setState(() => location = value)),
          if (routineLabels.length > 1)
            _exerciseDropdown(
                'Workout routine',
                routineLabels.containsKey(routine) ? routine : '',
                routineLabels,
                (value) => setState(() => routine = value)),
          if (period == 'Custom Date Range' && range != null)
            note('${dayKey(range.start)} to ${dayKey(range.end)}'),
          if (filtered.isEmpty)
            note('No completed workouts match these filters.'),
        ]);
      },
    );
  }
}

class WorkoutSummaryPage extends ConsumerWidget {
  const WorkoutSummaryPage(this.sessionId,
      {this.historical = false, super.key});
  final int sessionId;
  final bool historical;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    final data = _GymData(store);
    final session =
        data.history.where((item) => item.id == sessionId).firstOrNull;
    if (session == null)
      return screen(
          'Workout summary', feed([note('Workout summary unavailable.')]));
    final row = session.row;
    final totals = _GymTotals([session]);
    final end = row['ended'] as int?;
    final time = MaterialLocalizations.of(c);
    final achieved = <String>[];
    if (!historical && end != null) {
      for (final item in session.exercises) {
        final exercise = item['exercise'];
        final current = _exerciseRecords([session], exercise);
        final prior = _exerciseRecords(
            data.history.where((other) =>
                other.id != sessionId &&
                (other.manual
                    ? (other.row['day'] as String)
                            .compareTo(row['day'] as String) <
                        0
                    : (other.row['ended'] as int) < end)),
            exercise);
        for (final record in current.entries) {
          final old = prior[record.key];
          if (old == null) continue;
          if (record.key.startsWith('Best pace') ||
                  record.key.startsWith('Lowest assistance')
              ? record.value < old
              : record.value > old) {
            achieved.add('${_exerciseName(_definition(item))} · ${record.key}');
          }
        }
      }
    }
    return Scaffold(
      appBar: AppBar(
          title: Text(historical ? 'Workout details' : 'Workout summary'),
          actions: [
            if (historical)
              PopupMenuButton<String>(
                onSelected: (action) => guard(c, () async {
                  if (action == 'edit') {
                    await open<int>(c, _ManualWorkoutPage(session: session));
                    return;
                  }
                  if (!await confirm(c, 'Delete this workout?',
                      'The session and its recorded sets will be removed from history and progress.'))
                    return;
                  await WorkoutRecords(store)
                      .delete(sessionId, historical: true);
                  if (c.mounted) Navigator.pop(c);
                }),
                itemBuilder: (_) => [
                  if (session.manual)
                    const PopupMenuItem(
                        value: 'edit', child: Text('Edit manual workout')),
                  const PopupMenuItem(
                      value: 'delete', child: Text('Delete workout'))
                ],
              ),
          ]),
      body: feed([
        panel(c, [
          if (!historical)
            const Icon(Icons.check_circle, color: green, size: 42),
          if ((row['banner_asset'] as String? ?? '').isNotEmpty)
            GestureDetector(
                onTap: () => openWorkoutImage(c, row['banner_asset']),
                child: workoutBanner(row['banner_asset'])),
          heading(!historical ? 'Workout completed' : row['name'] as String),
          if (!historical) Text(row['name'] as String),
          Text(_workoutMethod(row)),
          Text(_workoutLocationLabel(row)),
          if (session.manual) ...[
            Text(row['day'] as String),
            if ((row['location'] as String? ?? '').isNotEmpty)
              Text('Location: ${row['location']}'),
            Text(row['manual_mode'] == 'entire'
                ? 'Entire routine'
                : 'Selected exercises'),
          ] else
            Text(
                '${row['day']} · ${time.formatTimeOfDay(TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(row['started'] as int)))} to '
                '${time.formatTimeOfDay(TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(end!)))}'),
          if ((row['description'] as String? ?? '').isNotEmpty)
            note(row['description'] as String),
          if (!session.manual && (row['planned_minutes'] as int? ?? 0) > 0)
            Text('Planned · ${row['planned_minutes']} min'),
        ]),
        panel(c, [
          heading('Session totals'),
          Text(session.manual
              ? 'Duration: ${_workoutDurationLabel(row)}'
              : '${_durationText(workoutMilliseconds(row, end!) ~/ 1000)} elapsed · ${_durationText(totals.seconds)} active'),
          Text(
              '${session.finishedExercises} exercises completed · ${session.performedExercises} performed · ${session.skipped} skipped'),
          Text(session.manual && totals.sets == 0
              ? 'Sets: Not Tracked'
              : '${totals.sets} completed sets'
                  '${!session.manual || totals.reps > 0 ? ' · ${totals.reps} reps' : ''}'
                  '${!session.manual || totals.hasVolume ? ' · ${_gymNumber(totals.volume)} kg volume' : ''}'),
          if ((row['notes'] as String? ?? '').trim().isNotEmpty)
            note(row['notes'] as String),
          if (achieved.isNotEmpty) ...[
            heading('Personal records achieved'),
            for (final label in achieved) Text(label),
          ],
        ]),
        for (final item in session.exercises)
          if (!session.manual || session.exerciseDone(item))
            panel(c, [
              heading(_exerciseName(_definition(item))),
              if (item['skipped'] == 1)
                note(item['replaced_by'] != null
                    ? 'Replaced during workout'
                    : 'Skipped'),
              if (session.forExercise(item['exercise']).isEmpty)
                note('No sets recorded.'),
              for (final set in session.forExercise(item['exercise']))
                ListTile(
                  title: Text(
                      'Set ${set['set_no']} · ${isCompletedWorkoutSet(set) ? 'Completed' : 'Unfinished'}'),
                  subtitle: Text(_setResult(set, _definition(item))),
                  trailing: historical &&
                          !session.manual &&
                          isCompletedWorkoutSet(set)
                      ? IconButton(
                          tooltip: 'Correct set',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => guard(c, () async {
                                if (await confirm(c, 'Correct this set?',
                                        'Saved changes update the workout and related progress statistics.') &&
                                    c.mounted) {
                                  await _editGymSet(c, store, sessionId, set,
                                      _definition(item),
                                      historical: true);
                                }
                              }))
                      : null,
                ),
            ]),
        if (!historical)
          FilledButton(
              onPressed: () => Navigator.popUntil(c, (route) => route.isFirst),
              child: const Text('Done')),
      ]),
    );
  }
}

class _TrainingDay {
  const _TrainingDay(
      this.date, this.sessions, this.scheduled, this.rest, this.met);
  final DateTime date;
  final List<_GymSession> sessions;
  final bool scheduled, rest, met;
}

List<_TrainingDay> _trainingDays(
    Store store, DateTimeRange range, DateTime now, List<_GymSession> history,
    {String location = ''}) {
  final byDate = <Object?, List<_GymSession>>{};
  for (final session in history) {
    byDate.putIfAbsent(session.row['day'], () => []).add(session);
  }
  final settings = {
    for (final row in store.rows('settings'))
      row['key']: row['value'] as String?,
  };
  final schedule = {
    for (final row in store.rows('workout_schedule')) row['weekday']: row
  };
  String status(DateTime day, String place) {
    if (day.isBefore(DateUtils.dateOnly(now))) {
      return settings['${place}_schedule_${dayKey(day)}'] ?? '';
    }
    final row = schedule[day.weekday];
    if (row?[place == 'home' ? 'home_rest' : 'rest'] == 1) return 'rest';
    final template = row?[place == 'home' ? 'home_template' : 'template'];
    return template == null ? '' : 'training:$template';
  }

  return [
    for (var day = range.start; !day.isAfter(range.end); day = shift(day, 1))
      (() {
        final sessions = byDate[dayKey(day)] ?? const <_GymSession>[];
        final statuses = {
          for (final place in trainingLocations.keys)
            if (location.isEmpty || location == place)
              place: status(day, place),
        };
        final assignments = {
          for (final entry in statuses.entries)
            if (entry.value.startsWith('training:'))
              entry.key: int.tryParse(entry.value.substring(9)),
        };
        final met = assignments.isNotEmpty &&
            assignments.entries.every((entry) =>
                entry.value != null &&
                sessions.any((session) => workoutFulfillsAssignment(
                    session.row, entry.key, entry.value!)));
        return _TrainingDay(
          day,
          sessions
              .where((session) => _atWorkoutLocation(session.row, location))
              .toList(),
          assignments.isNotEmpty,
          assignments.isEmpty && statuses.containsValue('rest'),
          met,
        );
      })(),
  ];
}

Future<void> _showGymSessions(
        BuildContext c, String title, List<_GymSession> sessions) =>
    open<void>(
        c,
        Scaffold(
            appBar: AppBar(title: Text(title)),
            body: sessions.isEmpty
                ? const Center(child: Text('No completed workouts.'))
                : ListView.builder(
                    itemCount: sessions.length,
                    itemBuilder: (c, i) => _historyTile(c, sessions[i]))));

class _Calendar extends ConsumerStatefulWidget {
  const _Calendar(this.location);
  final String location;
  @override
  ConsumerState<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends ConsumerState<_Calendar> {
  DateTime month = DateUtils.dateOnly(DateTime.now());
  @override
  Widget build(BuildContext c) {
    final store = ref.watch(storeProvider);
    final now = DateTime.now();
    final start = DateTime(month.year, month.month);
    final last = DateTime(month.year, month.month + 1, 0);
    final days = _trainingDays(store, DateTimeRange(start: start, end: last),
        now, _GymData(store).history.toList(),
        location: widget.location);
    return Scaffold(
        appBar: AppBar(title: const Text('Workout calendar')),
        body: feed([
          Row(children: [
            IconButton(
                tooltip: 'Previous month',
                onPressed: () => setState(
                    () => month = DateTime(month.year, month.month - 1)),
                icon: const Icon(Icons.chevron_left)),
            Expanded(
                child: Text('${months[month.month - 1]} ${month.year}',
                    textAlign: TextAlign.center)),
            IconButton(
                tooltip: 'Next month',
                onPressed: () => setState(
                    () => month = DateTime(month.year, month.month + 1)),
                icon: const Icon(Icons.chevron_right)),
          ]),
          GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final name in weekdays) Center(child: Text(name)),
                for (var i = 1; i < start.weekday; i++) const SizedBox.shrink(),
                for (final day in days)
                  Builder(builder: (c) {
                    final training = day.scheduled;
                    final completed = day.sessions.isNotEmpty || day.met;
                    final missed = training &&
                        !day.met &&
                        day.date.isBefore(DateUtils.dateOnly(now));
                    final status = missed
                        ? 'Missed scheduled workout'
                        : training
                            ? 'Scheduled workout'
                            : day.rest
                                ? 'Rest day'
                                : 'No recorded schedule';
                    return InkWell(
                      onTap: () {
                        if (day.sessions.length == 1) {
                          open<void>(
                              c,
                              WorkoutSummaryPage(day.sessions.single.id,
                                  historical: true));
                        } else if (day.sessions.length > 1) {
                          _showGymSessions(c, dayKey(day.date), day.sessions);
                        } else {
                          message(c, '${dayKey(day.date)} · $status');
                        }
                      },
                      child: Tooltip(
                        message:
                            completed ? 'Completed workout · $status' : status,
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text('${day.date.day}'),
                              Icon(
                                  completed
                                      ? Icons.check_circle
                                      : missed
                                          ? Icons.event_busy
                                          : training
                                              ? Icons.event
                                              : day.rest
                                                  ? Icons.bedtime_outlined
                                                  : Icons.remove,
                                  color: missed
                                      ? Theme.of(c).colorScheme.error
                                      : completed
                                          ? green
                                          : null,
                                  size: 14),
                            ]),
                      ),
                    );
                  }),
              ]),
          note('Completed, scheduled, rest, missed, or no recorded schedule.'),
        ]));
  }
}

class _MuscleExposure {
  double sets = 0, volume = 0;
  String last = '';
  final exercises = <Object?>{};
  final days = <String>{};
  void add(RowData item, String day, List<RowData> completed, double share) {
    sets += completed.length * share;
    for (final set in completed) {
      volume += workoutVolumeKg(set, _definition(item)) * share;
    }
    exercises.add(item['exercise']);
    days.add(day);
    if (day.compareTo(last) > 0) last = day;
  }
}

Map<String, _MuscleExposure> _muscleExposure(List<_GymSession> sessions,
    {String? group, bool secondary = false}) {
  final data = <String, _MuscleExposure>{
    if (group == null && !secondary)
      for (final name in exerciseRegions.keys
          .where((key) => !['Cardio', 'Mobility', 'Custom'].contains(key)))
        name: _MuscleExposure(),
    if (group != null)
      for (final target in exerciseRegions[group] ?? <String>[])
        target: _MuscleExposure(),
  };
  for (final session in sessions) {
    final day = session.row['day'] as String;
    for (final item in session.exercises) {
      final exercise = _definition(item);
      final regions = _exerciseRegions(exercise);
      final primary = _exerciseGroup(exercise, regions);
      final groups = secondary
          ? (_exerciseStrings(exercise, 'secondary_groups').toSet()
            ..remove(primary))
          : {primary};
      final completed = session
          .forExercise(item['exercise'])
          .where(isCompletedWorkoutSet)
          .toList();
      if (!session.performed(item['exercise']) ||
          (group != null && !groups.contains(group))) continue;
      final targets =
          group == null ? groups : (regions[group]?.toSet() ?? <String>{});
      final keys = targets.isEmpty && group != null ? {'Unspecified'} : targets;
      final divisor =
          keys.length * (secondary && group != null ? groups.length : 1);
      for (final key in keys) {
        data
            .putIfAbsent(key, _MuscleExposure.new)
            .add(item, day, completed, 1 / divisor);
      }
    }
  }
  return data;
}

Widget _exposureRows(BuildContext c, Map<String, _MuscleExposure> data,
    {ValueChanged<String>? select}) {
  final entries = data.entries.toList()
    ..sort((a, b) => b.value.sets.compareTo(a.value.sets));
  final max = entries.firstOrNull?.value.sets ?? 0;
  return Column(children: [
    if (max == 0) note('No completed sets for this period.'),
    for (final entry in entries)
      ListTile(
        title: Text(entry.key),
        subtitle:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          LinearProgressIndicator(value: max > 0 ? entry.value.sets / max : 0),
          Text([
            if (entry.value.sets > 0) '${_gymNumber(entry.value.sets)} sets',
            '${entry.value.exercises.length} exercises',
            '${entry.value.days.length} days',
            if (entry.value.volume > 0) '${_gymNumber(entry.value.volume)} kg',
          ].join(' · ')),
          if (entry.value.last.isNotEmpty)
            Text('Last trained ${entry.value.last}'),
        ]),
        trailing: select == null ? null : const Icon(Icons.chevron_right),
        onTap: select == null ? null : () => select(entry.key),
      ),
  ]);
}

class GymProgress extends ConsumerStatefulWidget {
  const GymProgress({required this.header, super.key});
  final Widget header;
  @override
  ConsumerState<GymProgress> createState() => _GymProgressState();
}

class _GymProgressState extends ConsumerState<GymProgress> {
  String period = 'This Week', location = '';
  String durationGrouping = 'Daily';
  bool secondary = false;
  DateTimeRange? custom;

  Map<String, List<_TrainingDay>> _buckets(
      List<_TrainingDay> days, String grouping) {
    final result = <String, List<_TrainingDay>>{};
    for (final day in days) {
      final date = day.date;
      final key = switch (grouping) {
        'Weekly' => dayKey(shift(date, 1 - date.weekday)),
        'Monthly' => dayKey(date).substring(0, 7),
        _ => dayKey(date),
      };
      result.putIfAbsent(key, () => []).add(day);
    }
    return result;
  }

  Widget _bars(BuildContext c, Map<String, List<_TrainingDay>> buckets,
      {required bool frequency}) {
    if (buckets.isEmpty) return note('No dates in this period.');
    final entries = buckets.entries.toList();
    final workouts = entries
        .map((entry) => entry.value.expand((day) => day.sessions).toList())
        .toList();
    final values = workouts.map((sessions) {
      if (frequency) return sessions.length.toDouble();
      final totals = _GymTotals(sessions);
      return totals.durations == 0 ? null : totals.seconds / 60;
    }).toList();
    if (!frequency && values.every((value) => value == null)) {
      return note('No tracked or actual durations in this period.');
    }
    final scheduled = entries
        .map((entry) => entry.value.where((d) => d.scheduled).length.toDouble())
        .toList();
    final rest = entries
        .map((entry) => entry.value.where((d) => d.rest).length.toDouble())
        .toList();
    return LayoutBuilder(
        builder: (c, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                  width: (entries.length * 40.0)
                      .clamp(constraints.maxWidth, double.infinity),
                  height: 170,
                  child: BarChart(BarChartData(
                    barTouchData: BarTouchData(
                        handleBuiltInTouches: false,
                        touchCallback: (event, response) {
                          final index = response?.spot?.touchedBarGroupIndex;
                          if (event is FlTapUpEvent && index != null) {
                            _showGymSessions(
                                c, entries[index].key, workouts[index]);
                          }
                        }),
                    titlesData: FlTitlesData(
                      leftTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false)),
                      rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false)),
                      topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false)),
                      bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 26,
                              getTitlesWidget: (x, _) {
                                final i = x.toInt();
                                if (i < 0 || i >= entries.length)
                                  return const SizedBox.shrink();
                                final key = entries[i].key;
                                return Text(
                                    key.length == 7
                                        ? months[
                                            int.parse(key.substring(5)) - 1]
                                        : entries.length == 7
                                            ? weekdays[entries[i]
                                                    .value
                                                    .first
                                                    .date
                                                    .weekday -
                                                1]
                                            : key.substring(5),
                                    style: const TextStyle(fontSize: 9));
                              })),
                    ),
                    borderData: FlBorderData(show: false),
                    maxY: [
                          ...values.whereType<double>(),
                          if (frequency) ...scheduled,
                          if (frequency) ...rest
                        ].fold<double>(1, (a, b) => a > b ? a : b) *
                        1.15,
                    barGroups: [
                      for (var i = 0; i < entries.length; i++)
                        BarChartGroupData(x: i, barsSpace: 2, barRods: [
                          if (values[i] case final double value)
                            BarChartRodData(
                                width: frequency ? 8 : 14,
                                color: green,
                                toY: value),
                          if (frequency) ...[
                            BarChartRodData(
                                width: 6,
                                color: Theme.of(c).colorScheme.tertiary,
                                toY: scheduled[i]),
                            BarChartRodData(
                                width: 6,
                                color: Theme.of(c).colorScheme.outline,
                                toY: rest[i]),
                          ],
                        ]),
                    ],
                  ))),
            ));
  }

  @override
  Widget build(BuildContext c) {
    final store = ref.watch(storeProvider);
    final history = _GymData(store).history.toList();
    final now = DateTime.now();
    final range =
        _gymRange(period, custom, now) ?? DateTimeRange(start: now, end: now);
    final sessions = history
        .where((session) =>
            _withinGymRange(session.row['day'], range) &&
            _atWorkoutLocation(session.row, location))
        .toList();
    final totals = _GymTotals(sessions);
    final days = _trainingDays(store, range, now, history, location: location);
    final observed = days
        .where((day) =>
            day.scheduled &&
            (day.date.isBefore(DateUtils.dateOnly(now)) || day.met))
        .toList();
    final attended = observed.where((day) => day.met).length;
    final grouping = days.length > 190
        ? 'Monthly'
        : days.length > 31
            ? 'Weekly'
            : 'Daily';
    final duration = days.length > 370 && durationGrouping == 'Daily'
        ? 'Weekly'
        : durationGrouping;
    return feed([
      widget.header,
      heading('Gym progress'),
      _gymPeriod(period, _periods, (value) async {
        if (value == 'Custom Date Range') {
          final selection = await _chooseGymRange(c, custom);
          if (!mounted || selection == null) return;
          custom = selection;
        }
        setState(() {
          period = value;
          durationGrouping = value == 'This Year' || value == 'Last 6 Months'
              ? 'Monthly'
              : value == 'Last 3 Months'
                  ? 'Weekly'
                  : 'Daily';
        });
      }),
      _workoutLocationFilter(
          location, (value) => setState(() => location = value)),
      panel(c, [
        heading('Overview',
            action: IconButton(
                tooltip: 'Workout calendar',
                icon: const Icon(Icons.calendar_month),
                onPressed: () => open<void>(c, _Calendar(location)))),
        Text('${dayKey(range.start)} to ${dayKey(range.end)}'),
        Text(
            '${totals.workouts} workouts · ${totals.days.length} training days'),
        for (final place in trainingLocations.keys)
          if (location.isEmpty || location == place)
            Builder(builder: (_) {
              final byLocation = _GymTotals(sessions.where(
                  (session) => actualWorkoutLocation(session.row) == place));
              return Text(
                  '${trainingLocations[place]}: ${byLocation.workouts} workouts'
                  '${byLocation.durations == 0 ? '' : ' · ${_durationText(byLocation.seconds)} active'}');
            }),
        if (totals.sets > 0)
          Text('${totals.sets} completed sets'
              '${totals.reps > 0 ? ' · ${totals.reps} reps' : ''}'),
        if (totals.hasVolume || sessions.isEmpty)
          Text('${_gymNumber(totals.volume)} kg volume'),
        Text(totals.durations == 0
            ? 'Duration: Not Tracked'
            : '${_durationText(totals.seconds)} active · ${_durationText(totals.seconds ~/ totals.durations)} average'),
        Text(observed.isEmpty
            ? 'Consistency · No recorded scheduled training days'
            : 'Consistency · $attended/${observed.length} recorded scheduled days (${(100 * attended / observed.length).round()}%)'),
        if (sessions.isEmpty) note('Complete a workout to see progress here.'),
      ]),
      heading('Exercise progress'),
      OutlinedButton.icon(
          onPressed: () =>
              open<void>(c, _ExerciseProgressList(range, location)),
          icon: const Icon(Icons.search),
          label: const Text('Find an exercise')),
      panel(c, [
        heading('Workout frequency'),
        Wrap(spacing: 10, children: [
          const Text('● Completed', style: TextStyle(color: green)),
          Text('● Scheduled',
              style: TextStyle(color: Theme.of(c).colorScheme.tertiary)),
          Text('● Rest',
              style: TextStyle(color: Theme.of(c).colorScheme.outline)),
        ]),
        _bars(c, _buckets(days, grouping), frequency: true),
      ]),
      panel(c, [
        heading('Workout duration'),
        _exerciseDropdown(
            'Group duration by',
            duration,
            _sameLabels([
              if (days.length <= 370) 'Daily',
              'Weekly',
              'Monthly',
            ]),
            (value) => setState(() => durationGrouping = value)),
        note('Actual active minutes. Tap a bar for workout details.'),
        _bars(c, _buckets(days, duration), frequency: false),
      ]),
      panel(c, [
        heading('Muscle training balance'),
        SwitchListTile(
            title: const Text('Secondary muscle exposure'),
            value: secondary,
            onChanged: (value) => setState(() => secondary = value)),
        note(
            'These charts show recorded training exposure. Sets are split evenly among the groups or regions they target in each view.'),
        _exposureRows(c, _muscleExposure(sessions, secondary: secondary),
            select: (group) => open<void>(
                c,
                screen(
                    group,
                    feed([
                      _exposureRows(
                          c,
                          _muscleExposure(sessions,
                              group: group, secondary: secondary)),
                    ])))),
      ]),
    ]);
  }
}

class _ExerciseProgressList extends ConsumerStatefulWidget {
  const _ExerciseProgressList(this.range, this.location);
  final DateTimeRange range;
  final String location;
  @override
  ConsumerState<_ExerciseProgressList> createState() =>
      _ExerciseProgressListState();
}

class _ExerciseProgressListState extends ConsumerState<_ExerciseProgressList> {
  String query = '';
  @override
  Widget build(BuildContext c) {
    final store = ref.watch(storeProvider);
    final terms = exerciseNameKey(query).split(' ');
    final rows = store
        .rows('exercise_catalog')
        .where((row) => terms.every(exerciseNameKey(
                [row['name'], ..._exerciseStrings(row, 'aliases')].join(' '))
            .contains))
        .toList();
    return Scaffold(
        appBar: AppBar(title: const Text('Exercise progress')),
        body: Column(children: [
          Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                  decoration: const InputDecoration(
                      labelText: 'Search exercises',
                      prefixIcon: Icon(Icons.search)),
                  onChanged: (value) => setState(() => query = value))),
          Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('No exercises found.'))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (c, i) => ListTile(
                        leading: workoutImageThumbnail(rows[i]['image_asset']),
                        title: Text(rows[i]['name'] as String),
                        onTap: () => open<void>(
                            c,
                            ExerciseProgress(rows[i]['id'],
                                initial: widget.range,
                                initialLocation: widget.location)),
                      ),
                    )),
        ]));
  }
}

Map<String, double> _exerciseRecords(
    Iterable<_GymSession> sessions, Object? id) {
  final records = <String, double>{};
  void record(String label, num value, {bool lower = false}) {
    final old = records[label];
    if (old == null || (lower ? value < old : value > old))
      records[label] = value.toDouble();
  }

  for (final session in sessions) {
    final item =
        session.exercises.where((row) => row['exercise'] == id).firstOrNull;
    if (item == null) continue;
    final exercise = _definition(item);
    final type = workoutTracking(exercise);
    var reps = 0;
    var volume = 0.0;
    var cardioDistance = 0.0;
    var cardioSeconds = 0;
    var pacedDistance = 0.0;
    var pacedSeconds = 0;
    for (final set in session.forExercise(id).where(isCompletedWorkoutSet)) {
      final count = set['reps'] as int?;
      final load = workoutLoadKg(set, exercise);
      final seconds = set['elapsed_seconds'] as int? ?? 0;
      final metres =
          (workoutMetadata(set['details'])['metres'] as num?)?.toDouble() ?? 0;
      switch (type) {
        case 'weight':
          if (exercise['unit'] == 'bodyweight') break;
          if (load != null && load > 0) {
            record('Highest weight (kg)', load);
            if (count != null) {
              record(
                  'Best reps at ${load.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '')} kg',
                  count);
              record('Highest set volume (kg)', workoutVolumeKg(set, exercise));
            }
          }
          volume += workoutVolumeKg(set, exercise);
        case 'reps':
          if (count != null) {
            record('Best repetitions', count);
            reps += count;
          }
        case 'assisted':
          if (load != null && count != null)
            record('Lowest assistance at $count reps (kg)', load, lower: true);
        case 'duration':
          if (seconds > 0) record('Longest set (sec)', seconds);
        case 'distance':
          cardioDistance += metres;
          cardioSeconds += seconds;
          if (seconds > 0 && metres > 0) {
            pacedSeconds += seconds;
            pacedDistance += metres;
          }
      }
    }
    if (reps > 0) record('Highest session repetitions', reps);
    if (volume > 0) record('Highest session volume (kg)', volume);
    if (cardioDistance > 0)
      record('Longest distance (km)', cardioDistance / 1000);
    if (cardioSeconds > 0) record('Longest duration (sec)', cardioSeconds);
    if (pacedDistance > 0)
      record('Best pace (min/km)', pacedSeconds / 60 / (pacedDistance / 1000),
          lower: true);
  }
  return records;
}

class ExerciseProgress extends ConsumerStatefulWidget {
  const ExerciseProgress(this.exerciseId,
      {this.initial, this.initialLocation = '', super.key});
  final int exerciseId;
  final DateTimeRange? initial;
  final String initialLocation;
  @override
  ConsumerState<ExerciseProgress> createState() => _ExerciseProgressState();
}

class _ExerciseProgressState extends ConsumerState<ExerciseProgress> {
  late String period = widget.initial == null ? 'All' : 'Custom Date Range';
  late String location = widget.initialLocation;
  late DateTimeRange? custom = widget.initial;
  String? metric;
  @override
  Widget build(BuildContext c) {
    final store = ref.watch(storeProvider);
    final exercise = store
        .rows('exercise_catalog')
        .where((row) => row['id'] == widget.exerciseId)
        .firstOrNull;
    if (exercise == null)
      return screen('Exercise progress', feed([note('Exercise unavailable.')]));
    final id = widget.exerciseId;
    final range = _gymRange(period, custom, DateTime.now());
    final sessions = _GymData(store)
        .history
        .where((session) =>
            _withinGymRange(session.row['day'], range) &&
            _atWorkoutLocation(session.row, location) &&
            session.performed(id))
        .toList()
        .reversed
        .toList();
    final options = <String, Map<String, double>>{};
    var totalReps = 0;
    var totalSets = 0;
    var bestReps = 0;
    var totalVolume = 0.0;
    for (final session in sessions) {
      final snapshot = _definition(
          session.exercises.firstWhere((item) => item['exercise'] == id));
      final type = workoutTracking(snapshot);
      final sets =
          session.forExercise(id).where(isCompletedWorkoutSet).toList();
      final repCounts =
          sets.map((set) => set['reps']).whereType<int>().toList();
      final reps = repCounts.fold<int>(0, (n, count) => n + count);
      final hasDuration = sets.any((set) => set['elapsed_seconds'] != null);
      final seconds = sets.fold<int>(
          0, (n, set) => n + (set['elapsed_seconds'] as int? ?? 0));
      double distance(RowData set) =>
          (workoutMetadata(set['details'])['metres'] as num?)?.toDouble() ?? 0;
      final metres = sets.fold<double>(0, (n, set) => n + distance(set));
      final loads = sets
          .map((set) => workoutLoadKg(set, snapshot))
          .whereType<double>()
          .toList()
        ..sort();
      final volume =
          sets.fold<double>(0, (n, set) => n + workoutVolumeKg(set, snapshot));
      final validPace = sets.where((set) =>
          (set['elapsed_seconds'] as int? ?? 0) > 0 && distance(set) > 0);
      final paceMetres =
          validPace.fold<double>(0, (n, set) => n + distance(set));
      final paceSeconds = validPace.fold<int>(
          0, (n, set) => n + (set['elapsed_seconds'] as int));
      final date = session.row['day'] as String;
      void add(String label, double value,
          {bool lower = false, bool sum = false}) {
        final dates = options.putIfAbsent(label, () => {});
        final old = dates[date];
        if (sum) {
          dates[date] = (old ?? 0) + value;
        } else if (old == null || (lower ? value < old : value > old)) {
          dates[date] = value;
        }
      }

      totalSets += sets.length;
      totalVolume += volume;
      if (type == 'weight' && snapshot['unit'] != 'bodyweight') {
        if (loads.isNotEmpty) add('Highest weight (kg)', loads.last);
        if (sets.any((set) => set['load'] != null && set['reps'] != null)) {
          add('Training volume (kg)', volume, sum: true);
        }
      }
      if (type == 'assisted') {
        for (final set in sets) {
          final load = workoutLoadKg(set, snapshot);
          if (load != null && set['reps'] != null) {
            add('Assistance at ${set['reps']} reps (kg)', load, lower: true);
          }
        }
      }
      if (_usesReps(type) && repCounts.isNotEmpty) {
        totalReps += reps;
        final max = repCounts.reduce((a, b) => a > b ? a : b);
        if (max > bestReps) bestReps = max;
        add('Repetitions', reps.toDouble(), sum: true);
      }
      if (hasDuration && (type == 'duration' || type == 'distance'))
        add('Duration (min)', seconds / 60, sum: true);
      if (type == 'distance' && metres > 0)
        add('Distance (km)', metres / 1000, sum: true);
      if (type == 'distance' && paceMetres > 0)
        add('Pace (min/km)', paceSeconds / 60 / (paceMetres / 1000),
            lower: true);
    }
    final selected =
        options.containsKey(metric) ? metric : options.keys.firstOrNull;
    final values = options[selected]?.entries.toList() ?? [];
    final records = _exerciseRecords(sessions, id);
    int offset(String date) => DateTime.parse('${date}T00:00:00Z')
        .difference(DateTime.parse('${values.first.key}T00:00:00Z'))
        .inDays;
    return Scaffold(
        appBar: AppBar(title: Text('${exercise['name']} progress'), actions: [
          PopupMenuButton<String>(
              tooltip: 'Exercise image',
              onSelected: (value) => guard(c, () async {
                    if (value == 'remove') {
                      await _removeImageFromRecord(store,
                          table: 'exercise_catalog',
                          id: id,
                          column: 'image_asset');
                    } else {
                      await _saveImageForRecord(c, store,
                          table: 'exercise_catalog',
                          id: id,
                          column: 'image_asset',
                          camera: value == 'camera');
                    }
                  }),
              itemBuilder: (_) => const [
                    PopupMenuItem(
                        value: 'gallery', child: Text('Choose image')),
                    PopupMenuItem(value: 'camera', child: Text('Take photo')),
                    PopupMenuItem(value: 'remove', child: Text('Remove image')),
                  ]),
        ]),
        body: feed([
          _gymPeriod(period, ['All', ..._periods], (value) async {
            if (value == 'Custom Date Range') {
              final selection = await _chooseGymRange(c, custom);
              if (!mounted || selection == null) return;
              custom = selection;
            }
            setState(() => period = value);
          }),
          _workoutLocationFilter(
              location, (value) => setState(() => location = value)),
          if ((exercise['image_asset'] as String? ?? '').isNotEmpty)
            GestureDetector(
                onTap: () => open<void>(
                    c,
                    WorkoutImageViewer(exercise['image_asset'],
                        title: 'Exercise image')),
                child: workoutBanner(exercise['image_asset'])),
          panel(c, [
            heading('Recorded progress'),
            if (sessions.isEmpty)
              note(
                  'No completed workouts for this exercise in the selected period.'),
            if (sessions.isNotEmpty) ...[
              Text(
                  '${sessions.length} ${sessions.length == 1 ? 'session' : 'sessions'}'),
              Text('Last trained ${sessions.last.row['day']}'),
              if (totalSets > 0)
                Text(
                    '$totalSets completed sets${totalVolume > 0 ? ' · ${_gymNumber(totalVolume)} kg volume' : ''}'),
              if (totalReps > 0)
                Text('$totalReps total reps · $bestReps best set'),
            ],
            if (selected != null) ...[
              _exerciseDropdown('Metric', selected, _sameLabels(options.keys),
                  (value) => setState(() => metric = value)),
              SizedBox(
                  height: 210,
                  child: LineChart(LineChartData(
                    minX: 0,
                    maxX: offset(values.last.key).clamp(1, 1 << 31).toDouble(),
                    lineBarsData: [
                      LineChartBarData(color: green, spots: [
                        for (final value in values)
                          FlSpot(offset(value.key).toDouble(), value.value)
                      ])
                    ],
                    titlesData: const FlTitlesData(show: false),
                    lineTouchData: LineTouchData(
                        touchTooltipData: LineTouchTooltipData(
                            getTooltipItems: (spots) => [
                                  for (final spot in spots)
                                    LineTooltipItem(
                                        '${dayKey(shift(DateTime.parse(values.first.key), spot.x.round()))}\n${_gymNumber(spot.y)}',
                                        const TextStyle(color: Colors.white))
                                ])),
                  ))),
              Text('${values.first.key} to ${values.last.key}'),
            ],
          ]),
          if (records.isNotEmpty)
            panel(c, [
              heading('Personal records'),
              for (final entry in records.entries)
                ListTile(
                    title: Text(entry.key),
                    trailing: Text(_gymNumber(entry.value))),
            ]),
          if (sessions.length > 1)
            panel(c, [
              heading(
                  'Previous session · ${sessions[sessions.length - 2].row['day']}'),
              for (final set in sessions[sessions.length - 2]
                  .forExercise(id)
                  .where(isCompletedWorkoutSet))
                Text(_setResult(
                    set,
                    _definition(sessions[sessions.length - 2]
                        .exercises
                        .firstWhere((row) => row['exercise'] == id)))),
            ]),
          for (final session in sessions.reversed.take(10))
            _historyTile(c, session),
        ]));
  }
}
