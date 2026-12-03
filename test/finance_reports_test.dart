import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/main.dart';

class _PrivacyTestStore extends Store {
  @override
  Future<void> setting(String key, String value) async {
    data = {...data, 'settings': [
      ...rows('settings').where((row) => row['key'] != key),
      {'key': key, 'value': value},
    ]};
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Database db;
  late Store store;
  final date = DateTime(2025, 5, 21);
  final day = dayKey(date);

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(
            version: schemaVersion,
            onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
            onCreate: (db, v) => Store.migrate(db, 0, v)));
    store = Store()..db = db;
    await store.refresh();
    await store.change('accounts', 1, {'opening': 800000});
  });
  tearDown(() async {
    store.dispose();
    await db.close();
  });

  int getCategory(String name) =>
      store.rows('categories').firstWhere((r) => r['name'] == name)['id'];
  Future<int> account(String name, String type, int amount,
      {String currency = 'LKR'}) async {
    await store.saveFinanceAccount({
      'name': name,
      'type': type,
      'opening': amount,
      'currency': currency,
      'created': '2025-05-01',
      'icon': 'Bank',
      'color': 'Green'
    });
    return store.rows('accounts').last['id'];
  }

  test('calendar presets use inclusive dates and comparable previous periods',
      () {
    final thisWeek = FinancePeriod.preset('This Week', date);
    expect(dayKey(thisWeek.start), '2025-05-19');
    expect(dayKey(thisWeek.previous.start), '2025-05-12');
    expect(thisWeek.previous.days, thisWeek.days);
    expect(
        dayKey(FinancePeriod.preset('This Week', date,
                firstWeekday: DateTime.sunday)
            .start),
        '2025-05-18');
    expect(FinancePeriod.preset('Today', date).contains(day), isTrue);
    expect(FinancePeriod.preset('Today', date).contains('2025-05-22'), isFalse);
    expect(
        FinancePeriod.preset('Yesterday', date).contains('2025-05-20'), isTrue);
    expect(FinancePeriod.preset('Last Week', date).days, 7);
    expect(dayKey(FinancePeriod.preset('Last Month', date).previous.start),
        '2025-03-01');
    expect(dayKey(FinancePeriod.preset('Last 3 Months', date).start),
        '2025-03-01');
    expect(dayKey(FinancePeriod.preset('Last 6 Months', date).start),
        '2024-12-01');
    expect(dayKey(FinancePeriod.preset('This Year', date).start), '2025-01-01');
    expect(dayKey(FinancePeriod.preset('Last Year', date).end), '2025-01-01');
    expect(
        dayKey(FinancePeriod.preset('This Month', DateTime(2024, 3, 31))
            .previous
            .end),
        '2024-03-01');
  });

  test(
      'tag reports deduplicate, split categories and refunds use allocations and fees retain source account',
      () async {
    final bank = await account('Bank', 'Bank account', 1000000);
    final usd = await account('US account', 'Bank account', 0, currency: 'USD');
    final food = getCategory('Food'),
        transport = getCategory('Transport'),
        salary = getCategory('Salary');
    final groceries = store
        .rows('finance_subcategories')
        .firstWhere((r) => r['name'] == 'Groceries')['id'];
    await store.saveFinance({
      'kind': 'Income',
      'account': bank,
      'category': salary,
      'amount': 100000,
      'day': day,
      'minute': 360,
      'tags': '["Personal","Business"]'
    });
    await store.saveFinance({
      'kind': 'Income',
      'account': usd,
      'category': salary,
      'amount': 90000,
      'day': day
    });
    await store.saveFinance({
      'kind': 'Withdrawal',
      'account': bank,
      'destination': 1,
      'amount': 50000,
      'fee': 1000,
      'day': day,
      'minute': 850
    });
    await store.saveFinance({
      'kind': 'Expense',
      'account': 1,
      'category': food,
      'amount': 50000,
      'day': day,
      'minute': 360,
      'tags': '["Personal","Business"]',
      'description': '=SUM(100,2)',
      'splits': jsonEncode([
        {'category': food, 'subcategory': groceries, 'amount': 30000},
        {'category': transport, 'amount': 20000}
      ])
    });
    final original = store.rows('transactions').last['id'];
    await store.saveFinance({
      'kind': 'Refund',
      'account': 1,
      'amount': 5000,
      'refundOf': original,
      'day': day,
      'minute': 410,
      'tags': '["Business"]'
    });
    final period = FinancePeriod.preset('Today', date);
    final tagged = FinanceReport(
        store,
        FinanceFilter(
            period: period, currency: 'LKR', tags: {'personal', 'business'}));
    expect(tagged.records, hasLength(3));
    expect(tagged.summary.income, 100000);
    expect(tagged.summary.expenses, 45000);
    expect(tagged.summary.savingsRate, 55);
    final scoped = FinanceReport(
        store,
        FinanceFilter(
            period: period,
            currency: 'LKR',
            category: food,
            subcategory: groceries));
    expect(scoped.summary.expenses, 25000);
    expect(scoped.highestSpendingDay?.day, day);
    final cash =
        FinanceReport(store, FinanceFilter(period: period, account: 1));
    expect(cash.summary.expenses, 45000);
    expect(cash.accountMovements['Transfers received'], 50000);
    expect(cash.accountMovements['All inflows'], 55000);
    final banks =
        FinanceReport(store, FinanceFilter(period: period, account: bank));
    expect(banks.summary.expenses, 1000);
    expect(banks.accountMovements['All outflows'], 51000);
    expect(banks.cashPoints(period)[14].expenses, 1000);
    expect(banks.cashPoints(period)[6].income, 100000);
    expect(
        store.accountBalanceTrend(store.rows('accounts').first,
            FinancePeriod(DateTime(2024), DateTime(2025))),
        isEmpty);
    final csv = const CsvToListConverter(shouldParseNumbers: false)
        .convert(utf8.decode(financeCsv(store, tagged)));
    expect(
        csv.first,
        containsAll([
          'Transaction ID',
          'Subcategory',
          'Destination account',
          'Tags',
          'Fee'
        ]));
    expect(csv.where((r) => r.contains('LKR')), hasLength(3));
    expect(csv.any((r) => r.contains("'=SUM(100,2)")), isTrue);
    final pdf = await financePdf(store, tagged,
        {'Cash flow', 'Category breakdown', 'Account balances', 'Net worth'});
    expect(ascii.decode(pdf.take(4).toList()), '%PDF');
    await store.setting('hidden', '1');
    expect(() => financeCsv(store, tagged), throwsStateError);
    await expectLater(
        financePdf(store, tagged, {'Cash flow'}), throwsStateError);
  });

  test(
      'calendar separates scheduled events and recorded facts; snapshots are observed',
      () async {
    final bank = await account('Bank', 'Bank account', 200000);
    await store.savePaymentRule({
      'name': 'Power',
      'kind': 'Expense',
      'category': getCategory('Bills'),
      'account': bank,
      'frequency': 'Monthly',
      'intervalDays': 1,
      'next': '2025-05-31',
      'reminderDays': 1,
      'amount': 4000
    });
    await store.saveFinance({
      'kind': 'Expense',
      'category': getCategory('Food'),
      'account': bank,
      'amount': 20000,
      'day': day
    });
    final calendar = store
        .financialCalendar(FinancePeriod(DateTime(2025, 5), DateTime(2025, 7)));
    expect(calendar.where((r) => r.source == 'Recorded'), hasLength(1));
    expect(calendar.where((r) => r.source == 'Scheduled').map((r) => r.day),
        ['2025-05-31', '2025-06-30']);
    expect(store.rows('transactions'), hasLength(1));
    expect(
        store.financeSnapshots(
            'LKR', FinancePeriod(DateTime(2025, 5), DateTime(2025, 7))),
        isEmpty);
    final current = store
        .financeSnapshots('LKR', FinancePeriod.preset('Today', DateTime.now()))
        .single;
    expect(current['assets'], 980000);
    await store.setting('finance_budget_start', '15');
    expect(dayKey(store.budgetCycle(DateTime(2025, 12)).start), '2025-12-15');
    expect(dayKey(store.budgetCycle(DateTime(2025, 12)).end), '2026-01-15');
  });

  test(
      'encrypted backup round-trips receipt references and rejects invalid data atomically',
      () async {
    await store.saveFinance({
      'kind': 'Expense',
      'account': 1,
      'category': getCategory('Food'),
      'amount': 1000,
      'day': day,
      'receipt': '/managed/purchase.jpg',
      'tags': '["Food"]'
    });
    final image = Uint8List.fromList([8, 5, 3, 2]);
    final payload = (await store.createFinanceBackup((path) async {
      expect(path, '/managed/purchase.jpg');
      return image;
    }))
        .backup;
    final restored = <String>[];
    Future<String> write(Uint8List bytes) async {
      expect(bytes, image);
      final path = '/managed/staged-${restored.length}.jpg';
      restored.add(path);
      return path;
    }

    final discarded = <String>[];
    await store.restoreFinanceBackup(payload, write, (path) async {
      discarded.add(path);
    });
    expect(store.rows('transactions').single['receipt'], restored.single);
    expect(financeTags(store.rows('transactions').single), ['Food']);
    final invalid = jsonDecode(jsonEncode(payload)) as Map;
    invalid['data']['transactions'][0]['account'] = 1234567;
    await expectLater(
        store.restoreFinanceBackup(invalid, write, (path) async {
          discarded.add(path);
        }),
        throwsA(anything));
    expect(store.rows('transactions').single['receipt'], restored.first);
    expect(discarded, [restored.last]);
    final legacy = jsonDecode(jsonEncode(payload)) as Map
      ..['version'] = 20
      ..remove('receipts');
    legacy['data'].remove('finance_snapshots');
    await store.restoreFinanceBackup(
        legacy,
        (_) => throw StateError('Legacy backups have no staged images'),
        (_) async {});
    expect(
        store.rows('transactions').single['receipt'], '/managed/purchase.jpg');
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  testWidgets(
      'reports hide numbers and charts, then reveal them on a compact screen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      await store.saveFinance({
        'kind': 'Expense',
        'account': 1,
        'category': getCategory('Food'),
        'amount': 72635,
        'day': today
      });
      await store.setting('hidden', '1');
    });
    final notifier = _PrivacyTestStore()
      ..db = db
      ..data = store.data
      ..ledger = store.ledger;
    await tester.pumpWidget(ProviderScope(overrides: [
      storeProvider.overrideWith((_) => notifier)
    ], child: MaterialApp(theme: ThemeData.dark(), home: const ReportsPage())));
    await tester.pumpAndSettle();
    expect(
        find.text('Financial amounts and charts are hidden.'), findsOneWidget);
    expect(find.textContaining('726.35'), findsNothing);
    await tester.tap(find.byTooltip('Reveal financial amounts'));
    await tester.pumpAndSettle();
    expect(find.text('Financial amounts and charts are hidden.'), findsNothing);
    expect(find.text('LKR 726.35'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
