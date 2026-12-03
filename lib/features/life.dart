part of '../main.dart';

const units = {
  'Water': 'ml',
  'Sleep': 'hours',
  'Workout': 'minutes',
  'Body measurement': 'cm',
  'Mood': '',
  'Journal': '',
  'Reading': ''
};
Store storeOf(BuildContext c) =>
    ProviderScope.containerOf(c).read(storeProvider);
Widget destination(BuildContext c, String label, IconData icon, Widget page) =>
    ListTile(
        leading: Icon(icon),
        title: Text(label),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => open(c, page));
Widget screen(String title, Widget child) =>
    Scaffold(appBar: AppBar(title: Text(title)), body: SafeArea(child: child));
Future<String?> choose(BuildContext c, String title, List<String> values) =>
    showModalBottomSheet<String>(
        context: c,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
                child: ListView(shrinkWrap: true, children: [
              Padding(padding: const EdgeInsets.all(16), child: heading(title)),
              for (final v in values)
                ListTile(title: Text(v), onTap: () => Navigator.pop(ctx, v))
            ])));
Future<void> addMenu(BuildContext c, int index, DateTime date) async {
  final options = [
    ['Income', 'Expense', 'Transfer', 'Withdrawal', 'Deposit', 'Account', 'Budget', 'Asset'],
    ['Task', 'Habit', 'Project'],
    [
      'Expense',
      'Income',
      'Transfer',
      'Task',
      'Habit',
      'Goal',
      'Water',
      'Sleep',
      'Workout',
      'Log weight',
      'Journal',
      'Custom reminder'
    ],
    [
      'Goal',
      'Water',
      'Sleep',
      'Workout',
      'Body measurement',
      'Mood',
      'Journal',
      'Log weight',
      'Custom reminder'
    ]
  ];
  final kind = await choose(c, 'Quick Add', options[index]);
  if (kind == null || !c.mounted) return;
  final s = storeOf(c);
  if (kind == 'Log weight') {
    await logWeight(c, s);
    return;
  }
  if (kind == 'Custom reminder') {
    await customReminder(c, s);
    return;
  }
  if (kind == 'Account') {
    final type = await choose(c, 'Account type', financeAccountTypes);
    if (type == null || !c.mounted) return;
    await open(c, Editor(kind: 'Account', initialAccountType: type));
    return;
  }
  if (units.containsKey(kind) ||
      ['Budget', 'Asset', 'Project'].contains(kind)) {
    await entry(c, kind);
    return;
  }
  if (financeKinds.contains(kind)) {
    await open(c, _FinanceEditor(kind));
    return;
  }
  await open(
      c, Editor(kind: kind, initialDay: index == 1 ? dayKey(date) : null));
}

String tableFor(String kind) => switch (kind) {
      'Budget' => 'budgets',
      'Asset' => 'valuations',
      'Project' => 'projects',
      _ => 'personal_logs'
    };
Future<void> entry(BuildContext c, String kind, [RowData? r]) async {
  if (kind == 'Journal') {
    await open<void>(c, JournalEditor(row: r));
    return;
  }
  await guard(c, () async {
    final s = storeOf(c),
        budget = kind == 'Budget',
        asset = kind == 'Asset',
        project = kind == 'Project';
    final date = await showDatePicker(
        context: c,
        initialDate: DateTime.parse(
            r?['day'] ?? (budget && r != null ? "${r['month']}-01" : today)),
        firstDate: DateTime(1900),
        lastDate: DateTime(2200));
    if (date == null || !c.mounted) return;
    final day = dayKey(date);
    Future<int?> number(String title, String key) async {
      final str =
          await prompt(c, title, initial: r == null ? '' : decimal(r[key]));
      if (str == null) return null;
      final n = minor(str);
      if (n == null || n < 0) throw StateError('Enter a non-negative number');
      return n;
    }

    late RowData row;
    if (budget) {
      final category = await choose(c, 'Budget category', [
        'All expenses',
        ...s
            .rows('categories')
            .where((v) => v['kind'] == 'Expense')
            .map((v) => v['name'] as String)
      ]);
      if (category == null || !c.mounted) return;
      final amount = await number('Monthly limit', 'amount');
      if (amount == null) return;
      if (amount == 0) throw StateError('Limit must be positive');
      row = {
        'month': day.substring(0, 7),
        'category': category,
        'amount': amount
      };
    } else {
      final name = await prompt(
          c,
          kind == 'Journal'
              ? 'Journal title'
              : kind == 'Mood'
                  ? 'How did you feel?'
                  : '$kind name',
          initial: r?['name'] ?? (units[kind]?.isNotEmpty == true ? kind : ''));
      if (name == null || !c.mounted) return;
      if (name.isEmpty) throw StateError('Enter a name');
      if (asset) {
        final type = await choose(c, 'Asset type',
            ['Stocks', 'Gold', 'Unit trust', 'Property', 'Vehicle', 'Other']);
        if (type == null || !c.mounted) return;
        final cost = await number('Purchase value', 'cost');
        if (cost == null || !c.mounted) return;
        final value = await number('Current estimated value', 'value');
        if (value == null) return;
        row = {
          'name': name,
          'kind': type,
          'day': day,
          'cost': cost,
          'value': value
        };
      } else {
        int? quantity = 0;
        if (units[kind]?.isNotEmpty == true) {
          quantity = await number('Amount in ${units[kind]}', 'quantity');
          if (quantity == null || !c.mounted) return;
          if (quantity == 0) throw StateError('Amount must be positive');
        }
        final notes =
            await prompt(c, 'Notes (optional)', initial: r?['notes'] ?? '');
        if (notes == null) return;
        row = {
          'name': name,
          'day': day,
          'notes': notes,
          if (!project) 'kind': kind,
          if (!project) 'quantity': quantity
        };
      }
    }
    await s.save(tableFor(kind), row, id: r?['id']);
  });
}

class Records extends ConsumerWidget {
  const Records(this.kind, {super.key});
  final String kind;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider), table = tableFor(kind);
    final rows = s
        .rows(table)
        .where((r) => table != 'personal_logs' || r['kind'] == kind)
        .toList()
      ..sort((a, b) =>
          (b['day'] ?? b['month']).compareTo(a['day'] ?? a['month']) as int);
    return screen(
        kind,
        feed([
          link('Add $kind', () => entry(c, kind)),
          if (rows.isEmpty) note('No records yet.'),
          for (final r in rows)
            Builder(builder: (_) {
              String detail;
              if (kind == 'Budget') {
                final transactions = s.reportingTransactions().where(
                    (t) => (t['day'] as String).startsWith(r['month']));
                final spent = r['category'] == 'All expenses'
                    ? financeTotal(transactions, 'Expense')
                    : s.spendingByCategory(transactions).entries.where(
                        (entry) => label(s, 'categories', entry.key) == r['category'])
                        .fold<int>(0, (sum, entry) => sum + entry.value);
                detail =
                    "${r['month']} · ${s.money(spent)} spent · ${s.money(r['amount'] - spent)} remaining";
              } else if (kind == 'Asset') {
                detail =
                    "${r['kind']} · ${s.money(r['value'])} · Change ${s.money(r['value'] - r['cost'])}";
              } else if (kind == 'Project') {
                final tasks =
                    s.rows('tasks').where((t) => t['project'] == r['id']);
                detail =
                    "${r['day']} · ${tasks.where((t) => t['completed'] != null).length}/${tasks.length} tasks done";
              } else {
                detail =
                    "${r['day']} · ${units[kind]!.isEmpty ? '' : decimal(r['quantity']) + ' ' + units[kind]!} ${r['notes']}";
              }
              return panel(c, [
                ListTile(
                    title: Text(r['name'] ?? r['category']),
                    subtitle: Text(detail),
                    onTap: () => kind == 'Project'
                        ? open(c, ProjectDetail(r))
                        : entry(c, kind, r),
                    trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          if (await confirm(
                                  c, 'Delete record?', 'Remove this entry?') &&
                              c.mounted)
                            await guard(c, () => s.remove(table, r['id']));
                        }))
              ]);
            })
        ]));
  }
}

class ProjectDetail extends ConsumerWidget {
  const ProjectDetail(this.project, {super.key});
  final RowData project;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider),
        tasks = s
            .rows('tasks')
            .where((t) => t['project'] == project['id'])
            .toList()
          ..sort((a, b) => (a['day'] as String).compareTo(b['day'] as String));
    final complete = tasks.where((t) => t['completed'] != null).length;
    return Scaffold(
        appBar: AppBar(title: Text(project['name']), actions: [
          IconButton(
              tooltip: 'Edit project',
              onPressed: () => entry(c, 'Project', project),
              icon: const Icon(Icons.edit_outlined))
        ]),
        body: SafeArea(
            child: feed([
          panel(c, [
            note(
                '${project['day']} · $complete of ${tasks.length} tasks completed'),
            meter(tasks.isEmpty ? 0 : complete / tasks.length.toDouble()),
            FilledButton.icon(
                onPressed: () => open(
                    c, Editor(kind: 'Task', initialProject: project['id'])),
                icon: const Icon(Icons.add),
                label: const Text('Add task to this project'))
          ]),
          panel(c, [
            heading('Project tasks'),
            if (tasks.isEmpty)
              note(
                  'No tasks yet. Add the first task to keep this project moving.'),
            for (final t in tasks) taskTile(c, s, t)
          ])
        ])));
  }
}

class Planner extends ConsumerStatefulWidget {
  const Planner(this.date, this.select, {super.key});
  final DateTime date;
  final ValueChanged<DateTime> select;
  @override
  ConsumerState<Planner> createState() => _PlannerState();
}

class _PlannerState extends ConsumerState<Planner> {
  String filter = 'All';
  void changeMonth(int offset) {
    final date = widget.date,
        target = DateTime(date.year, date.month + offset, 1);
    final lastDay = DateTime(target.year, target.month + 1, 0).day;
    widget.select(DateTime(
        target.year, target.month, date.day.clamp(1, lastDay).toInt()));
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider),
        date = widget.date,
        day = dayKey(date),
        monday = shift(date, 1 - date.weekday);
    final tasks = s
        .rows('tasks')
        .where((r) => r['demo'] != 1 && r['day'] == day)
        .toList()
      ..sort((a, b) => ((a['startMinute'] ?? 1440) as int)
          .compareTo((b['startMinute'] ?? 1440) as int));
    final habits = s.habits
        .where(
            (h) => h['demo'] != 1 && h['archived'] == 0 && scheduled(h, date))
        .toList();
    final showTasks = filter != 'Habits', showHabits = filter != 'Tasks';
    return feed([
      heading('${months[date.month - 1]} ${date.year}',
          action: TextButton.icon(
              onPressed: () => widget.select(DateTime.now()),
              icon: const Icon(Icons.today_outlined),
              label: const Text('Today'))),
      Row(children: [
        IconButton(
            tooltip: 'Previous month',
            icon: const Icon(Icons.chevron_left),
            onPressed: () => changeMonth(-1)),
        Expanded(
            child: Center(
                child: Text(
                    '${weekdays[date.weekday - 1]}, ${date.day} ${months[date.month - 1]}',
                    style: Theme.of(c)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)))),
        IconButton(
            tooltip: 'Next month',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => changeMonth(1)),
      ]),
      Row(children: [
        for (var i = 0; i < 7; i++)
          Expanded(child: Builder(builder: (_) {
            final current = shift(monday, i),
                key = dayKey(current),
                selected = key == day;
            final taskDot =
                s.rows('tasks').any((t) => t['demo'] != 1 && t['day'] == key);
            final habitDot = s.habits.any((h) =>
                h['demo'] != 1 && h['archived'] == 0 && scheduled(h, current));
            return InkWell(
                onTap: () => widget.select(current),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                      color: selected ? green : null,
                      borderRadius: BorderRadius.circular(14)),
                  child: Column(children: [
                    Text(weekdays[i],
                        style: TextStyle(
                            fontSize: 12,
                            color: selected
                                ? Colors.white
                                : Theme.of(c).colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 4),
                    Text('${current.day}',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: selected ? Colors.white : null)),
                    const SizedBox(height: 5),
                    Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: taskDot || habitDot
                                ? (selected ? Colors.white : green)
                                : Colors.transparent)),
                  ]),
                ));
          }))
      ]),
      const SizedBox(height: 10),
      filters(['All', 'Tasks', 'Habits'], filter,
          (value) => setState(() => filter = value)),
      const SizedBox(height: 8),
      if (showTasks)
        panel(c, [
          heading('Tasks',
              action: link('Add task',
                  () => open(c, Editor(kind: 'Task', initialDay: day)))),
          if (tasks.isEmpty) note('No tasks planned for this day.'),
          for (final task in tasks) _plannerTask(c, s, task),
        ]),
      if (showHabits)
        panel(c, [
          heading('Habits',
              action: link('Manage',
                  () => open(c, screen('Habits', const HabitPage())))),
          if (habits.isEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                    child: Column(children: [
                  const Icon(Icons.event_available_outlined, size: 28),
                  const SizedBox(height: 8),
                  Text('No habits scheduled for this day'),
                  TextButton.icon(
                      onPressed: () => edit(c, 'Habit'),
                      icon: const Icon(Icons.add),
                      label: const Text('Create a habit'))
                ]))),
          for (final habit in habits) _plannerHabit(c, s, habit, day),
        ]),
      panel(c, [
        heading('More planner tools'),
        destination(c, 'Tasks · list and board', Icons.checklist,
            screen('Tasks', const TaskPage())),
        destination(
            c, 'Projects', Icons.folder_outlined, const Records('Project')),
        destination(c, 'Focus timer', Icons.timer_outlined, const FocusTimer()),
      ]),
    ]);
  }
}

Widget _plannerTask(BuildContext c, Store s, RowData task) {
  final done = task['completed'] != null,
      late = !done && (task['day'] as String).compareTo(today) < 0;
  final time =
      task['startMinute'] == null ? 'All day' : clock(c, task['startMinute']);
  final priority = task['priority'] ?? 'Medium';
  final priorityColor = priority == 'High'
      ? red
      : priority == 'Medium'
          ? const Color(0xffb47e13)
          : Colors.blueGrey;
  return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
          color: Theme.of(c).colorScheme.surfaceContainerHighest.withAlpha(90),
          borderRadius: BorderRadius.circular(16)),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        leading: Checkbox(
            value: done,
            onChanged: (_) => guard(
                c,
                () => s.change(
                    'tasks', task['id'], {'completed': done ? null : today}))),
        title: Text(task['name'],
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                decoration: done ? TextDecoration.lineThrough : null)),
        subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              _plannerTag(task['category'] ?? 'Task', green),
              _plannerTag(
                  late ? 'Overdue' : priority, late ? red : priorityColor),
            ])),
        trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const Icon(Icons.access_time, size: 16),
              Text(time, style: Theme.of(c).textTheme.labelSmall)
            ]),
        onTap: () => edit(c, 'Task', task),
      ));
}

Widget _plannerHabit(BuildContext c, Store s, RowData habit, String day) {
  final checked = logs(s, habit).contains(day),
      canCheck = day.compareTo(today) <= 0,
      color = colors[habit['color']] ?? green;
  return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
          backgroundColor: color.withAlpha(22),
          foregroundColor: color,
          child: Icon(icons[habit['icon']] ?? Icons.repeat)),
      title: Text(habit['name']),
      subtitle: Text(checked ? 'Completed' : 'Habit'),
      trailing: Checkbox(
          value: checked,
          onChanged:
              canCheck ? (_) => guard(c, () => s.log(habit['id'], day)) : null),
      onTap: () => edit(c, 'Habit', habit));
}

Widget _plannerTag(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
        color: color.withAlpha(20), borderRadius: BorderRadius.circular(20)),
    child: Text(label,
        style: TextStyle(
            color: color, fontSize: 11, fontWeight: FontWeight.w600)));

class FocusTimer extends ConsumerStatefulWidget {
  const FocusTimer({super.key});
  @override
  ConsumerState<FocusTimer> createState() => _FocusState();
}

class _FocusState extends ConsumerState<FocusTimer> {
  Timer? tick;
  @override
  void initState() {
    super.initState();
    tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider),
        rows = s.rows('focus_sessions').reversed.toList(),
        active = rows.where((r) => r['ended'] == null).firstOrNull;
    return screen(
        'Focus timer',
        feed([
          FilledButton(
              onPressed: () => guard(c, () async {
                    if (active != null) {
                      await s.change('focus_sessions', active['id'],
                          {'ended': DateTime.now().millisecondsSinceEpoch});
                      return;
                    }
                    final name = await prompt(c, 'What are you working on?');
                    if (name != null && name.isNotEmpty)
                      await s.save('focus_sessions', {
                        'name': name,
                        'started': DateTime.now().millisecondsSinceEpoch
                      });
                  }),
              child: Text(active == null ? 'Start session' : 'Finish session')),
          for (final r in rows)
            ListTile(
                title: Text(r['name']),
                subtitle: Text(Duration(
                        milliseconds: (r['ended'] ??
                                DateTime.now().millisecondsSinceEpoch) -
                            r['started'])
                    .toString()
                    .split('.')
                    .first))
        ]));
  }
}

Future<void> quickWater(BuildContext c, Store s, int ml) => guard(
    c,
    () => s.save('personal_logs', {
          'kind': 'Water',
          'name': 'Water',
          'day': today,
          'quantity': minor('$ml'),
          'notes': ''
        }));

class LifeHub extends ConsumerWidget {
  const LifeHub({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider), now = DateTime.now();
    final habits =
        s.habits.where((h) => h['archived'] == 0 && scheduled(h, now)).toList();
    final measurements = [...s.rows('measurements')]
      ..sort((a, b) => (b['day'] as String).compareTo(a['day'] as String));
    final latest = measurements.firstOrNull;
    final workout = s.scheduledRoutine(now.weekday, 'gym') ??
        s.scheduledRoutine(now.weekday, 'home');
    final activeWorkout =
        s.rows('workout_sessions').where(isActiveWorkout).firstOrNull;
    final goals = s.rows('goals');
    final journalCount =
        s.rows('personal_logs').where((r) => r['kind'] == 'Journal').length;
    final readingCount =
        s.rows('personal_logs').where((r) => r['kind'] == 'Reading').length;
    final weekStart = shift(now, 1 - now.weekday),
        weekEnd = shift(weekStart, 7);
    bool inThisWeek(String day) =>
        day.compareTo(dayKey(weekStart)) >= 0 &&
        day.compareTo(dayKey(weekEnd)) < 0;
    final completedDays = <String>{
      ...s
          .rows('habit_logs')
          .where((r) => inThisWeek(r['day']))
          .map((r) => r['day'] as String),
      ...s
          .rows('workout_sessions')
          .where((r) => isCompletedWorkout(r) && inThisWeek(r['day']))
          .map((r) => r['day'] as String)
    };
    Widget habitList() {
      if (habits.isEmpty)
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          note('No habits are scheduled for today.'),
          TextButton.icon(
              onPressed: () => edit(c, 'Habit'),
              icon: const Icon(Icons.add),
              label: const Text('Add a habit'))
        ]);
      return Column(children: [
        for (final h in habits)
          ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                  backgroundColor: green.withAlpha(20),
                  foregroundColor: green,
                  child: Icon(icons[h['icon']] ?? Icons.repeat)),
              title: Text(h['name']),
              subtitle: Text(logs(s, h).contains(today)
                  ? 'Completed today'
                  : 'Today’s habit'),
              trailing: Checkbox(
                  value: logs(s, h).contains(today),
                  onChanged: (_) => guard(c, () => s.log(h['id'], today))))
      ]);
    }

    return feed([
      Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: Text('Your progress, at a glance',
              style: Theme.of(c)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800))),
      panel(c, [
        Row(children: [
          const Icon(Icons.calendar_month_outlined, color: green),
          const SizedBox(width: 8),
          Text('This week',
              style: Theme.of(c)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700))
        ]),
        const SizedBox(height: 8),
        Row(children: [
          for (var i = 0; i < 7; i++)
            Expanded(child: Builder(builder: (_) {
              final day = shift(weekStart, i);
              final key = dayKey(day),
                  isToday = key == today,
                  done = completedDays.contains(key);
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 1),
                decoration: BoxDecoration(
                    color: isToday ? green.withAlpha(18) : null,
                    borderRadius: BorderRadius.circular(12)),
                child: Column(children: [
                  Text(weekdays[i],
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight:
                              isToday ? FontWeight.w700 : FontWeight.normal)),
                  const SizedBox(height: 3),
                  Text('${day.day}',
                      style: TextStyle(
                          fontSize: 12, color: isToday ? green : null)),
                  const SizedBox(height: 5),
                  Icon(Icons.circle,
                      size: 9,
                      color: done
                          ? green
                          : (day.isAfter(DateTime(now.year, now.month, now.day))
                              ? Colors.black12
                              : green.withAlpha(70))),
                ]),
              );
            })),
        ]),
      ]),
      panel(c, [heading('Today’s habits'), habitList()]),
      panel(c, [
        heading('Workout'),
        if (activeWorkout != null) ...[
          Text('${activeWorkout['name']} · In progress',
              style: Theme.of(c)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          FilledButton.icon(
              onPressed: () =>
                  open<void>(c, WorkoutSessionPage(activeWorkout['id'])),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Continue workout')),
        ] else if (workout != null) ...[
          Text('${workout['name']} · Today',
              style: Theme.of(c)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Builder(builder: (_) {
            final plans = s
                .rows('template_exercises')
                .where((r) => r['template'] == workout['id'])
                .toList();
            final setCount =
                plans.fold<int>(0, (v, r) => v + (r['target_sets'] as int));
            return note(
                '${plans.length} ${plans.length == 1 ? 'exercise' : 'exercises'} · $setCount sets');
          }),
          const SizedBox(height: 6),
          FilledButton.icon(
              onPressed: () => startWorkout(c, s),
              icon: const Icon(Icons.arrow_forward),
              label: const Text('Continue workout')),
        ] else ...[
          note(now.weekday == 7
              ? 'Sunday is your rest day.'
              : 'No workout is assigned to ${workoutDayName(now.weekday)} yet.'),
          if (now.weekday != 7)
            OutlinedButton.icon(
                onPressed: () => open<void>(c, const WorkoutSchedulePage()),
                icon: const Icon(Icons.add),
                label: const Text('Set up workout schedule')),
        ],
        if (workout != null)
          Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                  onPressed: () => open<void>(c, const WorkoutSchedulePage()),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit weekly workouts'))),
      ]),
      panel(c, [
        heading('Health trends'),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const Text('Weight'),
                Text(latest == null ? '—' : '${decimal(latest['weight'])} kg',
                    style: Theme.of(c)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
                Text(
                    latest == null
                        ? 'No entry yet'
                        : 'Latest · ${latest['day']}',
                    style: Theme.of(c).textTheme.bodySmall)
              ])),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const Text('Height'),
                Text(
                    s.latestBodyHeight == null ? '—' : _bodyValue(s, 'height', s.latestBodyHeight!),
                    style: Theme.of(c)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const Text('Body measurement', style: TextStyle(fontSize: 12))
              ]))
        ]),
        if (measurements.length > 1) ...[
          const SizedBox(height: 8),
          weightTrend(measurements)
        ],
        Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
                onPressed: () => open<void>(c, const Personal()),
                icon: const Icon(Icons.monitor_weight_outlined),
                label: const Text('Log weight / measurements'))),
      ]),
      if (goals.isNotEmpty)
        panel(c, [
          heading('Goals',
              action: TextButton(
                  onPressed: () => open<void>(c, const GoalPage()),
                  child: const Text('View all'))),
          goalTile(c, s, goals.first)
        ]),
      panel(c, [
        heading('Personal logs',
            action: PopupMenuButton<String>(
                tooltip: 'Add an optional tracker',
                onSelected: (v) => entry(c, v),
                itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: 'Journal', child: Text('Add journal')),
                      PopupMenuItem(
                          value: 'Reading', child: Text('Add reading log'))
                    ],
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.add, color: green),
                  SizedBox(width: 4),
                  Text('Optional', style: TextStyle(color: green))
                ]))),
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(
                backgroundColor: Color(0x2216a34a),
                foregroundColor: green,
                child: Icon(Icons.straighten)),
            title: const Text('Body measurements'),
            subtitle: const Text('Track weight, height, and body measurements'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open<void>(c, const Personal())),
        if (journalCount > 0)
          ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.edit_note_outlined, color: green),
              title: const Text('Journal'),
              subtitle: Text(
                  '$journalCount ${journalCount == 1 ? 'entry' : 'entries'}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open<void>(c, const Records('Journal'))),
        if (readingCount > 0)
          ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.menu_book_outlined, color: green),
              title: const Text('Reading'),
              subtitle: Text(
                  '$readingCount ${readingCount == 1 ? 'entry' : 'entries'}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open<void>(c, const Records('Reading'))),
      ]),
    ]);
  }
}

class JournalEditor extends ConsumerStatefulWidget {
  const JournalEditor({super.key, this.row});
  final RowData? row;
  @override
  ConsumerState<JournalEditor> createState() => _JournalEditorState();
}

class _JournalEditorState extends ConsumerState<JournalEditor> {
  late final TextEditingController title =
      TextEditingController(text: widget.row?['name'] ?? '');
  late final TextEditingController body =
      TextEditingController(text: widget.row?['notes'] ?? '');
  DateTime date = DateTime.now();
  bool saving = false;
  @override
  void initState() {
    super.initState();
    if (widget.row != null) date = DateTime.parse(widget.row!['day']);
  }

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    return Scaffold(
        appBar: AppBar(
            title: Text(widget.row == null
                ? 'New journal entry'
                : 'Edit journal entry'),
            actions: [
              TextButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (title.text.trim().isEmpty ||
                              body.text.trim().isEmpty) {
                            message(
                                c, 'Add a title and write a few lines first.');
                            return;
                          }
                          setState(() => saving = true);
                          await guard(
                              c,
                              () => s.save(
                                  'personal_logs',
                                  {
                                    'kind': 'Journal',
                                    'name': title.text.trim(),
                                    'notes': body.text.trim(),
                                    'day': dayKey(date)
                                  },
                                  id: widget.row?['id']));
                          if (c.mounted) Navigator.pop(c);
                        },
                  child: const Text('Save'))
            ]),
        body: SafeArea(
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(children: [
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Entry date'),
                      subtitle: Text(dayKey(date)),
                      trailing: const Icon(Icons.calendar_today_outlined),
                      onTap: () async {
                        final d = await showDatePicker(
                            context: c,
                            initialDate: date,
                            firstDate: DateTime(1900),
                            lastDate: DateTime.now());
                        if (d != null) setState(() => date = d);
                      }),
                  TextField(
                      controller: title,
                      decoration: const InputDecoration(labelText: 'Title'),
                      textCapitalization: TextCapitalization.sentences),
                  const SizedBox(height: 12),
                  Expanded(
                      child: TextField(
                          controller: body,
                          decoration: const InputDecoration(
                              labelText: 'Write your entry',
                              alignLabelWithHint: true),
                          maxLines: null,
                          expands: true,
                          textAlignVertical: TextAlignVertical.top,
                          textCapitalization: TextCapitalization.sentences))
                ]))));
  }
}

class MoreHub extends StatelessWidget {
  const MoreHub({super.key});
  @override
  Widget build(BuildContext c) => feed([
        Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Tools & settings',
                  style: Theme.of(c)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text('Reports, reminders, privacy and app controls',
                  style: Theme.of(c).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(c).colorScheme.onSurfaceVariant)),
            ])),
        panel(c, [
          heading('Insights'),
          _moreEntry(c, 'Analytics', 'Explore money and activity trends',
              Icons.bar_chart, const Analytics()),
          const Divider(height: 1),
          _moreEntry(
              c,
              'Reports & exports',
              'Create PDF summaries or export transactions',
              Icons.description_outlined,
              const ReportsPage()),
        ]),
        panel(c, [
          heading('Personal'),
          _moreEntry(
              c,
              'Personal & Health',
              'Habits, health trends and personal logs',
              Icons.favorite_outline,
              const LifeHub()),
        ]),
        panel(c, [
          heading('Reminders'),
          _moreEntry(
              c,
              'Reminder schedule',
              'Manage task, habit and custom reminders',
              Icons.notifications_none,
              const ReminderPage()),
        ]),
        panel(c, [
          heading('Data & privacy'),
          _moreEntry(
              c,
              'Security & backup',
              'Pattern lock, biometrics and encrypted backups',
              Icons.shield_outlined,
              const SettingsPage(security: true)),
          const Divider(height: 1),
          _moreEntry(c, 'Recycle bin', 'Restore recently deleted records',
              Icons.delete_outline, const BinPage()),
        ]),
        panel(c, [
          heading('Personalize'),
          _moreEntry(
              c,
              'App preferences',
              'Theme, currency and reminder snooze',
              Icons.tune,
              const SettingsPage()),
        ]),
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.eco_outlined, size: 17, color: green),
              const SizedBox(width: 8),
              Text('Your records stay on this device',
                  style: Theme.of(c).textTheme.bodySmall)
            ])),
      ]);
}

Widget _moreEntry(BuildContext c, String title, String detail, IconData icon,
        Widget page) =>
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
          backgroundColor: green.withAlpha(22),
          foregroundColor: green,
          child: Icon(icon)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => open(c, page),
    );

class SearchRecords extends ConsumerStatefulWidget {
  const SearchRecords({super.key});
  @override
  ConsumerState<SearchRecords> createState() => _SearchState();
}

class _SearchState extends ConsumerState<SearchRecords> {
  String query = '';
  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    return screen(
        'Search',
        feed([
          TextField(
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Search records'),
              onChanged: (v) => setState(() => query = v.trim().toLowerCase())),
          if (query.isNotEmpty)
            for (final group in {
              'tasks': 'Task',
              'habits': 'Habit',
              'goals': 'Goal',
              'accounts': 'Account',
              'projects': 'Project',
              'personal_logs': 'Personal'
            }.entries)
              for (final r in s.rows(group.key).where(
                  (r) => (r['name'] as String).toLowerCase().contains(query)))
                ListTile(
                    title: Text(r['name']),
                    subtitle: Text(group.value),
                    onTap: () => group.value == 'Project'
                        ? open(c, ProjectDetail(r))
                        : group.value == 'Personal'
                            ? entry(c, r['kind'], r)
                            : edit(c, group.value, r))
        ]));
  }
}

class FinanceTools extends ConsumerWidget {
  const FinanceTools({super.key});
  Future<void> addSchedule(BuildContext c, Store s) async {
    final choice =
        await choose(c, 'Add a payment', ['Recurring payment', 'Subscription']);
    if (choice == null || !c.mounted) return;
    await create(c, s, choice == 'Subscription' ? 'Subscription' : 'Recurring');
  }

  Future<void> create(BuildContext c, Store s, String kind) async {
    final name = await prompt(c, 'Name');
    if (name == null || name.isEmpty || !c.mounted) return;
    final amount = minor(await prompt(c, 'Amount') ?? '');
    if (amount == null || amount <= 0 || !c.mounted) return;
    final accts = s
        .rows('accounts')
        .where((a) => a['archived'] == 0 && a['type'] != 'Fixed deposit')
        .toList();
    String display(RowData a) => "${a['name']} (#${a['id']})";
    final pick = await choose(c, 'Account', accts.map(display).toList());
    if (pick == null || !c.mounted) return;
    final acct = accts.firstWhere((a) => display(a) == pick)['id'];
    final day = await showDatePicker(
        context: c,
        initialDate: DateTime.now(),
        firstDate: DateTime(1900),
        lastDate: kind == 'Debt' || kind == 'Lending'
            ? DateTime.now()
            : DateTime(2200));
    if (day == null || !c.mounted) return;
    if (kind == 'Debt' || kind == 'Lending') {
      final due = await showDatePicker(
          context: c,
          initialDate: day,
          firstDate: day,
          lastDate: DateTime(2200));
      if (due == null) return;
      await s.save('loans', {
        'name': name,
        'kind': kind,
        'account': acct,
        'principal': amount,
        'day': dayKey(day),
        'due': dayKey(due)
      });
      return;
    }
    final type = kind == 'Subscription'
        ? 'Expense'
        : await choose(c, 'Transaction type', ['Income', 'Expense']);
    if (type == null || !c.mounted) return;
    final categories = s.rows('categories').where((a) => a['kind'] == type);
    final cat = await choose(
        c, 'Category', categories.map((v) => v['name'] as String).toList());
    if (cat == null || !c.mounted) return;
    final freq = await choose(
        c, 'Frequency', ['Daily', 'Weekly', 'Monthly', 'Yearly', 'Custom']);
    if (freq == null || !c.mounted) return;
    final days = freq == 'Custom'
        ? int.tryParse(await prompt(c, 'Interval in days') ?? '')
        : 1;
    if (days == null || days < 1) return;
    if (!c.mounted ||
        !await confirm(c, 'Enable automatic posting?',
            'Due occurrences from the selected date will post to the account.'))
      return;
    await s.save('recurring', {
      'name': name,
      'account': acct,
      'kind': type,
      'category': categories.firstWhere((r) => r['name'] == cat)['id'],
      'amount': amount,
      'subscription': kind == 'Subscription' ? 1 : 0,
      'next': dayKey(day),
      'frequency': freq,
      'anchor': day.day,
      'intervalDays': days
    });
  }

  int remaining(Store s, RowData l) =>
      l['principal'] -
      s
          .rows('repayments')
          .where((r) => r['loan'] == l['id'])
          .fold<int>(0, (v, r) => v + (r['principal'] as int));
  Future<void> repay(BuildContext c, Store s, RowData loan) async {
    final principal = minor(await prompt(c, 'Principal repaid') ?? '');
    if (principal == null || !c.mounted) return;
    final interest =
        minor(await prompt(c, 'Interest paid', initial: '0') ?? '');
    if (interest == null) return;
    if (principal < 0 || interest < 0 || principal + interest == 0)
      throw StateError('Enter a valid payment');
    await s.write((t) async {
      final paid = (await t.rawQuery(
              'SELECT COALESCE(SUM(principal),0) AS n FROM repayments WHERE loan=?',
              [loan['id']]))
          .single['n'] as int;
      if (paid + principal > loan['principal'])
        throw StateError('Principal exceeds outstanding balance');
      await t.insert('repayments', {
        'loan': loan['id'],
        'account': loan['account'],
        'day': today,
        'principal': principal,
        'interest': interest
      });
      if (interest > 0) {
        final kind = loan['kind'] == 'Debt' ? 'Expense' : 'Income';
        await t.rawInsert(
            'INSERT OR IGNORE INTO categories(name,kind) VALUES(?,?)',
            ['Loan interest', kind]);
        final cat = (await t.query('categories',
                where: 'name=? AND kind=?', whereArgs: ['Loan interest', kind]))
            .single;
        await t.insert('transactions', {
          'kind': kind,
          'amount': interest,
          'category': cat['id'],
          'day': today,
          'account': loan['account'],
          'description': loan['name']
        });
      }
    });
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider), loans = s.rows('loans');
    final totals = s.financeTotals(excludeDemo: false);
    final assets = totals.assets, debt = totals.liabilities;
    return screen(
        'Loans & recurring',
        feed([
          panel(c, [
            heading('Net worth'),
            Text(s.money(assets - debt),
                style: Theme.of(c)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
            note('Assets ${s.money(assets)} · Liabilities ${s.money(debt)}')
          ]),
          panel(c, [
            heading('Borrowing and lending'),
            Wrap(spacing: 8, children: [
              for (final k in ['Debt', 'Lending'])
                ActionChip(
                    label: Text('Add $k'),
                    onPressed: () => guard(c, () => create(c, s, k)))
            ])
          ]),
          for (final l in loans)
            panel(c, [
              heading(l['name']),
              note(
                  "${l['kind']} · Due ${l['due']} · ${s.money(remaining(s, l))} outstanding"),
              if (remaining(s, l) > 0)
                FilledButton.tonal(
                    onPressed: () => guard(c, () => repay(c, s, l)),
                    child: const Text('Record repayment')),
              for (final r
                  in s.rows('repayments').where((r) => r['loan'] == l['id']))
                note(
                    "${r['day']} · ${s.money(r['principal'])} principal + ${s.money(r['interest'])} interest")
            ]),
          panel(c, [
            heading('Recurring payments and subscriptions',
                action: ActionChip(
                    label: const Text('Add'),
                    onPressed: () => addSchedule(c, s))),
            if (s.rows('recurring').isEmpty)
              note('No recurring payments or subscriptions yet.'),
            for (final r in s.rows('recurring'))
              SwitchListTile(
                  title: Text(r['name']),
                  subtitle: Text(
                      "${r['subscription'] == 1 ? 'Subscription' : 'Recurring'} · ${r['frequency']} · ${s.money(r['amount'])} · Next ${r['next']}"),
                  value: r['paused'] == 0,
                  onChanged: (v) => guard(
                      c,
                      () => s.change('recurring', r['id'], {
                            'paused': v ? 0 : 1,
                            if (v && r['next'].compareTo(today) < 0)
                              'next': today
                          })))
          ])
        ]));
  }
}

Widget metricGrid(BuildContext c, Map<String, String> values) =>
    LayoutBuilder(builder: (ctx, box) {
      final narrow =
          box.maxWidth < 315 || MediaQuery.textScalerOf(c).scale(16) > 22;
      return Wrap(spacing: 10, children: [
        for (final e in values.entries)
          SizedBox(
              width: narrow ? box.maxWidth : (box.maxWidth - 10) / 2,
              child: panel(c, [
                Text(e.key),
                const SizedBox(height: 8),
                Text(e.value, style: Theme.of(c).textTheme.titleLarge)
              ]))
      ]);
    });

class CardSettings extends ConsumerWidget {
  const CardSettings(this.keysList, {super.key});
  final List<String> keysList;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider),
        order = s
            .pref('cards', keysList.join('|'))
            .split('|')
            .where(keysList.contains)
            .toList();
    return screen(
        'Dashboard cards',
        ListView(children: [
          for (final key in [
            ...order,
            ...keysList.where((k) => !order.contains(k))
          ])
            ListTile(
                title: Text(key),
                leading: Checkbox(
                    value: order.contains(key),
                    onChanged: (v) => guard(
                        c,
                        () => s.setting(
                            'cards',
                            (v == true
                                    ? [...order, key]
                                    : order.where((k) => k != key))
                                .join('|')))),
                trailing: order.indexOf(key) > 0
                    ? IconButton(
                        tooltip: 'Move up',
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: () => guard(c, () async {
                              final at = order.indexOf(key);
                              order.removeAt(at);
                              order.insert(at - 1, key);
                              await s.setting('cards', order.join('|'));
                            }))
                    : null)
        ]));
  }
}

class BinPage extends ConsumerWidget {
  const BinPage({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider), rows = s.rows('deleted_records');
    return screen(
        'Recycle bin',
        feed([
          Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: green.withAlpha(18),
                  borderRadius: BorderRadius.circular(18)),
              child: const Row(children: [
                Icon(Icons.info_outline, color: green),
                SizedBox(width: 12),
                Expanded(
                    child: Text(
                        'Deleted records stay here for 30 days. Restore an item to return it to its original section.'))
              ])),
          if (rows.isEmpty)
            panel(c, [
              const SizedBox(height: 14),
              const Icon(Icons.delete_sweep_outlined, size: 42, color: green),
              const SizedBox(height: 8),
              Text('Your recycle bin is empty',
                  textAlign: TextAlign.center,
                  style: Theme.of(c)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              note('Deleted records will appear here for up to 30 days.')
            ]),
          if (rows.isNotEmpty) heading('Recently deleted · ${rows.length}'),
          for (final r in rows)
            Builder(builder: (_) {
              final removed =
                  DateTime.tryParse(r['removed'] ?? '') ?? DateTime.now();
              final left =
                  (30 - DateTime.now().difference(removed).inDays).clamp(0, 30);
              return panel(c, [
                Row(children: [
                  CircleAvatar(
                      backgroundColor: green.withAlpha(20),
                      foregroundColor: green,
                      child: const Icon(Icons.description_outlined)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(r['title'],
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                        Text(
                            '${r['source']} · Deleted ${r['removed']} · $left days left',
                            style: Theme.of(c).textTheme.bodySmall)
                      ]))
                ]),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          onPressed: () => guard(c, () => s.recover(r)),
                          icon: const Icon(Icons.restore),
                          label: const Text('Restore'))),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                      tooltip: 'Permanently delete',
                      onPressed: () async {
                        if (await confirm(c, 'Permanently delete?',
                                'This entry cannot be recovered.') &&
                            c.mounted)
                          await guard(
                              c, () => s.remove('deleted_records', r['id']));
                      },
                      icon: const Icon(Icons.delete_forever_outlined))
                ]),
              ]);
            }),
        ]));
  }
}

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});
  @override
  ConsumerState<ReportsPage> createState() => _ReportsState();
}

class _ReportsState extends ConsumerState<ReportsPage> {
  late DateTimeRange range = DateTimeRange(
      start: DateTime(DateTime.now().year, DateTime.now().month),
      end: DateTime.now());
  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    bool included(String day) => within(day, range.start, shift(range.end, 1));
    final tx = recent(s).where((r) => included(r['day'])).toList();
    final reporting = s.reportingTransactions(tx);
    final summary = {
      'Income': s.money(total(reporting, 'Income')),
      'Expenses': s.money(total(reporting, 'Expense')),
      'Savings': s.money(total(reporting, 'Income') - total(reporting, 'Expense')),
      'Habit check-ins':
          '${s.rows('habit_logs').where((r) => included(r['day'])).length}',
      'Tasks completed':
          '${s.rows('tasks').where((r) => r['completed'] != null && included(r['completed'])).length}'
    };
    Future<void> export(bool pdf) async {
      Uint8List bytes;
      if (pdf) {
        final document = pw.Document();
        document.addPage(pw.MultiPage(
            build: (_) => [
                  pw.Header(level: 0, text: 'XTrack summary'),
                  pw.Text('${dayKey(range.start)} - ${dayKey(range.end)}'),
                  for (final e in summary.entries)
                    pw.Paragraph(text: '${e.key}: ${e.value}')
                ]));
        bytes = await document.save();
      } else {
        if (s.pref('hidden', '0') == '1')
          throw StateError(
              'Show financial balances before exporting transactions');
        final enhanced = tx.any((r) => r['activity'] != null ||
            (r['fee'] as int? ?? 0) != 0 || r['subcategory'] != null ||
            financeTags(r).isNotEmpty || financeSplits(r).isNotEmpty ||
            r['receipt'] != null || (r['reference'] ?? '') != '' ||
            (r['paymentMethod'] ?? '') != '' || r['minute'] != null);
        final rows = <List<dynamic>>[
          [
            'Date', 'Type', 'Amount', 'Account', 'Destination', 'Category', 'Description',
            if (enhanced) ...['Time', 'Fee', 'Currency', 'Subcategory', 'Tags',
              'Splits', 'Payment method', 'Reference', 'Receipt attached',
              'Transaction ID', 'Original ID', 'Reason', 'Recorded balance', 'Actual balance'],
          ],
          for (final t in tx)
            [
              t['day'], financeKind(t), decimal(t['amount']),
              label(s, 'accounts', t['account']),
              label(s, 'accounts', t['destination']),
              label(s, 'categories', t['category']), t['description'],
              if (enhanced) ...[
                t['minute'] == null ? '' : clock(c, t['minute']),
                decimal(t['fee'] as int? ?? 0),
                s.accountCurrency(s.rows('accounts').firstWhere((a) => a['id'] == t['account'])),
                label(s, 'finance_subcategories', t['subcategory']),
                financeTags(t).join(', '),
                financeSplits(t).map((r) =>
                    "${label(s, 'categories', r['category'])}: ${decimal(r['amount'])}").join(', '),
                t['paymentMethod'], t['reference'], t['receipt'] != null,
                t['id'], t['refundOf'], t['reason'],
                t['recordedBalance'] == null ? '' : decimal(t['recordedBalance']),
                t['actualBalance'] == null ? '' : decimal(t['actualBalance']),
              ],
            ],
        ];
        bytes = Uint8List.fromList(
            utf8.encode(const ListToCsvConverter().convert(rows)));
      }
      await Vault.device.invokeMethod<bool>('report', {
        'name': 'XTrack-${dayKey(range.end)}.${pdf ? 'pdf' : 'csv'}',
        'mime': pdf ? 'application/pdf' : 'text/csv',
        'bytes': bytes
      });
    }

    return screen(
        'Reports & exports',
        feed([
          panel(c, [
            heading('Report period'),
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading:
                    const Icon(Icons.calendar_month_outlined, color: green),
                title: Text('${dayKey(range.start)} – ${dayKey(range.end)}'),
                subtitle: const Text('Tap to choose another date range'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final v = await showDateRangePicker(
                      context: c,
                      firstDate: DateTime(1900),
                      lastDate: DateTime.now(),
                      initialDateRange: range);
                  if (v != null) setState(() => range = v);
                })
          ]),
          metricGrid(c, summary),
          panel(c, [
            heading('Export'),
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.picture_as_pdf_outlined, color: red),
                title: const Text('Summary report'),
                subtitle: const Text('Save a PDF overview for this period'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => guard(c, () => export(true))),
            const Divider(height: 1),
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.table_view_outlined, color: green),
                title: const Text('Transactions CSV'),
                subtitle: const Text(
                    'Export transactions for spreadsheets or backup'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => guard(c, () => export(false))),
          ]),
          panel(c, [
            heading('Import'),
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.file_upload_outlined, color: green),
                title: const Text('Import transaction CSV'),
                subtitle: const Text('Use a CSV exported from XTrack'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => guard(c, () => importCsv(c, s)))
          ]),
        ]));
  }
}

class CheckItems extends ConsumerWidget {
  const CheckItems(this.kind, this.id, {super.key});
  final String kind;
  final int id;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider),
        task = kind == 'Task',
        table = task ? 'subtasks' : 'milestones',
        owner = task ? 'task' : 'goal';
    return panel(c, [
      heading(task ? 'Subtasks' : 'Milestones',
          action: link(
              'Add',
              () => guard(c, () async {
                    final name = await prompt(
                        c, task ? 'Subtask name' : 'Milestone name');
                    if (name != null && name.isNotEmpty)
                      await s.save(table, {owner: id, 'name': name});
                  }))),
      for (final r in s.rows(table).where((r) => r[owner] == id))
        CheckboxListTile(
            value: r['done'] == 1,
            title: Text(r['name']),
            onChanged: (v) => guard(
                c, () => s.change(table, r['id'], {'done': v == true ? 1 : 0})))
    ]);
  }
}

class Board extends ConsumerWidget {
  const Board({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    return screen(
        'Kanban board',
        feed([
          for (final stage in ['To Do', 'In Progress', 'Completed'])
            panel(c, [
              heading(stage),
              for (final r in s.rows('tasks').where((t) =>
                  (t['completed'] != null
                      ? 'Completed'
                      : t['stage'] ?? 'To Do') ==
                  stage))
                ListTile(
                    title: Text(r['name']),
                    subtitle: Text(r['day']),
                    onTap: () => edit(c, 'Task', r),
                    trailing: PopupMenuButton<String>(
                        onSelected: (v) => guard(
                            c,
                            () => s.change('tasks', r['id'], {
                                  'stage': v == 'Completed' ? 'To Do' : v,
                                  'completed': v == 'Completed' ? today : null
                                })),
                        itemBuilder: (_) => [
                              for (final v in [
                                'To Do',
                                'In Progress',
                                'Completed'
                              ])
                                PopupMenuItem(value: v, child: Text(v))
                            ]))
            ])
        ]));
  }
}

Future<void> importCsv(BuildContext c, Store s) async {
  final raw = await Vault.device.invokeMethod<Uint8List>('open');
  if (raw == null || !c.mounted) return;
  final lines = const CsvToListConverter(shouldParseNumbers: false, eol: '\n')
      .convert(utf8.decode(raw).replaceAll('\r\n', '\n'));
  if (lines.isEmpty ||
      lines.first.join('|') !=
          'Date|Type|Amount|Account|Destination|Category|Description')
    throw const FormatException(
        'Select a seven-column transaction CSV. Use an encrypted backup to restore full finance records.');
  final candidates = <RowData>[];
  var skipped = 0;
  int resolve(String table, String name, {String? kind}) {
    final matches = s
        .rows(table)
        .where((r) => r['name'] == name && (kind == null || r['kind'] == kind));
    if (matches.length != 1)
      throw FormatException('Missing or ambiguous $table entry: $name');
    return matches.single['id'];
  }

  String fingerprint(RowData r) => jsonEncode([
        for (final key in [
          'day',
          'kind',
          'amount',
          'account',
          'destination',
          'category',
          'description'
        ])
          r[key]
      ]);
  final seen = s.rows('transactions').map(fingerprint).toSet();
  for (final line in lines.skip(1)) {
    if (line.length == 1 && line.first == '') continue;
    if (line.length != 7)
      throw const FormatException('Expected seven columns per row');
    final day = line[0] as String,
        kind = line[1] as String,
        amount = minor(line[2]);
    if (dayKey(DateTime.parse(day)) != day ||
        day.compareTo(today) > 0 ||
        amount == null ||
        amount <= 0 ||
        !['Income', 'Expense', 'Transfer'].contains(kind))
      throw FormatException('Invalid transaction: $day $kind');
    final r = {
      'day': day,
      'kind': kind,
      'amount': amount,
      'account': resolve('accounts', line[3]),
      'destination': kind == 'Transfer' ? resolve('accounts', line[4]) : null,
      'category': kind == 'Transfer'
          ? null
          : resolve('categories', line[5], kind: kind),
      'description': line[6]
    };
    if (seen.add(fingerprint(r))) {
      candidates.add(r);
    } else {
      skipped++;
    }
  }
  if (!c.mounted ||
      !await confirm(c, 'Import ${candidates.length} transactions?',
          '$skipped duplicate rows skipped.\n${candidates.take(4).map((r) => "${r['day']} · ${r['kind']} · ${s.money(r['amount'])}").join('\n')}'))
    return;
  await s.write((t) async {
    final existing = (await t.query('transactions')).map(fingerprint).toSet();
    for (final r in candidates) {
      if (existing.add(fingerprint(r))) await t.insert('transactions', r);
    }
  });
}
