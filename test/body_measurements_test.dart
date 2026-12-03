import 'dart:io';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as zones;
import 'package:xtrack/core/alarms.dart';
import 'package:xtrack/core/body_measurements.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/main.dart';

class _TestStore extends Store {
  int reminderRefreshes = 0;

  @override
  Future<void> sync() async {
    reminderRefreshes++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  testWidgets('open the shared entry and filter real chart points on mobile',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _TestStore()
      ..data = {
        'settings': [],
        'body_measurements': [
          {'day': '2024-12-13', 'chest': 92.0, 'left_arm': 31.0},
          {'day': '2024-12-20', 'chest': 94.0, 'right_arm': 32.0},
        ],
      };
    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => store)],
      child: const MaterialApp(home: Personal()),
    ));

    await tester.tap(find.text('Add Measurement'));
    await tester.pumpAndSettle();
    expect(find.text('Measurement date'), findsOneWidget);
    final chest = find.widgetWithText(TextFormField, 'Chest');
    await tester.ensureVisible(chest);
    expect(tester.widget<TextFormField>(chest).initialValue, isEmpty);
    expect(find.text('Previous: 94.00 cm'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Progress charts'));
    await tester.pumpAndSettle();
    final chart = find.byType(LineChart);
    expect(
        tester.widget<LineChart>(chart).data.lineBarsData.single.spots.length,
        2);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Both upper arms').hitTestable());
    await tester.pumpAndSettle();
    final bars = tester.widget<LineChart>(chart).data.lineBarsData;
    expect(bars.map((bar) => bar.spots.single.y), [31, 32]);
    await tester.tap(find.text('All time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last month').last);
    await tester.pumpAndSettle();
    expect(chart, findsNothing);
    expect(find.text('No recorded values in this date range.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('upgrades v15 and persists shared measurements across a reopen',
      () async {
    final folder = await Directory.systemTemp.createTemp('xtrack-measurements');
    final path = '${folder.path}/measurements.sqlite';
    Future<Database> open(int version) => databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(
            version: version,
            onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
            onCreate: (db, version) => Store.migrate(db, 0, version),
            onUpgrade: Store.migrate,
          ),
        );
    var db = await open(15);
    addTearDown(() async {
      if (db.isOpen) await db.close();
      await folder.delete(recursive: true);
    });
    await db.insert('settings', {'key': 'height', 'value': '171'});
    await db
        .insert('measurements', {'id': 5, 'day': '2024-12-13', 'weight': 7350});
    await db.insert('body_measurements', {
      'id': 9,
      'day': '2024-12-13',
      'chest': 92,
      'shoulder': 43,
    });
    await db.close();

    db = await open(schemaVersion);
    var store = _TestStore()..db = db;
    await store.refresh();
    expect(store.latestBodyHeight, 171);
    expect(store.bodySessions.single.values,
        {'weight': 73.5, 'chest': 92, 'shoulder': 43});
    expect(store.rows('body_measurements').single['id'], 9);

    await store.addBodyField('Ankle');
    await store.saveBodySession(const MeasurementSession(
      '2024-12-20',
      {'height': 172, 'waist': 81, 'left_forearm': 28, 'custom_1': 21},
      'After workout',
    ));
    await store.setBodyFieldEnabled('left_forearm', false);
    expect(store.bodyFieldEnabled('left_forearm'), isFalse);
    expect(store.bodySessions.first.values['left_forearm'], 28);
    expect(store.rows('body_measurements').last['chest'], isNull);

    await expectLater(
      store.saveBodySession(
        const MeasurementSession('2024-12-13', {'waist': 80}, ''),
        originalDay: '2024-12-20',
      ),
      throwsStateError,
    );
    await store.saveBodySession(
      const MeasurementSession(
        '2024-12-21',
        {'height': 172, 'waist': 80, 'weight': 72.25, 'custom_1': 21},
        'Corrected date',
      ),
      originalDay: '2024-12-20',
    );
    await store.saveBodySchedule(30, 745, true);
    expect(store.reminderRefreshes, 3);
    expect(store.latestBodyHeight, 172);

    await db.close();
    db = await open(schemaVersion);
    store = _TestStore()..db = db;
    await store.refresh();
    expect(store.bodySessions.map((session) => session.day),
        ['2024-12-21', '2024-12-13']);
    expect(store.bodySessions.first.notes, 'Corrected date');
    expect(store.bodySessions.first.values['custom_1'], 21);
    expect(
        store.rows('measurements').any((row) => row['weight'] == 7225), isTrue);
    expect(store.pref('body_notify', '0'), '1');
    expect(store.pref('body_interval', ''), '30');
    expect(store.pref('body_minute', ''), '745');
    await store.deleteBodySession('2024-12-21');
    expect(store.reminderRefreshes, 1);
    expect(store.latestBodyHeight, 171);
    expect(store.rows('measurements').single['id'], 5);
    expect(store.rows('body_measurements').single['id'], 9);
  });

  test('filters actual points and calculates reminder dates across months', () {
    const sessions = [
      MeasurementSession('2025-01-13', {'right_calf': 37}, ''),
      MeasurementSession('2024-12-31', {'left_calf': 38, 'right_calf': 37}, ''),
      MeasurementSession('2024-12-13', {'left_calf': 39}, ''),
    ];
    expect(measurementSeries(sessions, 'left_calf', from: '2024-12-31'),
        [('2024-12-31', 38.0)]);
    expect(measurementSeries(sessions, 'right_calf', through: '2024-12-31'),
        [('2024-12-31', 37.0)]);
    expect(
        measurementMonthsAgo(DateTime(2025, 3, 31), 1), DateTime(2025, 2, 28));
    expect(nextMeasurementDay('2025-01-13', 14), DateTime(2025, 1, 27));
    final due = nextMeasurementDay('2024-12-31', 14)!;
    expect(due, DateTime(2025, 1, 14));
    expect(measurementReminderDay(due, 14, 540, DateTime(2025, 1, 14, 8)), due);
    expect(measurementReminderDay(due, 14, 540, DateTime(2025, 1, 14, 9)),
        DateTime(2025, 1, 28));
    expect(nextMeasurementDay(null, 14), isNull);
  });

  test(
      'refresh replaces the Android measurement alarm and disabling cancels it',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    FlutterSecureStorage.setMockInitialValues({});
    zones.initializeTimeZones();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const notifications =
        MethodChannel('dexterous.com/flutter/local_notifications');
    const device = MethodChannel('xtrack/device');
    final pending = <int, Map<Object?, Object?>>{};
    messenger.setMockMethodCallHandler(device, (_) async => 'UTC');
    messenger.setMockMethodCallHandler(notifications, (call) async {
      switch (call.method) {
        case 'cancelAll':
          pending.clear();
        case 'areNotificationsEnabled':
          return true;
        case 'zonedSchedule':
          final details = call.arguments as Map<Object?, Object?>;
          pending[details['id'] as int] = details;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(device, null);
      messenger.setMockMethodCallHandler(notifications, null);
      debugDefaultTargetPlatformOverride = null;
    });

    final now = DateTime.now().toUtc();
    final data = <String, List<RowData>>{
      'settings': [
        {'key': 'body_notify', 'value': '1'},
        {'key': 'body_interval', 'value': '14'},
        {'key': 'body_minute', 'value': '540'},
      ],
      'body_measurements': [
        {'day': dayKey(now), 'chest': 91},
      ],
    };
    final alarms = Alarms();
    await alarms.sync(data, false);
    final id = pending.keys.single;
    expect(
        pending[id]!['scheduledDateTime'], startsWith(dayKey(shift(now, 14))));
    data['settings']![1]['value'] = '7';
    await alarms.sync(data, false);
    expect(pending.keys, [id]);
    expect(
        pending[id]!['scheduledDateTime'], startsWith(dayKey(shift(now, 7))));
    data['settings']!.first['value'] = '0';
    await alarms.sync(data, false);
    expect(pending, isEmpty);
  });
}
