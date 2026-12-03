part of 'store.dart';

const financeMovements = [
  'Transfer',
  'Withdrawal',
  'Deposit',
  'Savings transfer',
  'Fixed deposit placement',
];
const financeKinds = [
  'Income',
  'Expense',
  ...financeMovements,
  'Refund',
  'Balance adjustment',
];
const financeAccountTypes = [
  'Cash',
  'Bank account',
  'Savings account',
  'Fixed deposit',
  'Digital wallet',
  'Credit card',
  'Investment account',
  'Custom account',
];

String financeKind(RowData row) => (row['activity'] ?? row['kind']) as String;

List<String> financeTags(RowData row) =>
    (jsonDecode(row['tags'] as String? ?? '[]') as List).cast<String>();

List<RowData> financeSplits(RowData row) => [
      for (final item in jsonDecode(row['splits'] as String? ?? '[]') as List)
        Map<String, Object?>.from(item as Map),
    ];

const _defaultIncome = [
  'Salary',
  'Freelance income',
  'Business income',
  'Part-time work',
  'Bonus',
  'Interest',
  'Gifts',
  'Other income',
];

const _defaultExpenses = <String, List<String>>{
  'Food': ['Groceries', 'Restaurants', 'Snacks', 'Drinks'],
  'Transport': [
    'Fuel',
    'Bus',
    'Train',
    'Taxi',
    'Parking',
    'Vehicle maintenance'
  ],
  'Health': ['Medicine', 'Doctor', 'Medical tests', 'Hospital'],
  'Gym and Fitness': [
    'Gym membership',
    'Personal trainer',
    'Supplements',
    'Fitness equipment'
  ],
  'Education': ['Courses', 'Books', 'Exams', 'Certifications'],
  'Technology': ['Software', 'Electronics', 'Internet services', 'Hosting'],
  'Business': [
    'Advertising',
    'Domains',
    'Hosting',
    'Business operations',
    'Project expenses'
  ],
  'Bills': ['Electricity', 'Water', 'Internet', 'Mobile'],
  'Shopping': ['Clothes', 'Accessories', 'Personal items'],
  'Family': ['Household expenses', 'Family support'],
  'Entertainment': ['Movies', 'Subscriptions', 'Outings'],
  'Financial': [
    'ATM fees',
    'Bank charges',
    'Loan interest',
    'Other financial charges'
  ],
  'Other': [],
};

Future<void> _seedFinanceCategories(DatabaseExecutor db) async {
  const seeded = 'finance19CategoriesSeeded';
  if ((await db.query('settings', where: 'key=?', whereArgs: [seeded]))
      .isNotEmpty) return;
  for (final name in _defaultIncome) {
    final alias =
        {'Freelance income': 'Freelance', 'Other income': 'Other'}[name];
    if (alias != null &&
        (await db.query('categories',
                where: "name=? AND kind='Income'", whereArgs: [alias]))
            .isNotEmpty) {
      continue;
    }
    await db.insert('categories', {'name': name, 'kind': 'Income'},
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }
  for (final entry in _defaultExpenses.entries) {
    await db.insert('categories', {'name': entry.key, 'kind': 'Expense'},
        conflictAlgorithm: ConflictAlgorithm.ignore);
    final category = (await db.query('categories',
            where: "name=? AND kind='Expense'", whereArgs: [entry.key]))
        .single;
    for (final name in entry.value) {
      await db.insert(
          'finance_subcategories', {'category': category['id'], 'name': name},
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }
  await db.insert('settings', {'key': seeded, 'value': '1'});
}

typedef FinanceTotals = ({
  int available,
  int assets,
  int liabilities,
  int netWorth
});

extension FinanceStore on Store {
  String accountCurrency(RowData account) =>
      account['currency'] as String? ?? pref('currency', 'LKR');

  Iterable<RowData> reportingTransactions([Iterable<RowData>? records]) {
    final currency = pref('currency', 'LKR');
    return transactionsInCurrency(currency, records);
  }

  Iterable<RowData> transactionsInCurrency(String currency,
      [Iterable<RowData>? records]) {
    final accountIds = rows('accounts')
        .where((a) => accountCurrency(a) == currency)
        .map((a) => a['id'])
        .toSet();
    return (records ?? rows('transactions'))
        .where((r) => accountIds.contains(r['account']));
  }

  bool isSpendable(RowData account) {
    if (account['archived'] == 1 ||
        ['Fixed deposit', 'Credit card'].contains(account['type']))
      return false;
    return (account['available'] as int? ??
            (account['type'] == 'Investment account' ? 0 : 1)) ==
        1;
  }

  FinanceTotals financeTotals(
      {String? currency, bool excludeDemo = true, String? until}) {
    final unit = currency ?? pref('currency', 'LKR');
    var available = 0, assets = 0, liabilities = 0;
    final accounts = {
      for (final a in rows('accounts'))
        if (accountCurrency(a) == unit && (!excludeDemo || a['demo'] != 1))
          a['id']: a,
    };
    final reserved = <Object?, int>{};
    if (until == null) {
      for (final goal in rows('goals').where((r) =>
          r['savingsAccount'] != null && (!excludeDemo || r['demo'] != 1))) {
        reserved.update(goal['savingsAccount'],
            (current) => current + (goal['current'] as int),
            ifAbsent: () => goal['current'] as int);
      }
    }
    final balances = {
      for (final a in accounts.values) a['id']: a['opening'] as int
    };
    for (final entry in ledger) {
      final id = entry['account_id'];
      if (balances.containsKey(id) &&
          (until == null || (entry['day'] as String).compareTo(until) <= 0)) {
        balances.update(id, (value) => value + (entry['delta'] as int));
      }
    }
    for (final account in accounts.values) {
      final amount = balances[account['id']] ?? 0;
      if (isSpendable(account)) {
        final allocation =
            (reserved[account['id']] ?? 0).clamp(0, amount > 0 ? amount : 0);
        available += amount - allocation;
      }
      if (amount < 0) {
        liabilities -= amount;
      } else {
        assets += amount;
      }
    }
    for (final loan
        in rows('loans').where((r) => accounts.containsKey(r['account']))) {
      if (until != null && (loan['day'] as String).compareTo(until) > 0)
        continue;
      final outstanding = (loan['principal'] as int) -
          rows('repayments')
              .where((r) =>
                  r['loan'] == loan['id'] &&
                  (until == null || (r['day'] as String).compareTo(until) <= 0))
              .fold<int>(0, (sum, r) => sum + (r['principal'] as int));
      if (loan['kind'] == 'Debt') {
        liabilities += outstanding;
      } else {
        assets += outstanding;
      }
    }
    if (unit == pref('currency', 'LKR') && until == null) {
      assets += rows('valuations')
          .fold<int>(0, (sum, r) => sum + (r['value'] as int));
    }
    return (
      available: available,
      assets: assets,
      liabilities: liabilities,
      netWorth: assets - liabilities
    );
  }

  Future<void> saveFinanceAccount(RowData record, {int? id}) {
    final fields = {
      ...record,
      'currency': record['currency'] ?? pref('currency', 'LKR')
    };
    if (id == null) return save('accounts', fields);
    return write((db) async {
      final previous = await _financeRow(db, 'accounts', id);
      if (previous == null) throw StateError('Account no longer exists');
      if (fields['currency'] != accountCurrency(previous) &&
          (await db.query('ledger_entries',
                  where: 'account_id=?', whereArgs: [id], limit: 1))
              .isNotEmpty) {
        throw StateError(
            'Change the currency before recording account activity');
      }
      await db.delete('snoozes',
          where: 'owner=? AND ownerId=?', whereArgs: ['accounts', id]);
      await db.update('accounts', fields, where: 'id=?', whereArgs: [id]);
      final updated = (await _financeRow(db, 'accounts', id))!;
      await _ensureSavingsCovered(db, updated);
    }, reschedule: true);
  }

  Future<void> _saveFinance(RowData input, {int? id, int? actualBalance}) =>
      write((db) async {
        final previous =
            id == null ? null : await _financeRow(db, 'transactions', id);
        if (id != null && previous == null)
          throw StateError('Transaction no longer exists');
        if (id != null) await _assertUnlinkedFinanceTransaction(db, id);
        final token = input['requestId'];
        if (id == null &&
            token != null &&
            (await db.query('transactions',
                    where: 'requestId=?', whereArgs: [token]))
                .isNotEmpty) return;

        final kind = financeKind(input);
        if (!financeKinds.contains(kind))
          throw StateError('Invalid transaction type');
        if (previous != null && financeKind(previous) != kind) {
          throw StateError('Transaction type cannot be changed');
        }
        final account = await _financeRow(db, 'accounts', input['account']);
        final moved = financeMovements.contains(kind);
        final destination = moved
            ? await _financeRow(db, 'accounts', input['destination'])
            : null;
        if (account == null ||
            (account['archived'] == 1 &&
                account['id'] != previous?['account']) ||
            account['demo'] != (previous?['demo'] ?? 0)) {
          throw StateError('Choose an active account');
        }
        if (moved &&
            (destination == null ||
                destination['id'] == account['id'] ||
                (destination['archived'] == 1 &&
                    destination['id'] != previous?['destination']) ||
                destination['demo'] != account['demo'] ||
                accountCurrency(destination) != accountCurrency(account))) {
          throw StateError(
              'Choose two different accounts in the same currency');
        }
        final endpoints = (account['type'], destination?['type']);
        if ((kind == 'Withdrawal' && endpoints != ('Bank account', 'Cash')) ||
            (kind == 'Deposit' && endpoints != ('Cash', 'Bank account')) ||
            (kind == 'Savings transfer' &&
                destination?['type'] != 'Savings account') ||
            (kind == 'Fixed deposit placement' &&
                destination?['type'] != 'Fixed deposit')) {
          throw StateError('Choose accounts that match the movement type');
        }
        final day = input['day'];
        final minute = input['minute'];
        final date = day is String ? DateTime.tryParse(day) : null;
        if (date == null ||
            dayKey(date) != day ||
            date.year < 1900 ||
            (day as String).compareTo(today) > 0 ||
            (minute != null &&
                (minute is! int || minute < 0 || minute >= 1440))) {
          throw StateError('Choose a valid transaction date and time');
        }
        var amount = input['amount'];
        var base = moved ? 'Transfer' : kind;
        final reason = input['reason'] as String? ?? '';
        int? recordedBalance;
        if (kind == 'Balance adjustment') {
          if (previous != null ||
              actualBalance == null ||
              reason.trim().isEmpty) {
            throw StateError(
                'Enter the actual balance and reconciliation reason');
          }
          final entries = await db.rawQuery('''
        SELECT COALESCE(SUM(e.delta),0) AS delta FROM ledger_entries e
        LEFT JOIN transactions tx ON tx.id=e.tx
        WHERE e.account_id=? AND (e.day<? OR
          (e.day=? AND COALESCE(tx.minute,0)<=?))
      ''', [account['id'], day, day, minute ?? 1439]);
          recordedBalance =
              (account['opening'] as int) + (entries.single['delta'] as int);
          final change = actualBalance - recordedBalance;
          if (change == 0)
            throw StateError('The recorded and actual balances already match');
          base = change > 0 ? 'Income' : 'Expense';
          amount = change.abs();
        }
        if (amount is! int || amount <= 0 || amount > 99999999999999) {
          throw StateError('Enter a valid positive amount');
        }
        final fee = input['fee'] ?? 0;
        if (fee is! int ||
            fee < 0 ||
            fee > 99999999999999 ||
            (!moved && fee != 0)) {
          throw StateError('Enter a valid transaction fee');
        }
        if (moved && account['type'] != 'Credit card') {
          final balances = await db.rawQuery('''
            SELECT COALESCE(SUM(e.delta),0) AS current,
              COALESCE(SUM(CASE WHEN e.day<? OR
                (e.day=? AND COALESCE(tx.minute,0)<=?) THEN e.delta ELSE 0 END),0) AS historical
            FROM ledger_entries e
            LEFT JOIN transactions tx ON tx.id=e.tx
            WHERE e.account_id=? AND (e.tx IS NULL OR e.tx<>?)
          ''', [day, day, minute ?? 1439, account['id'], id ?? -1]);
          final opening = account['opening'] as int;
          final row = balances.single;
          if (opening + (row['current'] as int) < amount + fee ||
              opening + (row['historical'] as int) < amount + fee) {
            throw StateError(
                'Insufficient funds including the fee on the transaction date or today');
          }
        }
        Object? category = input['category'];
        final refundOf = kind == 'Refund' ? input['refundOf'] : null;
        if (kind == 'Refund') {
          base = 'Income';
          final purchase = await _financeRow(db, 'transactions', refundOf);
          final source =
              await _financeRow(db, 'accounts', purchase?['account']);
          if (purchase == null ||
              financeKind(purchase) != 'Expense' ||
              source == null ||
              purchase['demo'] != account['demo'] ||
              accountCurrency(source) != accountCurrency(account) ||
              _financeOrder(purchase, input) > 0) {
            throw StateError('Choose an earlier expense in the same currency');
          }
          final refunded = await _refundTotal(db, refundOf, excluding: id);
          if (amount + refunded > (purchase['amount'] as int)) {
            throw StateError('Refund exceeds the remaining purchase amount');
          }
          category = purchase['category'];
        }
        if (kind == 'Expense' && id != null) {
          final refunds = await db
              .query('transactions', where: 'refundOf=?', whereArgs: [id]);
          final oldAccount =
              await _financeRow(db, 'accounts', previous?['account']);
          if (refunds.any((row) => _financeOrder(input, row) > 0) ||
              amount <
                  refunds.fold<int>(
                      0, (sum, row) => sum + (row['amount'] as int)) ||
              (refunds.isNotEmpty &&
                  oldAccount != null &&
                  accountCurrency(account) != accountCurrency(oldAccount))) {
            throw StateError(
                'Existing refunds must remain eligible for this purchase');
          }
        }
        final ordinary = kind == 'Income' || kind == 'Expense';
        final subcategory = ordinary ? input['subcategory'] : null;
        final splits = kind == 'Expense' ? financeSplits(input) : <RowData>[];
        if (ordinary) {
          await _validateFinanceCategory(
              db, category, subcategory, kind, previous);
        } else if (kind == 'Balance adjustment') {
          await db.insert(
              'categories',
              {
                'name': 'Balance adjustment',
                'kind': base,
                'archived': 1,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore);
          category = (await db.query('categories',
                  where: 'name=? AND kind=?',
                  whereArgs: ['Balance adjustment', base]))
              .single['id'];
        } else if (kind != 'Refund') {
          category = null;
        }
        if (splits.isNotEmpty) {
          var allocated = 0;
          final oldSplits =
              previous == null ? <RowData>[] : financeSplits(previous);
          for (final split in splits) {
            final quantity = split['amount'];
            if (quantity is! int || quantity <= 0)
              throw StateError('Enter positive split amounts');
            await _validateFinanceCategory(
                db,
                split['category'],
                split['subcategory'],
                'Expense',
                oldSplits
                    .where((old) =>
                        old['category'] == split['category'] &&
                        old['subcategory'] == split['subcategory'])
                    .firstOrNull);
            allocated += quantity;
          }
          if (allocated != amount)
            throw StateError('Split amounts must add up to the expense');
        }
        final tags = <String, String>{};
        for (final value in financeTags(input)) {
          final tag = value.trim();
          if (tag.isNotEmpty) tags.putIfAbsent(tag.toLowerCase(), () => tag);
        }
        final record = <String, Object?>{
          'kind': base,
          'activity': kind == base ? null : kind,
          'amount': amount,
          'fee': fee,
          'account': account['id'],
          'destination': destination?['id'],
          'category': category,
          'subcategory': subcategory,
          'day': day,
          'minute': minute,
          'refundOf': refundOf,
          'description': input['description'] ?? '',
          'paymentMethod': input['paymentMethod'] ?? '',
          'reference': input['reference'] ?? '',
          'receipt': input['receipt'],
          'reason': reason,
          'tags': jsonEncode(tags.values.toList()),
          'splits': jsonEncode(splits),
          'requestId': previous?['requestId'] ?? token,
          'actualBalance': actualBalance,
          'recordedBalance': recordedBalance,
        };
        if (id == null) {
          await db.insert('transactions', record);
        } else {
          await db
              .update('transactions', record, where: 'id=?', whereArgs: [id]);
        }
        for (final accountId in {
          account['id'],
          destination?['id'],
          previous?['account'],
          previous?['destination']
        }.whereType<int>()) {
          final affected = await _financeRow(db, 'accounts', accountId);
          if (affected == null) continue;
          await _ensureSavingsCovered(db, affected);
          final limit = affected['creditLimit'] as int?;
          if (limit != null &&
              affected['type'] == 'Credit card' &&
              await _databaseBalance(db, affected) < -limit) {
            throw StateError('Transaction would exceed the credit limit');
          }
        }
      });

  /// Refunds reduce spending on the refund date. Split refunds offset the
  /// original allocations in entry order, across all refunds for the purchase.
  Map<int?, int> spendingByCategory(Iterable<RowData> records) {
    final totals = <int?, int>{};
    for (final entry in spendingAllocations(records).entries) {
      totals.update(entry.key.$1, (value) => value + entry.value,
          ifAbsent: () => entry.value);
    }
    return totals;
  }

  Map<(int?, int?), int> spendingAllocations(Iterable<RowData> records) {
    final totals = <(int?, int?), int>{};
    void add(int? category, int? subcategory, int amount) =>
        totals.update((category, subcategory), (value) => value + amount,
            ifAbsent: () => amount);

    late final byId = {for (final row in rows('transactions')) row['id']: row};
    late final refundOffsets = _refundOffsets(rows('transactions'));
    final feeSubcategories = <String, int>{};

    final feeCategory = rows('categories')
        .where((row) => row['name'] == 'Financial' && row['kind'] == 'Expense')
        .firstOrNull?['id'] as int?;
    for (final row in records) {
      final fee = row['fee'] as int? ?? 0;
      if (fee != 0) {
        final feeName =
            financeKind(row) == 'Withdrawal' ? 'ATM fees' : 'Bank charges';
        final sub = feeSubcategories[feeName] ??= rows('finance_subcategories')
                .where(
                    (r) => r['category'] == feeCategory && r['name'] == feeName)
                .firstOrNull?['id'] as int? ??
            0;
        add(feeCategory, sub == 0 ? null : sub, fee);
      }
      final kind = financeKind(row);
      if (kind == 'Expense') {
        for (final split in _allocations(row)) {
          add(split['category'] as int?, split['subcategory'] as int?,
              split['amount'] as int);
        }
      } else if (kind == 'Refund') {
        final purchase = byId[row['refundOf']];
        if (purchase == null) continue;
        var skip = refundOffsets[row['id']] ?? 0;
        var remaining = row['amount'] as int;
        for (final split in _allocations(purchase)) {
          final allocated = split['amount'] as int;
          final offset = skip.clamp(0, allocated);
          skip -= offset;
          final refund = remaining.clamp(0, allocated - offset);
          if (refund != 0)
            add(split['category'] as int?, split['subcategory'] as int?,
                -refund);
          remaining -= refund;
        }
      }
    }
    return totals;
  }
}

Map<Object?, int> _refundOffsets(List<RowData> transactions) {
  final refunds = transactions.where((r) => r['refundOf'] != null).toList()
    ..sort((a, b) {
      final order = _financeOrder(a, b);
      return order == 0 ? (a['id'] as int).compareTo(b['id'] as int) : order;
    });
  final totals = <Object?, int>{}, offsets = <Object?, int>{};
  for (final row in refunds) {
    final purchase = row['refundOf'];
    final earlier = totals[purchase] ?? 0;
    offsets[row['id']] = earlier;
    totals[purchase] = earlier + (row['amount'] as int);
  }
  return offsets;
}

List<RowData> _allocations(RowData row) {
  final splits = financeSplits(row);
  return splits.isEmpty ? [row] : splits;
}

int financeTotal(Iterable<RowData> rows, String kind) =>
    rows.fold(0, (sum, row) {
      final activity = financeKind(row);
      final amount = row['amount'] as int;
      if (kind == 'Income') return sum + (activity == 'Income' ? amount : 0);
      if (kind == 'Expense') {
        return sum +
            (row['fee'] as int? ?? 0) +
            (activity == 'Expense'
                ? amount
                : activity == 'Refund'
                    ? -amount
                    : 0);
      }
      return sum + (activity == kind ? amount : 0);
    });

int _financeOrder(RowData a, RowData b) {
  final day = (a['day'] as String).compareTo(b['day'] as String);
  return day == 0
      ? (a['minute'] as int? ?? 0).compareTo(b['minute'] as int? ?? 0)
      : day;
}

Future<RowData?> _financeRow(
        DatabaseExecutor db, String table, Object? id) async =>
    id is int
        ? (await db.query(table, where: 'id=?', whereArgs: [id])).firstOrNull
        : null;

Future<int> _refundTotal(DatabaseExecutor db, Object? purchase,
        {int? excluding}) async =>
    (await db.rawQuery(
            'SELECT COALESCE(SUM(amount),0) AS total FROM transactions WHERE refundOf=? AND id<>?',
            [purchase, excluding ?? -1]))
        .single['total'] as int;

Future<void> _validateFinanceCategory(DatabaseExecutor db, Object? category,
    Object? subcategory, String kind, RowData? previous) async {
  final parent = await _financeRow(db, 'categories', category);
  if (parent == null ||
      parent['kind'] != kind ||
      (parent['archived'] == 1 && previous?['category'] != category)) {
    throw StateError('Choose an active $kind category');
  }
  if (subcategory == null) return;
  final child = await _financeRow(db, 'finance_subcategories', subcategory);
  if (child == null ||
      child['category'] != category ||
      (child['archived'] == 1 && previous?['subcategory'] != subcategory)) {
    throw StateError('Choose a subcategory for the selected category');
  }
}
