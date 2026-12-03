part of 'store.dart';

extension MeasurementRecords on Store {
  List<MeasurementSession> get bodySessions => measurementSessions(data);

  Map<String, String> get bodyFields => {
        ...measurementFields,
        for (final entry
            in measurementMap(pref('body_custom_fields', '')).entries)
          if (entry.value is String) entry.key: entry.value as String,
      };

  bool bodyFieldEnabled(String key) {
    final enabled = measurementMap(pref('body_enabled_fields', ''));
    return enabled[key] as bool? ?? !['shoulder', 'thigh'].contains(key);
  }

  double? get latestBodyHeight =>
      measurementSeries(bodySessions, 'height').lastOrNull?.$2 ??
      double.tryParse(pref('height', ''));

  bool get bodyUsesInches => pref('body_unit', 'cm') == 'in';

  Future<void> saveBodyWeight(String day, int weight, {String? originalDay}) =>
      write((t) async {
        if (originalDay != null && originalDay != day) {
          final destination =
              await t.query('measurements', where: 'day=?', whereArgs: [day]);
          if (destination.isNotEmpty) {
            throw StateError('A weight entry already exists on this date.');
          }
        }
        await _writeMeasurementRow(t, 'measurements', originalDay ?? day,
            {'day': day, 'weight': weight});
        await _refreshWeightGoals(t);
      }, reschedule: true);

  Future<void> setBodyFieldEnabled(String key, bool enabled) =>
      write((t) async {
        final fields =
            measurementMap(await _bodyPref(t, 'body_enabled_fields'));
        fields[key] = enabled;
        await _setBodyPref(t, 'body_enabled_fields', jsonEncode(fields));
      });

  Future<void> addBodyField(String label) => write((t) async {
        final name = label.trim();
        final fields = measurementMap(await _bodyPref(t, 'body_custom_fields'));
        if (name.isEmpty || name.length > 60) {
          throw ArgumentError('Enter a field name of 1–60 characters.');
        }
        if ([...measurementFields.values, ...fields.values].any((existing) =>
            existing.toString().toLowerCase() == name.toLowerCase())) {
          throw StateError('A measurement with this name already exists.');
        }
        fields['custom_${fields.length + 1}'] = name;
        await _setBodyPref(t, 'body_custom_fields', jsonEncode(fields));
      });

  Future<void> saveBodySchedule(int interval, int minute, bool notify) =>
      write((t) async {
        await _setBodyPref(t, 'body_interval', interval.toString());
        await _setBodyPref(t, 'body_minute', minute.toString());
        await _setBodyPref(t, 'body_notify', notify ? '1' : '0');
      }, reschedule: true);

  Future<void> saveBodySession(MeasurementSession session,
          {String? originalDay}) =>
      write((t) async {
        final day = session.day;
        final date = DateTime.tryParse(day);
        if (date == null || dayKey(date) != day || day.compareTo(today) > 0) {
          throw ArgumentError('Choose a valid measurement date through today.');
        }
        if (session.values.isEmpty ||
            session.values.entries.any((entry) =>
                !bodyFields.containsKey(entry.key) ||
                !entry.value.isFinite ||
                entry.value <= 0) ||
            (session.values['weight'] ?? 1) < .005) {
          throw ArgumentError('Enter at least one valid positive measurement.');
        }

        final existing = await _readBodySession(t, originalDay ?? day);
        if (originalDay != null && existing == null) {
          throw StateError('This measurement session no longer exists.');
        }
        if (originalDay == null && existing != null ||
            originalDay != null &&
                originalDay != day &&
                await _readBodySession(t, day) != null) {
          throw StateError(
              'A session already exists on this date. Open it from history to edit it.');
        }

        final weight = session.values['weight'];
        final lengths = Map<String, double>.of(session.values)
          ..remove('weight');
        final body = <String, Object?>{'day': day};
        for (final key in legacyMeasurementColumns) {
          body[key] = lengths.remove(key);
        }
        body['extra'] = lengths.isEmpty ? null : jsonEncode(lengths);
        body['notes'] =
            session.notes.trim().isEmpty ? null : session.notes.trim();
        final hasBody = session.values.keys.any((key) => key != 'weight') ||
            body['notes'] != null;
        final source = originalDay ?? day;
        await _writeMeasurementRow(
            t, 'body_measurements', source, hasBody ? body : null);
        await _writeMeasurementRow(
            t,
            'measurements',
            source,
            weight == null
                ? null
                : {'day': day, 'weight': (weight * 100).round()});
        await _refreshWeightGoals(t);
      }, reschedule: true);

  Future<void> deleteBodySession(String day) => write((t) async {
        await _writeMeasurementRow(t, 'body_measurements', day, null);
        await _writeMeasurementRow(t, 'measurements', day, null);
        await _refreshWeightGoals(t);
      }, reschedule: true);
}

Future<String?> _bodyPref(Transaction t, String key) async =>
    (await t.query('settings', where: 'key=?', whereArgs: [key]))
        .firstOrNull?['value'] as String?;

Future<void> _setBodyPref(Transaction t, String key, String value) async {
  await t.insert('settings', {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<MeasurementSession?> _readBodySession(Transaction t, String day) async =>
    measurementSessions({
      for (final table in ['body_measurements', 'measurements'])
        table: await t.query(table, where: 'day=?', whereArgs: [day]),
    }).firstOrNull;

Future<void> _writeMeasurementRow(
    Transaction t, String table, String day, Map<String, Object?>? row) async {
  if (row == null) {
    await t.delete(table, where: 'day=?', whereArgs: [day]);
  } else if (await t.update(table, row, where: 'day=?', whereArgs: [day]) ==
      0) {
    await t.insert(table, row);
  }
}

Future<void> _refreshWeightGoals(Transaction t) => t.execute(
    "UPDATE goals SET current=COALESCE((SELECT weight FROM measurements ORDER BY day DESC LIMIT 1),0) WHERE category='Weight loss'");
