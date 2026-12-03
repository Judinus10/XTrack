import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/main.dart';

class _FinanceUiStore extends Store {
  final submitted = <RowData>[];

  @override
  Future<void> saveFinance(RowData input, {int? id, int? actualBalance}) async {
    submitted.add(input);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Store store;
  late Database db;

  Future<Database> open(String path, int version) =>
      databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
            version: version,
            onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
            onCreate: (db, version) => Store.migrate(db, 0, version),
            onUpgrade: Store.migrate,
          ));

  RowData account(int id) =>
      store.rows('accounts').singleWhere((r) => r['id'] == id);
  int balance(int id) => store.balance(account(id));
  int category(String name) =>
      store.rows('categories').firstWhere((r) => r['name'] == name)['id'];
  DateTime getYesterday() => shift(DateTime.now(), -1);
  RowData transaction(String kind, int source, int amount) => {
        'kind': kind,
        'account': source,
        'amount': amount,
        'day': dayKey(getYesterday()),
        'minute': 550,
        'description': kind,
      };
  Future<int> create(String name, String type, int opening) async {
    await store.save('accounts', {
      'name': name,
      'type': type,
      'opening': opening,
      'icon': 'Wallet',
      'color': 'Green'
    });
    return store.rows('accounts').singleWhere((r) => r['name'] == name)['id'];
  }

  setUp(() async {
    db = await open(inMemoryDatabasePath, schemaVersion);
    store = Store()..db = db;
    await store.refresh();
  });
  tearDown(() async {
    store.dispose();
    await db.close();
  });

  test('cash movements, fees, transfer edit, undo and retry stay atomic',
      () async {
    final cash = 1;
    await store.change('accounts', cash, {'opening': 500000});
    final bank = await create('Bank', 'Bank account', 10000000);
    final savings = await create('Savings', 'Savings account', 0);
    final withdrawal = {
      ...transaction('Withdrawal', bank, 1000000),
      'destination': cash,
      'fee': 10000,
      'requestId': 'withdrawal'
    };
    await Future.wait(
        [store.saveFinance(withdrawal), store.saveFinance(withdrawal)]);
    expect(store.rows('transactions'), hasLength(1));
    expect(balance(bank), 8990000);
    expect(balance(cash), 1500000);
    expect(store.financeTotals().available, 10490000);
    expect(financeTotal(store.rows('transactions'), 'Expense'), 10000);
    expect(
        store.spendingByCategory(
            store.rows('transactions'))[category('Financial')],
        10000);
    final id = store.rows('transactions').single['id'] as int;
    await expectLater(
        store.saveFinance({...withdrawal, 'destination': bank}, id: id),
        throwsStateError);
    await expectLater(
        store.saveFinance({...withdrawal, 'amount': 10000001}, id: id),
        throwsStateError);
    expect(balance(bank), 8990000);
    expect(balance(cash), 1500000);
    await store
        .saveFinance({...withdrawal, 'amount': 500000, 'fee': 5000}, id: id);
    expect(balance(bank), 9495000);
    expect(balance(cash), 1000000);
    await store.remove('transactions', id);
    expect(balance(bank), 10000000);
    expect(balance(cash), 500000);
    expect(financeTotal(store.rows('transactions'), 'Expense'), 0);
    await store.recover(store.rows('deleted_records').single);
    expect(balance(bank), 9495000);
    await store.saveFinance(
        {...transaction('Deposit', cash, 200000), 'destination': bank});
    expect(balance(cash), 800000);
    expect(balance(bank), 9695000);
    await store.saveFinance({
      ...transaction('Savings transfer', bank, 25000),
      'destination': savings
    });
    expect(balance(savings), 25000);
    expect(store.financeTotals().assets, 10495000);
    expect(financeTotal(store.rows('transactions'), 'Income'), 0);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
      'ordinary entries, split allocations, partial refunds and reconciliation',
      () async {
    final cash = 1;
    final food = category('Food'), transport = category('Transport');
    await store.saveFinance({
      ...transaction('Income', cash, 1000000),
      'category': category('Salary')
    });
    expect(balance(cash), 1000000);
    final splits = [
      {'category': food, 'amount': 300000},
      {'category': transport, 'amount': 200000}
    ];
    final expense = {
      ...transaction('Expense', cash, 500000),
      'category': food,
      'splits': jsonEncode(splits),
      'tags': '[" Personal ","Gym","personal"]'
    };
    await expectLater(
        store.saveFinance({...expense, 'amount': 400000}), throwsStateError);
    await store.saveFinance(expense);
    expect(balance(cash), 500000);
    final purchase = store.rows('transactions').last;
    expect(financeTags(purchase), ['Personal', 'Gym']);
    expect(store.spendingByCategory([purchase]),
        {food: 300000, transport: 200000});
    final refund = {
      ...transaction('Refund', cash, 100000),
      'refundOf': purchase['id'],
      'day': today
    };
    await store.saveFinance(refund);
    await store.saveFinance({...refund, 'amount': 250000});
    await expectLater(
        store.saveFinance({...refund, 'amount': 150001}), throwsStateError);
    await expectLater(
        store.remove('transactions', purchase['id']), throwsStateError);
    await expectLater(
        store.saveFinance({...expense, 'amount': 300000}, id: purchase['id']),
        throwsStateError);
    expect(balance(cash), 850000);
    final transactions = store.rows('transactions');
    expect(financeTotal(transactions, 'Income'), 1000000);
    expect(financeTotal(transactions, 'Expense'), 150000);
    expect(
        store.spendingByCategory(transactions), {food: 0, transport: 150000});
    expect(
        store.spendingByCategory(transactions.where((r) => r['day'] == today)),
        {food: -300000, transport: -50000});
    await store.saveFinance({
      ...transaction('Balance adjustment', cash, 0),
      'day': today,
      'minute': 600,
      'reason': 'Counted cash'
    }, actualBalance: 835000);
    expect(balance(cash), 835000);
    expect(financeKind(store.rows('transactions').last), 'Balance adjustment');
    expect(financeTotal(store.rows('transactions'), 'Expense'), 150000);
    await store.change('accounts', cash, {'archived': 1});
    expect(store.financeTotals().available, 0);
    expect(store.financeTotals().assets, 835000);
    expect(store.rows('transactions'), hasLength(5));
  });

  test('locked accounts and liabilities stay outside available cash', () async {
    await store.change('accounts', 1, {'opening': 100000});
    final fixed = await create('FD', 'Fixed deposit', 700000);
    await create('Credit card', 'Credit card', -25000);
    final savings = await create('Savings', 'Savings account', 50000);
    await store.change('accounts', savings, {'available': 0});
    await store.saveFinance({
      ...transaction('Fixed deposit placement', 1, 20000),
      'destination': fixed
    });
    expect(store.financeTotals(), (
      available: 80000,
      assets: 850000,
      liabilities: 25000,
      netWorth: 825000
    ));
  });

  testWidgets('compact finance screen previews a withdrawal and submits once',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bank = await tester
        .runAsync(() => create('City Bank', 'Bank account', 10000000));
    final uiStore = _FinanceUiStore()
      ..data = {
        ...store.data,
        'accounts': [
          {...account(1), 'opening': 500000},
          account(bank!),
        ],
        'settings': [
          {'key': 'theme', 'value': 'dark'}
        ],
      };
    await tester.pumpWidget(ProviderScope(
      overrides: [storeProvider.overrideWith((_) => uiStore)],
      child: MaterialApp(
          theme: ThemeData.dark(), home: const Scaffold(body: Finance())),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Withdraw Money'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount (LKR)'), '10000');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'ATM fee (optional)'), '100');
    await tester.pumpAndSettle();
    expect(find.textContaining('LKR 89,900.00'), findsOneWidget);
    final afterDeposit = find.textContaining('LKR 15,000.00');
    if (afterDeposit.evaluate().isEmpty) {
      await tester.scrollUntilVisible(afterDeposit, 100,
          scrollable: find.byType(Scrollable).first);
    }
    expect(afterDeposit, findsOneWidget);
    final button = find.text('Confirm Withdrawal');
    await tester.tap(button);
    await tester.tap(button, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(uiStore.submitted, hasLength(1));
    expect(uiStore.submitted.single, containsPair('fee', 10000));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('v18 records and ledger survive upgrade and reopening', () async {
    final dir = await Directory.systemTemp.createTemp('xtrack-finance-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/finance.db';
    final legacy = await open(path, 18);
    final accountId = await legacy.insert('accounts', {
      'id': 42,
      'name': 'Existing FD',
      'type': 'Fixed deposit',
      'opening': 250000,
      'icon': 'Bank',
      'color': 'Green',
      'maturity': '2030-01-01',
    });
    await legacy.insert('transactions', {
      'id': 71,
      'kind': 'Transfer',
      'account': 1,
      'destination': accountId,
      'amount': 20000,
      'day': today,
      'description': 'Legacy movement',
    });
    final original = await legacy.query('ledger_entries');
    final categories = await legacy.query('categories');
    await legacy.close();
    final upgraded = await open(path, schemaVersion);
    expect(await upgraded.query('ledger_entries'), original);
    final row = (await upgraded.query('transactions')).single;
    expect(row['id'], 71);
    expect(row['destination'], 42);
    expect(row['fee'], 0);
    for (final legacyCategory in categories) {
      expect(
          (await upgraded.query('categories',
                  where: 'id=?', whereArgs: [legacyCategory['id']]))
              .single,
          containsPair('name', legacyCategory['name']));
    }
    final bank = (await upgraded.query('accounts', where: 'id=42')).single;
    expect(bank['opening'], 250000);
    expect(bank['maturity'], '2030-01-01');
    final count = (await upgraded.query('categories')).length;
    await Store.repair(upgraded);
    expect((await upgraded.query('categories')).length, count);
    await upgraded.close();
    final reopened = await open(path, schemaVersion);
    try {
      final restored = Store()..db = reopened;
      await restored.refresh();
      expect(
          restored.balance(
              restored.rows('accounts').singleWhere((r) => r['id'] == 42)),
          270000);
      expect(await reopened.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      restored.dispose();
    } finally {
      await reopened.close();
    }
  });
}
