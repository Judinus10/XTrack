import 'dart:convert';

import 'metrics.dart';

const measurementFields = {
  'weight': 'Body weight',
  'height': 'Height',
  'neck': 'Neck',
  'shoulder_width': 'Shoulder width',
  'shoulder_circumference': 'Shoulder circumference',
  'chest': 'Chest',
  'stomach': 'Stomach / belly',
  'waist': 'Waist',
  'hips': 'Hips',
  'left_arm': 'Left upper arm',
  'right_arm': 'Right upper arm',
  'left_forearm': 'Left forearm',
  'right_forearm': 'Right forearm',
  'left_thigh': 'Left thigh',
  'right_thigh': 'Right thigh',
  'left_calf': 'Left calf',
  'right_calf': 'Right calf',
  'shoulder': 'Shoulder (legacy, type unspecified)',
  'thigh': 'Thigh (legacy, side unspecified)',
};

const legacyMeasurementColumns = [
  'chest',
  'waist',
  'left_arm',
  'right_arm',
  'shoulder',
  'thigh',
];

const measurementPairs = {
  'Both upper arms': ('left_arm', 'right_arm'),
  'Both forearms': ('left_forearm', 'right_forearm'),
  'Both thighs': ('left_thigh', 'right_thigh'),
  'Both calves': ('left_calf', 'right_calf'),
};

Map<String, dynamic> measurementMap(Object? raw) {
  if (raw is! String || raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : {};
  } on FormatException {
    return {};
  }
}

class MeasurementSession {
  const MeasurementSession(this.day, this.values, this.notes);

  final String day;
  // Lengths are centimetres and weight is kilograms.
  final Map<String, double> values;
  final String notes;
}

List<MeasurementSession> measurementSessions(Map<String, List<RowData>> data) {
  final body = {
    for (final row in data['body_measurements'] ?? <RowData>[])
      row['day'] as String: row,
  };
  final weight = {
    for (final row in data['measurements'] ?? <RowData>[])
      row['day'] as String: (row['weight'] as num) / 100,
  };
  final days = {...body.keys, ...weight.keys}.toList()
    ..sort((a, b) => b.compareTo(a));
  return [
    for (final day in days)
      MeasurementSession(
          day,
          {
            for (final entry in measurementMap(body[day]?['extra']).entries)
              if (entry.value is num)
                entry.key: (entry.value as num).toDouble(),
            for (final key in legacyMeasurementColumns)
              if (body[day]?[key] is num)
                key: (body[day]![key] as num).toDouble(),
            if (weight.containsKey(day)) 'weight': weight[day]!,
          },
          body[day]?['notes'] as String? ?? ''),
  ];
}

String? latestMeasurementDay(List<MeasurementSession> sessions) {
  for (final session in sessions) {
    if (session.values.isNotEmpty) return session.day;
  }
  return null;
}

int measurementInterval(String value) =>
    (int.tryParse(value) ?? 14).clamp(1, 3650);

int measurementMinute(String value) =>
    (int.tryParse(value) ?? 540).clamp(0, 1439);

DateTime? nextMeasurementDay(String? last, int interval) =>
    last == null ? null : shift(DateTime.parse(last), interval);

DateTime measurementReminderDay(
    DateTime due, int interval, int minute, DateTime now) {
  final day = DateTime.utc(now.year, now.month, now.day);
  final dueDay = DateTime.utc(due.year, due.month, due.day);
  final elapsed = day.difference(dueDay).inDays;
  if (elapsed < 0) return due;
  final intervals = elapsed ~/ interval;
  final candidate = shift(due, intervals * interval);
  final missed =
      dayKey(candidate) != dayKey(now) || now.hour * 60 + now.minute >= minute;
  return missed ? shift(candidate, interval) : candidate;
}

DateTime measurementMonthsAgo(DateTime date, int months) {
  final target = DateTime(date.year, date.month - months);
  final lastDay = DateTime(target.year, target.month + 1, 0).day;
  return DateTime(target.year, target.month, date.day.clamp(1, lastDay));
}

List<(String, double)> measurementSeries(
  List<MeasurementSession> sessions,
  String field, {
  String? from,
  String? through,
}) =>
    [
      for (final session in sessions.reversed)
        if (session.values.containsKey(field) &&
            (from == null || session.day.compareTo(from) >= 0) &&
            (through == null || session.day.compareTo(through) <= 0))
          (session.day, session.values[field]!),
    ];
