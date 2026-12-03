import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Database db;
  late Store s;
  final day = dayKey(shift(DateTime.now(), -2));
  final end = dayKey(shift(DateTime.now(), 10));

  Future<Database> open(String path, int version) =>
      databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
              version: version,
              onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
              onCreate: (db, version) => Store.migrate(db, 0, version),
              onUpgrade: Store.migrate,
              onOpen: (db) async {
                if (version == schemaVersion) await Store.repair(db);
              }));

  setUp(() async {
    db = await open(inMemoryDatabasePath, schemaVersion);
    s = Store()..db = db;
    await s.refresh();
    await s.change('accounts', 1, {'opening': 1000000});
  });
  tearDown(() async {
    s.dispose();
    await db.close();
  });

  RowData account(int id) =>
      s.rows('accounts').singleWhere((r) => r['id'] == id);
  int balance(int id) => s.balance(account(id));
  int category(String name) =>
      s.rows('categories').firstWhere((r) => r['name'] == name)['id'];
  Future<int> addAccount(String name, String type, [int opening = 0]) async {
    await s.saveFinanceAccount({
      'name': name,
      'type': type,
      'opening': opening,
      'icon': 'Wallet',
      'color': 'Green'
    });
    return s.rows('accounts').singleWhere((r) => r['name'] == name)['id'];
  }

  test(
      'budgets allocate splits, refund offsets and transfer fees by subcategory',
      () async {
    final bank = await addAccount('Bank', 'Bank account', 300000);
    final food = category('Food'), transit = category('Transport');
    final groceries = s
        .rows('finance_subcategories')
        .singleWhere((r) => r['name'] == 'Groceries')['id'];
    final financial = category('Financial');
    final atm = s
        .rows('finance_subcategories')
        .singleWhere((r) => r['name'] == 'ATM fees')['id'];
    await s.saveFinance({
      'kind': 'Expense',
      'account': 1,
      'day': day,
      'amount': 12000,
      'category': food,
      'splits': jsonEncode([
        {'category': food, 'subcategory': groceries, 'amount': 9000},
        {'category': transit, 'amount': 3000},
      ])
    });
    final original = s.rows('transactions').single['id'];
    await s.saveFinance({
      'kind': 'Refund',
      'account': 1,
      'day': day,
      'amount': 2000,
      'refundOf': original
    });
    await s.saveFinance({
      'kind': 'Withdrawal',
      'account': bank,
      'destination': 1,
      'day': day,
      'amount': 25000,
      'fee': 500
    });
    Future<void> budget(String title, int? parent, int? child) => s.saveBudget({
          'title': title,
          'startDay': day,
          'endDay': end,
          'period': 'Custom',
          'amount': 10000,
          'categoryId': parent,
          'subcategory': child
        });
    await budget('All', null, null);
    await budget('Food', food, null);
    await budget('Groceries', food, groceries);
    await budget('ATM fees', financial, atm);
    final spending = {
      for (final r in s.rows('budgets')) r['title']: s.budgetUsage(r).spent
    };
    expect(spending,
        {'All': 10500, 'Food': 7000, 'Groceries': 7000, 'ATM fees': 500});
    expect(crossedBudgetThresholds(10500, 10000, 7), [75, 90, 100]);
    expect(crossedBudgetThresholds(9000, 10000, 2), [90]);
    await expectLater(budget('Duplicate', food, groceries), throwsStateError);
  });

  test(
      'budget warnings are shown once per threshold and persist across store instances',
      () async {
    final previousPlatform = defaultTargetPlatform;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    FlutterSecureStorage.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const notifications =
        MethodChannel('dexterous.com/flutter/local_notifications');
    const device = MethodChannel('xtrack/device');
    final delivered = <String>[];
    messenger.setMockMethodCallHandler(device, (_) async => 'UTC');
    messenger.setMockMethodCallHandler(notifications, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'pendingNotificationRequests':
          return <Object>[];
        case 'areNotificationsEnabled':
          return true;
        case 'show':
          delivered.add((call.arguments as Map)['body'] as String);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(device, null);
      messenger.setMockMethodCallHandler(notifications, null);
      debugDefaultTargetPlatformOverride = previousPlatform;
    });
    await s.alarms.init();
    await s.saveBudget({
      'title': 'Threshold test',
      'startDay': day,
      'endDay': end,
      'period': 'Custom',
      'amount': 10000
    });
    await s.setting('notifications', '1');
    Future<void> spend(int amount) => s.saveFinance({
          'kind': 'Expense',
          'account': 1,
          'day': today,
          'amount': amount,
          'category': category('Food'),
        });
    await spend(7600);
    await s.sync();
    expect(delivered, ['Spending reached 75% of the current budget.']);
    final restarted = Store()..db = db;
    await restarted.refresh();
    await restarted.sync();
    restarted.dispose();
    expect(delivered, hasLength(1));
    await spend(2500);
    expect(delivered, [
      'Spending reached 75% of the current budget.',
      'Spending reached 90% of the current budget.',
      'Spending reached 100% of the current budget.'
    ]);
    await s.setting('finance_notify_budget', '0');
    expect(s.pref('finance_notify_budget', '1'), '0');
  });

  test(
      'recurring confirmations preserve anchors, link once, and never auto-post',
      () async {
    await s.savePaymentRule({
      'name': 'Electricity',
      'account': 1,
      'category': category('Bills'),
      'frequency': 'Monthly',
      'intervalDays': 1,
      'next': '2024-01-31',
      'amount': 5000,
      'kind': 'Expense',
      'subscription': 1,
      'reminderDays': 1
    });
    final rule = s.rows('recurring').single['id'] as int;
    expect(s.rows('occurrences'), isEmpty);
    expect(balance(1), 1000000);
    await Future.wait([
      s.resolvePayment(rule, '2024-01-31', amount: 5900, day: day),
      s.resolvePayment(rule, '2024-01-31', amount: 5900, day: day),
    ]);
    expect(s.rows('transactions'), hasLength(1));
    expect(balance(1), 994100);
    expect(s.rows('recurring').single['next'], '2024-02-29');
    await s.resolvePayment(rule, '2024-02-29', skip: true);
    expect(s.rows('recurring').single['next'], '2024-03-31');
    expect(s.rows('occurrences').last['status'], 'Skipped');
    await s.saveFinance({
      'kind': 'Expense',
      'account': 1,
      'day': day,
      'amount': 1000,
      'category': category('Bills')
    });
    await s.resolvePayment(rule, '2024-03-31',
        linkedTransaction: s.rows('transactions').last['id']);
    expect(s.rows('transactions'), hasLength(2));
    await s.change('recurring', rule, {'cancelled': 1, 'paused': 1});
    expect(s.paymentHistory(rule), hasLength(3));
    expect(s.rows('transactions'), hasLength(2));
    expect(nextPaymentDate(DateTime(2025, 11, 30), 'Quarterly', 30, 1),
        DateTime(2026, 2, 28));
  });

  test(
      'allocations reserve cash, transfers conserve assets and edits are atomic',
      () async {
    final savings = await addAccount('Savings', 'Savings account');
    Future<void> goal(String name, int initial) => s.saveSavingsGoal({
          'name': name,
          'target': 1000000,
          'baseline': initial,
          'essential': 50000,
          'savingsAccount': savings,
          'day': end,
          'emergency': 1,
          'icon': 'Flag',
          'color': 'Green'
        });
    await goal('Emergency', 0);
    final id = s.rows('goals').single['id'] as int;
    await s.saveSavingsContribution(id, 400000, day, '', 'save1',
        otherAccount: 1);
    expect(balance(1), 600000);
    expect(balance(savings), 400000);
    expect(s.financeTotals().assets, 1000000);
    await expectLater(goal('Duplicate allocation', 1), throwsStateError);
    final contribution = s.rows('savings_contributions').single;
    await s.saveSavingsContribution(id, 350000, day, 'corrected', 'edit',
        otherAccount: 1, id: contribution['id']);
    expect(balance(savings), 350000);
    await s.saveSavingsContribution(id, -50000, day, 'Withdraw', 'save2',
        otherAccount: 1);
    expect(balance(savings), 300000);
    expect(s.rows('goals').single['current'], 300000);
    await expectLater(
        s.saveFinance({
          'kind': 'Expense',
          'account': savings,
          'category': category('Food'),
          'day': day,
          'amount': 1
        }),
        throwsStateError);
    expect(s.financeTotals().assets, 1000000);
    expect(
        savingsForecast([
          {'day': '2024-01-01', 'amount': 300},
          {'day': '2024-02-01', 'amount': 300}
        ], 600, DateTime(2024, 2, 1)),
        DateTime(2024, 3, 3));
  });

  test(
      'fixed deposit placement, net payout and interest are classified independently',
      () async {
    final bank = await addAccount('Bank', 'Bank account', 400000);
    await s.createDeposit({
      'name': 'Fixed',
      'bank': 'Bank',
      'currency': 'LKR',
      'icon': 'Bank',
      'color': 'Green',
      'started': day,
      'maturity': end
    }, 300000, 'place', funding: bank, fee: 1000);
    final deposit = s.rows('accounts').last['id'] as int;
    expect(balance(bank), 99000);
    expect(balance(deposit), 300000);
    expect(s.financeTotals().available, 1099000);
    expect(financeTotal(s.rows('transactions'), 'Expense'), 1000);
    await s.settleDeposit(deposit, 'Payout',
        day: day,
        bank: bank,
        interest: 20000,
        tax: 1000,
        fee: 1000,
        token: 'payout');
    await s.settleDeposit(deposit, 'Payout',
        day: day,
        bank: bank,
        interest: 20000,
        tax: 1000,
        fee: 1000,
        token: 'payout');
    expect(balance(bank), 417000);
    expect(balance(deposit), 0);
    expect(financeTotal(s.rows('transactions'), 'Income'), 20000);
    expect(financeTotal(s.rows('transactions'), 'Expense'), 3000);
    expect(s.rows('deposit_events'), hasLength(2));
    expect(account(deposit)['fdStatus'], 'Closed');
    expect(
        estimatedDepositInterest(100000, 1000, DateTime(2025), DateTime(2026),
            'Simple', 'At maturity'),
        10000);
    expect(
        estimatedDepositInterest(100000, 1200, DateTime(2025), DateTime(2026),
            'Compound', 'Monthly'),
        12683);
  });

  test(
      'loan cash movements balance liabilities and receivables; card payment is a transfer',
      () async {
    Future<void> loan(String kind, String name, int existing) =>
        s.saveObligation({
          'name': name,
          'account': 1,
          'kind': kind,
          'principal': 200000,
          'day': day,
          'due': end,
          'existing': existing,
          'requestId': name
        });
    await loan('Debt', 'Borrowed', 0);
    expect(balance(1), 1200000);
    expect(s.financeTotals().netWorth, 1000000);
    final borrowed = s.rows('loans').single['id'] as int;
    await s.recordObligationPayment(
        borrowed, 1, day, 50000, 1000, 500, 'repay');
    await s.recordObligationPayment(
        borrowed, 1, day, 50000, 1000, 500, 'repay');
    expect(s.outstanding(s.rows('loans').single), 150000);
    expect(balance(1), 1148500);
    await loan('Lending', 'Lent', 0);
    final lent = s.rows('loans').last['id'] as int;
    await s.recordObligationPayment(lent, 1, day, 90000, 2500, 0, 'received');
    expect(s.outstanding(s.rows('loans').last), 110000);
    expect(s.financeTotals().netWorth, 1001000);
    await loan('Debt', 'Existing debt', 1);
    final cash = balance(1);
    expect(cash, 1041000);
    expect(s.financeTotals().liabilities, 350000);
    final card = await addAccount('Credit card', 'Credit card');
    await s.change('accounts', card, {'creditLimit': 100000});
    await s.saveFinance({
      'kind': 'Expense',
      'account': card,
      'amount': 40000,
      'day': day,
      'category': category('Shopping')
    });
    await s.saveFinance({
      'kind': 'Transfer',
      'account': 1,
      'destination': card,
      'day': day,
      'amount': 20000
    });
    expect(balance(card), -20000);
    expect(financeTotal(s.rows('transactions'), 'Expense'), 41500);
    expect(financeTotal(s.rows('transactions'), 'Income'), 2500);
    expect(s.financeTotals().available, cash - 20000);
  });

  test(
      'v19 balances and IDs survive upgrade; recurring history and settings persist',
      () async {
    final temp = await Directory.systemTemp.createTemp('xtrack-phase2-');
    addTearDown(() => temp.delete(recursive: true));
    final path = '${temp.path}/finance.db';
    var legacy = await open(path, 19);
    final categories = await legacy.query('categories', where: "name='Food'");
    await legacy.insert('budgets',
        {'id': 43, 'month': '2024-01', 'category': 'Food', 'amount': 50000});
    await legacy.insert('recurring', {
      'id': 75,
      'name': 'Legacy bill',
      'kind': 'Expense',
      'amount': 500,
      'account': 1,
      'category': categories.single['id'],
      'next': '2024-02-29',
      'anchor': 31,
      'frequency': 'Monthly'
    });
    await legacy
        .insert('occurrences', {'id': 37, 'rule': 75, 'day': '2024-01-31'});
    await legacy.insert('transactions', {
      'id': 88,
      'kind': 'Expense',
      'amount': 500,
      'account': 1,
      'category': categories.single['id'],
      'day': '2024-01-31'
    });
    final history = await legacy.query('ledger_entries');
    await legacy.close();
    legacy = await open(path, schemaVersion);
    final upgraded = Store()..db = legacy;
    await upgraded.refresh();
    expect(upgraded.rows('budgets').single['id'], 43);
    expect(upgraded.rows('occurrences').single, containsPair('status', 'Paid'));
    expect(await legacy.query('ledger_entries'), history);
    await upgraded.setting('finance_notify_subscriptions', '0');
    final reminders = financeReminders(upgraded.data, DateTime(2024, 2, 1));
    expect(reminders.map((r) => r.title),
        containsAll(['Payment due', 'Payment overdue']));
    expect(reminders.map((r) => r.id).toSet(), hasLength(reminders.length));
    upgraded.dispose();
    await legacy.close();
    final restarted = await open(path, schemaVersion);
    try {
      expect((await restarted.query('occurrences')).single['id'], 37);
      expect((await restarted.query('transactions')).single['id'], 88);
      expect(
          (await restarted.query('settings',
                  where: "key='finance_notify_subscriptions'"))
              .single['value'],
          '0');
      expect(await restarted.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      await restarted.close();
    }
  });
}
