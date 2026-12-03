part of '../main.dart';

class MeasurementDashboard extends ConsumerWidget {
  const MeasurementDashboard({super.key, this.header});

  final Widget? header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    final sessions = store.bodySessions;
    final last = latestMeasurementDay(sessions);
    final interval = measurementInterval(store.pref('body_interval', '14'));
    final due = nextMeasurementDay(last, interval);
    final stats = <Widget>[
      for (final field in store.bodyFields.entries)
        if (sessions.any((session) => session.values.containsKey(field.key)))
          _MeasurementSummary(field.key, field.value, store, sessions),
    ];
    final legacyHeight = store.latestBodyHeight;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (header != null) header!,
        panel(context, [
          heading('Body measurements'),
          const SizedBox(height: 8),
          Text('Last measurement: ${last ?? 'No measurements yet'}'),
          Text(due == null
              ? 'Next measurement: Set by your first entry'
              : 'Next measurement: ${dayKey(due)}${dayKey(due).compareTo(today) < 0 ? ' (overdue)' : ''}'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () =>
                    open<String>(context, const _MeasurementEditor()),
                icon: const Icon(Icons.add),
                label: const Text('Add Measurement'),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    open<void>(context, const _MeasurementCharts()),
                icon: const Icon(Icons.show_chart),
                label: const Text('Progress charts'),
              ),
              TextButton.icon(
                onPressed: () =>
                    open<void>(context, const _MeasurementFields()),
                icon: const Icon(Icons.tune),
                label: const Text('Fields and units'),
              ),
              TextButton.icon(
                onPressed: () =>
                    open<void>(context, const _MeasurementSchedule()),
                icon: const Icon(Icons.notifications_outlined),
                label: const Text('Reminder schedule'),
              ),
            ],
          ),
        ]),
        panel(context, [
          heading('Latest measurements'),
          if (stats.isEmpty)
            note('Add a measurement to see changes over time.'),
          if (legacyHeight != null &&
              !sessions.any((session) => session.values.containsKey('height')))
            note(
                'Saved height: ${_bodyValue(store, 'height', legacyHeight)} (date unavailable)'),
          ...stats,
        ]),
        panel(context, [
          heading('Measurement history'),
          if (sessions.isEmpty) note('No sessions yet.'),
          for (final session in sessions)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(session.day),
              subtitle: Text('${session.values.length} recorded measurements'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  open<void>(context, _MeasurementDetails(session.day)),
            ),
        ]),
      ],
    );
  }
}

String _bodyUnit(Store store, String field) =>
    field == 'weight' ? 'kg' : (store.bodyUsesInches ? 'in' : 'cm');

double _displayBodyValue(Store store, String field, double value) =>
    _bodyUnit(store, field) == 'in' ? value / 2.54 : value;

String _bodyValue(Store store, String field, double value,
    {bool signed = false}) {
  final displayed = _displayBodyValue(store, field, value);
  return '${signed && displayed > 0 ? '+' : ''}${displayed.toStringAsFixed(2)} ${_bodyUnit(store, field)}';
}

class _MeasurementSummary extends StatelessWidget {
  const _MeasurementSummary(this.field, this.label, this.store, this.sessions);

  final String field, label;
  final Store store;
  final List<MeasurementSession> sessions;

  @override
  Widget build(BuildContext context) {
    final series = measurementSeries(sessions, field);
    final latest = series.last;
    final previous = series.length > 1 ? series[series.length - 2] : null;
    final initial = series.first;
    String value(double number) => _bodyValue(store, field, number);
    String change(double number) =>
        _bodyValue(store, field, number, signed: true);
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text('${value(latest.$2)} · ${latest.$1}'),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(previous == null
            ? 'Previous: —'
            : 'Previous: ${value(previous.$2)} · ${previous.$1}'),
        Text(
            'Since previous: ${previous == null ? '—' : change(latest.$2 - previous.$2)}'),
        Text('Initial: ${value(initial.$2)} · ${initial.$1}'),
        Text('Since first: ${change(latest.$2 - initial.$2)}'),
        TextButton(
          onPressed: () =>
              open<void>(context, _MeasurementCharts(initialField: field)),
          child: const Text('View chart'),
        ),
      ],
    );
  }
}

class _MeasurementDetails extends ConsumerWidget {
  const _MeasurementDetails(this.day);

  final String day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    final session =
        store.bodySessions.where((session) => session.day == day).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(day)),
      body: session == null
          ? const Center(child: Text('This session is no longer available.'))
          : feed([
              panel(context, [
                for (final field in store.bodyFields.entries)
                  if (session.values.containsKey(field.key))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(field.value),
                      subtitle: Text(_bodyValue(
                          store, field.key, session.values[field.key]!)),
                    ),
                if (session.values.isEmpty) note('No values recorded.'),
                if (session.notes.isNotEmpty) note(session.notes),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: () async {
                        final updated = await open<String>(
                            context, _MeasurementEditor(session: session));
                        if (context.mounted &&
                            updated != null &&
                            updated != day) {
                          Navigator.pop(context);
                        }
                      },
                      child: const Text('Edit measurement'),
                    ),
                    TextButton(
                      onPressed: () => guard(context, () async {
                        if (!await confirm(context, 'Delete measurement?',
                            'Delete the measurements and any body weight recorded on $day?')) {
                          return;
                        }
                        await store.deleteBodySession(day);
                        if (context.mounted) Navigator.pop(context);
                      }),
                      child: const Text('Delete measurement'),
                    ),
                  ],
                ),
              ]),
            ]),
    );
  }
}

class _MeasurementEditor extends ConsumerStatefulWidget {
  const _MeasurementEditor({this.session});

  final MeasurementSession? session;

  @override
  ConsumerState<_MeasurementEditor> createState() => _MeasurementEditorState();
}

class _MeasurementEditorState extends ConsumerState<_MeasurementEditor> {
  late String day = widget.session?.day ?? today;
  late String notes = widget.session?.notes ?? '';
  final form = GlobalKey<FormState>();
  final inputs = <String, String>{};
  bool saving = false;

  Future<void> save(Store store) async {
    if (saving || !form.currentState!.validate()) return;
    final values = <String, double>{...?widget.session?.values};
    for (final entry in inputs.entries) {
      final input = entry.value.trim();
      if (input.isEmpty) {
        values.remove(entry.key);
      } else {
        final number = double.parse(input);
        values[entry.key] =
            _bodyUnit(store, entry.key) == 'in' ? number * 2.54 : number;
      }
    }
    setState(() => saving = true);
    try {
      await store.saveBodySession(MeasurementSession(day, values, notes),
          originalDay: widget.session?.day);
      if (mounted) Navigator.pop(context, day);
    } catch (error) {
      if (mounted) message(context, error);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(storeProvider);
    final reference = <String, double>{};
    for (final session in store.bodySessions) {
      if (session.day.compareTo(day) >= 0 || session.day == widget.session?.day)
        continue;
      for (final entry in session.values.entries) {
        reference.putIfAbsent(entry.key, () => entry.value);
      }
    }
    final priorHeight = double.tryParse(store.pref('height', ''));
    if (priorHeight != null) reference.putIfAbsent('height', () => priorHeight);
    final dateSession = widget.session == null
        ? store.bodySessions.where((session) => session.day == day).firstOrNull
        : null;
    return Scaffold(
      appBar: AppBar(
          title: Text(
              widget.session == null ? 'Add Measurement' : 'Edit measurement')),
      body: SafeArea(
        child: Form(
          key: form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_today_outlined),
                    title: const Text('Measurement date'),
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
                            if (date != null && mounted)
                              setState(() => day = dayKey(date));
                          },
                  ),
                  if (dateSession != null) ...[
                    note('A session already exists on this date.'),
                    OutlinedButton(
                      onPressed: () => Navigator.pushReplacement(
                        context,
                        MaterialPageRoute<String>(
                            builder: (_) =>
                                _MeasurementEditor(session: dateSession)),
                      ),
                      child: const Text('Edit existing session'),
                    ),
                  ],
                  note(
                      'Enter the fields you measured and leave the others blank.'),
                  for (final field in store.bodyFields.entries)
                    if (store.bodyFieldEnabled(field.key) ||
                        (widget.session?.values.containsKey(field.key) ??
                            false))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextFormField(
                          key: ValueKey(field.key),
                          enabled: !saving,
                          initialValue:
                              widget.session?.values[field.key] == null
                                  ? ''
                                  : _displayBodyValue(store, field.key,
                                          widget.session!.values[field.key]!)
                                      .toStringAsFixed(2),
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            labelText: field.value,
                            suffixText: _bodyUnit(store, field.key),
                            helperText: reference[field.key] == null
                                ? null
                                : 'Previous: ${_bodyValue(store, field.key, reference[field.key]!)}',
                          ),
                          onChanged: (value) => inputs[field.key] = value,
                          validator: (value) {
                            if (value == null || value.trim().isEmpty)
                              return null;
                            final number = double.tryParse(value);
                            if (number == null ||
                                !number.isFinite ||
                                number <= 0 ||
                                (field.key == 'weight' &&
                                    minor(value) == null)) {
                              return field.key == 'weight'
                                  ? 'Enter a positive weight with up to 2 decimal places.'
                                  : 'Enter a positive measurement.';
                            }
                            return null;
                          },
                        ),
                      ),
                  TextFormField(
                    initialValue: notes,
                    enabled: !saving,
                    maxLines: 3,
                    decoration:
                        const InputDecoration(labelText: 'Notes (optional)'),
                    onChanged: (value) => notes = value,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: saving || dateSession != null
                        ? null
                        : () => save(store),
                    child: Text(saving ? 'Saving…' : 'Save Measurement'),
                  ),
                ]),
          ),
        ),
      ),
    );
  }
}

class _MeasurementFields extends ConsumerWidget {
  const _MeasurementFields();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(storeProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Fields and units')),
      body: feed([
        DropdownButtonFormField<String>(
          value: store.bodyUsesInches ? 'in' : 'cm',
          decoration: const InputDecoration(labelText: 'Length unit'),
          items: const [
            DropdownMenuItem(value: 'cm', child: Text('Centimetres')),
            DropdownMenuItem(value: 'in', child: Text('Inches')),
          ],
          onChanged: (unit) {
            if (unit != null)
              guard(context, () => store.setting('body_unit', unit));
          },
        ),
        const SizedBox(height: 8),
        note(
            'Enabled fields appear in new entries. All recorded values stay in history and charts.'),
        for (final field in store.bodyFields.entries)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(field.value),
            value: store.bodyFieldEnabled(field.key),
            onChanged: (enabled) => guard(
                context, () => store.setBodyFieldEnabled(field.key, enabled)),
          ),
        FilledButton.tonalIcon(
          onPressed: () => guard(context, () async {
            final name = await prompt(context, 'Custom measurement name');
            if (name != null) await store.addBodyField(name);
          }),
          icon: const Icon(Icons.add),
          label: const Text('Add custom field'),
        ),
      ]),
    );
  }
}

class _MeasurementSchedule extends ConsumerStatefulWidget {
  const _MeasurementSchedule();

  @override
  ConsumerState<_MeasurementSchedule> createState() =>
      _MeasurementScheduleState();
}

class _MeasurementScheduleState extends ConsumerState<_MeasurementSchedule> {
  late final store = ref.read(storeProvider);
  late final interval =
      TextEditingController(text: store.pref('body_interval', '14'));
  late int option = switch (measurementInterval(interval.text)) {
    7 => 7,
    14 => 14,
    30 => 30,
    _ => 0,
  };
  late int minute = measurementMinute(store.pref('body_minute', '540'));
  late bool enabled = store.pref('body_notify', '0') == '1';
  bool saving = false;

  @override
  void dispose() {
    interval.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final days = option == 0 ? int.tryParse(interval.text.trim()) : option;
    if (days == null || days < 1 || days > 3650) {
      message(context, 'Enter an interval between 1 and 3650 days.');
      return;
    }
    setState(() => saving = true);
    try {
      if (enabled && !await store.alarms.permission()) {
        throw StateError('Notifications are disabled in Android settings.');
      }
      await store.saveBodySchedule(days, minute, enabled);
      if (mounted && store.reminderError == null) Navigator.pop(context);
    } catch (error) {
      if (mounted) message(context, error);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(storeProvider);
    final due = nextMeasurementDay(latestMeasurementDay(current.bodySessions),
        option == 0 ? measurementInterval(interval.text) : option);
    return Scaffold(
      appBar: AppBar(title: const Text('Measurement reminder')),
      body: feed([
        DropdownButtonFormField<int>(
          value: option,
          decoration: const InputDecoration(labelText: 'Measurement interval'),
          items: const [
            DropdownMenuItem(value: 7, child: Text('Every 7 days')),
            DropdownMenuItem(value: 14, child: Text('Every 14 days')),
            DropdownMenuItem(value: 30, child: Text('Every 30 days')),
            DropdownMenuItem(value: 0, child: Text('Custom interval')),
          ],
          onChanged: saving ? null : (value) => setState(() => option = value!),
        ),
        if (option == 0)
          TextField(
            controller: interval,
            enabled: !saving,
            keyboardType: TextInputType.number,
            decoration:
                const InputDecoration(labelText: 'Days between measurements'),
            onChanged: (_) => setState(() {}),
          ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Reminder time'),
          subtitle: Text(clock(context, minute)),
          onTap: saving
              ? null
              : () async {
                  final time = await showTimePicker(
                    context: context,
                    initialTime:
                        TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
                  );
                  if (time != null && mounted)
                    setState(() => minute = time.hour * 60 + time.minute);
                },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Measurement notifications'),
          value: enabled,
          onChanged: saving ? null : (value) => setState(() => enabled = value),
        ),
        if (due == null)
          note('The schedule starts when you record your first measurement.')
        else ...[
          note('Next measurement: ${dayKey(due)}'),
          if (enabled)
            note(
                'Next notification: ${dayKey(measurementReminderDay(due, option == 0 ? measurementInterval(interval.text) : option, minute, DateTime.now()))} · ${clock(context, minute)}'),
        ],
        if (current.reminderError != null) note(current.reminderError!),
        FilledButton(
          onPressed: saving ? null : save,
          child: const Text('Save reminder schedule'),
        ),
      ]),
    );
  }
}

enum _MeasurementRange {
  month('Last month', 1),
  threeMonths('Last 3 months', 3),
  sixMonths('Last 6 months', 6),
  year('This year'),
  all('All time'),
  custom('Custom date range');

  const _MeasurementRange(this.label, [this.months]);
  final String label;
  final int? months;
}

class _MeasurementCharts extends ConsumerStatefulWidget {
  const _MeasurementCharts({this.initialField = 'chest'});

  final String initialField;

  @override
  ConsumerState<_MeasurementCharts> createState() => _MeasurementChartsState();
}

class _MeasurementChartsState extends ConsumerState<_MeasurementCharts> {
  late String selected = widget.initialField;
  var range = _MeasurementRange.all;
  DateTimeRange? dates;

  Future<void> pickRange(_MeasurementRange? value) async {
    if (value == null) return;
    if (value == _MeasurementRange.custom) {
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: DateTime.now(),
        initialDateRange: dates,
      );
      if (picked == null || !mounted) return;
      dates = picked;
    }
    setState(() => range = value);
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(storeProvider);
    final now = DateTime.now();
    final start = switch (range) {
      _MeasurementRange.year => DateTime(now.year),
      _MeasurementRange.custom => dates?.start,
      _ =>
        range.months == null ? null : measurementMonthsAgo(now, range.months!),
    };
    final end = range == _MeasurementRange.custom ? dates?.end : null;
    final pair = measurementPairs[selected];
    final keys = pair == null ? [selected] : [pair.$1, pair.$2];
    final sessions = store.bodySessions;
    final fields = store.bodyFields;
    final series = {
      for (final key in keys)
        key: measurementSeries(sessions, key,
            from: start == null ? null : dayKey(start),
            through: end == null ? null : dayKey(end)),
    };
    final recorded = series.values.expand((points) => points).toList();
    final palette = [Theme.of(context).colorScheme.primary, Colors.deepOrange];
    return Scaffold(
      appBar: AppBar(title: const Text('Measurement progress')),
      body: feed([
        DropdownButtonFormField<String>(
          value: selected,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Measurement'),
          items: [
            for (final field in fields.entries)
              DropdownMenuItem(
                  value: field.key,
                  child: Text(field.value, overflow: TextOverflow.ellipsis)),
            for (final name in measurementPairs.keys)
              DropdownMenuItem(value: name, child: Text(name)),
          ],
          onChanged: (value) => setState(() => selected = value!),
        ),
        const SizedBox(height: 12),
        InputDecorator(
          decoration: const InputDecoration(labelText: 'Date filter'),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<_MeasurementRange>(
              value: range,
              isExpanded: true,
              isDense: true,
              items: [
                for (final value in _MeasurementRange.values)
                  DropdownMenuItem(value: value, child: Text(value.label)),
              ],
              onChanged: pickRange,
            ),
          ),
        ),
        if (range == _MeasurementRange.custom)
          TextButton(
            onPressed: () => pickRange(range),
            child: Text('${dayKey(dates!.start)} – ${dayKey(dates!.end)}'),
          ),
        const SizedBox(height: 12),
        if (recorded.isEmpty)
          note('No recorded values in this date range.')
        else
          panel(context, [
            _MeasurementPlot(store, series, palette),
            for (final (index, field) in keys.indexed) ...[
              Text(fields[field]!,
                  style: TextStyle(
                      color: palette[index], fontWeight: FontWeight.bold)),
              _seriesSummary(store, field, series[field]!),
            ],
          ]),
        if (recorded.isNotEmpty)
          panel(context, [
            heading('Recorded values'),
            for (final field in keys)
              for (final point in series[field]!.reversed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_bodyValue(store, field, point.$2)),
                  subtitle: Text(pair == null
                      ? point.$1
                      : '${point.$1} · ${fields[field]}'),
                ),
          ]),
      ]),
    );
  }

  Widget _seriesSummary(
      Store store, String field, List<(String, double)> points) {
    if (points.isEmpty) return note('No recorded values for this side.');
    final first = points.first;
    final last = points.last;
    final change = last.$2 - first.$2;
    final percentage = first.$2 == 0
        ? '—'
        : '${change > 0 ? '+' : ''}${(100 * change / first.$2).toStringAsFixed(1)}%';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        'Initial: ${_bodyValue(store, field, first.$2)} · ${first.$1}\n'
        'Latest: ${_bodyValue(store, field, last.$2)} · ${last.$1}\n'
        'Change: ${_bodyValue(store, field, change, signed: true)} ($percentage)',
      ),
    );
  }
}

class _MeasurementPlot extends StatelessWidget {
  const _MeasurementPlot(this.store, this.series, this.palette);

  final Store store;
  final Map<String, List<(String, double)>> series;
  final List<Color> palette;

  @override
  Widget build(BuildContext context) {
    final bars = [
      for (final (index, entry) in series.entries.indexed)
        if (entry.value.isNotEmpty)
          LineChartBarData(
            spots: [
              for (final point in entry.value)
                FlSpot(
                  DateTime.parse('${point.$1}T00:00:00Z')
                          .millisecondsSinceEpoch /
                      86400000,
                  _displayBodyValue(store, entry.key, point.$2),
                ),
            ],
            color: Colors.transparent,
            barWidth: 0,
            dotData: FlDotData(
              getDotPainter: (spot, percent, bar, indexInBar) =>
                  FlDotCirclePainter(
                radius: 4,
                color: palette[index],
                strokeWidth: 1,
                strokeColor: Theme.of(context).colorScheme.surface,
              ),
            ),
          ),
    ];
    final spots = bars.expand((bar) => bar.spots).toList();
    final xs = spots.map((point) => point.x).toList()..sort();
    final ys = spots.map((point) => point.y).toList()..sort();
    final padding = ys.last == ys.first ? 1.0 : (ys.last - ys.first) * .12;
    String date(double x) =>
        dayKey(DateTime.fromMillisecondsSinceEpoch((x * 86400000).round(),
            isUtc: true));
    return SizedBox(
      height: 215,
      child: LineChart(
        LineChartData(
          minX: xs.first - 1,
          maxX: xs.last + 1,
          minY: ys.first - padding,
          maxY: ys.last + padding,
          lineBarsData: bars,
          borderData: FlBorderData(show: false),
          titlesData: const FlTitlesData(
            topTitles: AxisTitles(),
            rightTitles: AxisTitles(),
            bottomTitles: AxisTitles(),
            leftTitles: AxisTitles(
                sideTitles: SideTitles(showTitles: true, reservedSize: 48)),
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItems: (points) => [
                for (final point in points)
                  LineTooltipItem(
                    '${date(point.x)}\n${point.y.toStringAsFixed(2)} ${_bodyUnit(store, series.keys.first)}',
                    const TextStyle(color: Colors.white),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
