import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:xtrack/core/metrics.dart';
import 'package:xtrack/core/store.dart';
import 'package:xtrack/core/vault.dart';
import 'package:xtrack/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('encrypted finance ledger, reports, exports, restore and restart',
      (tester) async {
    await tester.runAsync(() async {
      expect(await Vault.device.invokeMethod<String>('applicationId'),
          'lk.xtrack.app.finance_test');
      final path =
          "${await getDatabasesPath()}/finance-integration-${DateTime.now().microsecondsSinceEpoch}.db";
      final key = financeRequestToken();
      Future<Database> connect() => openDatabase(path,
          password: key,
          version: schemaVersion,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
          onCreate: (db, version) => Store.migrate(db, 0, version),
          onUpgrade: Store.migrate,
          onOpen: Store.repair);
      var db = await connect();
      var store = Store()..db = db;
      try {
        await store.refresh();
        expect(await db.rawQuery('PRAGMA cipher_version'), isNotEmpty);
        await store.saveFinanceAccount({
          'name': 'Device bank',
          'type': 'Bank account',
          'opening': 10000000,
          'created': today,
          'icon': 'Bank',
          'color': 'Green'
        });
        final bank = store.rows('accounts').last['id'] as int;
        final cash = store.rows('accounts').first['id'] as int;
        final salary = store
            .rows('categories')
            .firstWhere((r) => r['name'] == 'Salary')['id'];
        final food = store
            .rows('categories')
            .firstWhere((r) => r['name'] == 'Food')['id'];
        await store.saveFinance({
          'kind': 'Income',
          'account': bank,
          'category': salary,
          'amount': 2000000,
          'day': today
        });
        await store.saveFinance({
          'kind': 'Withdrawal',
          'account': bank,
          'destination': cash,
          'amount': 1000000,
          'day': today,
          'fee': 10000,
          'requestId': 'device-withdrawal'
        });
        final fixture = base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRDsAAAAASUVORK5CYII=');
        final receipt =
            await Vault.device.invokeMethod<String>('restoreReceipt', fixture);
        expect(receipt, isNotNull);
        await store.saveFinance({
          'receipt': receipt,
          'kind': 'Expense',
          'account': cash,
          'category': food,
          'amount': 250000,
          'day': today,
          'tags': '["Personal","Food"]',
          'description': 'Device purchase'
        });
        final expense = store.rows('transactions').last['id'];
        await store.saveFinance({
          'kind': 'Refund',
          'account': cash,
          'refundOf': expense,
          'amount': 50000,
          'day': today
        });
        await store.saveBudget({
          'title': 'Food budget',
          'period': 'Monthly',
          'startDay': today,
          'endDay': today,
          'amount': 500000,
          'categoryId': food
        });
        final report = FinanceReport(
            store,
            FinanceFilter(
                currency: 'LKR',
                period: FinancePeriod.preset('Today', DateTime.now())));
        expect(report.summary.income, 2000000);
        expect(report.summary.expenses, 210000);
        expect(store.budgetUsage(store.rows('budgets').single).spent, 200000);
        expect(store.financeTotals().netWorth, 11790000);
        expect(
            store
                .financialCalendar(report.filter.period!)
                .where((e) => e.source == 'Recorded'),
            hasLength(4));
        expect(utf8.decode(financeCsv(store, report)),
            contains('Device purchase'));
        expect(
            ascii.decode((await financePdf(store, report,
                    {'Cash flow', 'Budget summary', 'Net worth'}))
                .take(4)
                .toList()),
            '%PDF');

        final backup = await store.createFinanceBackup((path) => Vault.device
            .invokeMethod<Uint8List>('readReceipt', {'path': path}));
        expect(backup.missing, 0);
        await store.setting('hidden', '1');
        expect(() => financeCsv(store, report), throwsStateError);
        await store.restoreFinanceBackup(
            backup.backup,
            (bytes) async => (await Vault.device
                .invokeMethod<String>('restoreReceipt', bytes))!, (path) async {
          await Vault.device
              .invokeMethod<bool>('deleteWorkoutImage', {'path': path});
        });
        final newReceipt = store
            .rows('transactions')
            .firstWhere((r) => r['id'] == expense)['receipt'];
        expect(newReceipt, isNot(receipt));
        expect(
            await Vault.device
                .invokeMethod<Uint8List>('readReceipt', {'path': newReceipt}),
            fixture);
        expect(store.privacyMode, isFalse);

        await db.close();
        final reopened = await connect();
        store.dispose();
        db = reopened;
        store = Store()..db = db;
        await store.refresh();
        expect(store.rows('transactions'), hasLength(4));
        expect(store.financeTotals().netWorth, 11790000);
        expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        debugPrint('XTRACK_FINANCE_DEVICE_RESULT PASS');
      } catch (error) {
        debugPrint('XTRACK_FINANCE_DEVICE_RESULT FAIL: $error');
        rethrow;
      } finally {
        store.dispose();
        await db.close();
      }
    });
  });
}
