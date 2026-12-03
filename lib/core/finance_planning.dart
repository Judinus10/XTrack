part of 'store.dart';

const paymentFrequencies = [
  'Daily',
  'Weekly',
  'Monthly',
  'Quarterly',
  'Yearly',
  'Custom'
];

DateTime nextPaymentDate(
    DateTime date, String frequency, int anchor, int interval) {
  final months = switch (frequency) {
    'Monthly' => 1,
    'Quarterly' => 3,
    'Yearly' => 12,
    _ => 0,
  };
  if (months == 0) {
    return shift(
        date,
        frequency == 'Weekly'
            ? 7
            : frequency == 'Daily'
                ? 1
                : interval.clamp(1, 3660));
  }
  final end = DateTime(date.year, date.month + months + 1, 0);
  return DateTime(end.year, end.month, anchor.clamp(1, end.day));
}

int _calendarDays(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day)
        .difference(DateTime.utc(a.year, a.month, a.day))
        .inDays;

(String, String) budgetDates(RowData budget) {
  final month = DateTime.parse("${budget['month']}-01");
  return (
    budget['startDay'] ?? dayKey(month),
    budget['endDay'] ?? dayKey(DateTime(month.year, month.month + 1, 0))
  );
}

bool isOverallBudget(RowData row) =>
    row['category'] == 'All expenses' ||
    (row['category'] as String? ?? '').startsWith('overall:');

typedef BudgetUsage = ({
  int allocation,
  int spent,
  int remaining,
  int daysLeft,
  int dailySpent,
  int allowance
});

int _roundedFraction(BigInt numerator, BigInt denominator) {
  final value = (numerator.abs() + denominator ~/ BigInt.two) ~/ denominator;
  if (value > BigInt.from(99999999999999))
    throw StateError('Calculated amount exceeds supported range');
  return numerator.isNegative ? -value.toInt() : value.toInt();
}

int estimatedDepositInterest(int principal, int rate, DateTime from,
    DateTime to, String method, String frequency) {
  final days = _calendarDays(from, to);
  if (days <= 0 || principal == 0 || rate == 0) return 0;
  final base = BigInt.from(365 * 10000);
  final p = BigInt.from(principal), annual = BigInt.from(rate);
  if (method != 'Compound')
    return _roundedFraction(p * annual * BigInt.from(days), base);
  final periods = switch (frequency) {
    'Monthly' => 12,
    'Quarterly' => 4,
    'Yearly' => 1,
    _ => 0,
  };
  if (periods == 0)
    return _roundedFraction(p * annual * BigInt.from(days), base);
  final full = days * periods ~/ 365;
  final stub = days * periods % 365;
  final divisor = BigInt.from(10000 * periods);
  final partialDivisor = base * BigInt.from(periods);
  final denominator = divisor.pow(full) * partialDivisor;
  final gross = (divisor + annual).pow(full) *
      (partialDivisor + annual * BigInt.from(stub));
  return _roundedFraction(p * (gross - denominator), denominator);
}

String financeRequestToken() => base64UrlEncode(Vault.random(24));

DateTime _validFinanceDate(String day, {bool future = true}) {
  final date = DateTime.tryParse(day);
  if (date == null ||
      dayKey(date) != day ||
      date.year < 1900 ||
      date.year > 2200 ||
      (!future && day.compareTo(today) > 0))
    throw StateError('Choose a valid date');
  return date;
}

int _moneyValue(Object? value, {bool positive = false}) {
  if (value is! int || value < (positive ? 1 : 0) || value > 99999999999999) {
    throw StateError('Enter a valid ${positive ? 'positive ' : ''}amount');
  }
  return value;
}

int _signedValue(Object? value) {
  if (value is! int || value == 0)
    throw StateError('Enter a positive contribution or withdrawal amount');
  return value.sign * _moneyValue(value.abs(), positive: true);
}

Future<RowData> _activeFinanceAccount(DatabaseExecutor db, Object? id) async {
  final row = await _financeRow(db, 'accounts', id);
  if (row == null || row['archived'] != 0 || row['demo'] == 1) {
    throw StateError('Choose an active account');
  }
  return row;
}

Future<int> _databaseBalance(DatabaseExecutor db, RowData account,
    {String? until}) async {
  final result = await db.rawQuery(
      'SELECT COALESCE(SUM(delta),0) AS total FROM ledger_entries '
      'WHERE account_id=?${until == null ? '' : ' AND day<=?'}',
      [account['id'], if (until != null) until]);
  return (account['opening'] as int) + (result.single['total'] as int);
}

Future<int> _reservedSavings(DatabaseExecutor db, Object? account) async {
  final result = await db.rawQuery(
      'SELECT COALESCE(SUM(current),0) AS total FROM goals WHERE savingsAccount=?',
      [account]);
  return result.single['total'] as int;
}

Future<void> _ensureSavingsCovered(DatabaseExecutor db, RowData account) async {
  final reserved = await _reservedSavings(db, account['id']);
  if (reserved > 0 && await _databaseBalance(db, account) < reserved) {
    throw StateError(
        'Withdraw from the savings goal before using its reserved funds');
  }
}

Future<void> _checkFinanceDebit(
    DatabaseExecutor db, RowData source, int amount, String day,
    {bool reserved = true}) async {
  final allocated = reserved ? await _reservedSavings(db, source['id']) : 0;
  final current = await _databaseBalance(db, source);
  if (source['type'] == 'Credit card') {
    final limit = source['creditLimit'] as int?;
    if (limit != null && current - amount < -limit)
      throw StateError('Payment would exceed the credit limit');
    return;
  }
  if (current - allocated < amount ||
      await _databaseBalance(db, source, until: day) < amount) {
    throw StateError('Insufficient unallocated funds in the selected account');
  }
}

Future<void> _assertUnlinkedFinanceTransaction(
    DatabaseExecutor db, int id) async {
  final links = await db.rawQuery('''
    SELECT 1 FROM occurrences WHERE transactionId=?
    UNION ALL SELECT 1 FROM savings_contributions WHERE transactionId=?
    UNION ALL SELECT 1 FROM deposit_events WHERE movement=? OR income=? OR charge=?
    UNION ALL SELECT 1 FROM repayments WHERE interestTransaction=? OR feeTransaction=?
    LIMIT 1
  ''', List.filled(7, id));
  if (links.isNotEmpty)
    throw StateError('Manage this transaction from its linked finance record');
}

Future<int> _movement(DatabaseExecutor db, Store store, RowData from,
    RowData to, int amount, String day, String description,
    {String? activity, int fee = 0, bool reserved = true}) async {
  if (from['id'] == to['id'] ||
      store.accountCurrency(from) != store.accountCurrency(to)) {
    throw StateError('Choose different accounts with the same currency');
  }
  await _checkFinanceDebit(db, from, amount + fee, day, reserved: reserved);
  return db.insert('transactions', {
    'kind': 'Transfer',
    'activity': activity,
    'account': from['id'],
    'destination': to['id'],
    'amount': amount,
    'fee': fee,
    'day': day,
    'description': description,
  });
}

Future<int> _financialCharge(DatabaseExecutor db, RowData account, String type,
    int amount, String day, String name, String description) async {
  final categoryName = type == 'Expense' ? 'Financial' : name;
  await db.insert('categories', {'name': categoryName, 'kind': type},
      conflictAlgorithm: ConflictAlgorithm.ignore);
  final category = (await db.query('categories',
          where: 'name=? AND kind=?', whereArgs: [categoryName, type]))
      .single;
  final child = (await db.query('finance_subcategories',
          where: 'category=? AND name=?', whereArgs: [category['id'], name]))
      .firstOrNull;
  return db.insert('transactions', {
    'kind': type,
    'amount': amount,
    'day': day,
    'account': account['id'],
    'category': category['id'],
    'subcategory': child?['id'],
    'description': description
  });
}

extension FinancePlanning on Store {
  int budgetSpent(RowData budget) {
    final (start, end) = budgetDates(budget);
    final records =
        transactionsInCurrency(budget['currency'] ?? pref('currency', 'LKR'))
            .where((r) =>
                r['demo'] != 1 &&
                (r['day'] as String).compareTo(start) >= 0 &&
                (r['day'] as String).compareTo(end) <= 0);
    final category = budget['categoryId'] ??
        rows('categories')
            .where((r) =>
                r['name'] == budget['category'] && r['kind'] == 'Expense')
            .firstOrNull?['id'];
    if (isOverallBudget(budget) && category == null)
      return financeTotal(records, 'Expense');
    if (category == null) return 0;
    return spendingAllocations(records)
        .entries
        .where((entry) =>
            entry.key.$1 == category &&
            (budget['subcategory'] == null ||
                entry.key.$2 == budget['subcategory']))
        .fold<int>(0, (sum, entry) => sum + entry.value);
  }

  BudgetUsage budgetUsage(RowData budget, {DateTime? date}) {
    final (start, end) = budgetDates(budget);
    final now = date ?? DateTime.now();
    final first = DateTime.parse(start), last = DateTime.parse(end);
    final spent = budgetSpent(budget);
    var allocation = budget['amount'] as int;
    if (budget['rollover'] == 1) {
      final candidates = rows('budgets').where((r) =>
          r['id'] != budget['id'] &&
          r['period'] == budget['period'] &&
          r['currency'] == budget['currency'] &&
          (r['categoryId'] == budget['categoryId'] &&
              (r['categoryId'] != null ||
                  (isOverallBudget(r) && isOverallBudget(budget)) ||
                  r['category'] == budget['category'])) &&
          r['subcategory'] == budget['subcategory'] &&
          budgetDates(r).$2 == dayKey(shift(first, -1)));
      if (candidates.isNotEmpty) {
        final prior = budgetUsage(candidates.first, date: now).remaining;
        if (prior > 0) allocation += prior;
      }
    }
    final elapsed =
        _calendarDays(first, now).clamp(0, _calendarDays(first, last)) + 1;
    final remaining = allocation - spent;
    final days = now.isAfter(last) && dayKey(now) != end
        ? 0
        : _calendarDays(now.isBefore(first) ? first : now, last) + 1;
    return (
      allocation: allocation,
      spent: spent,
      remaining: remaining,
      daysLeft: days,
      dailySpent: spent ~/ elapsed,
      allowance: days == 0 || remaining <= 0 ? 0 : remaining ~/ days
    );
  }

  Future<void> saveBudget(RowData input, {int? id}) => write((db) async {
        final start = _validFinanceDate(input['startDay'] as String);
        final end = _validFinanceDate(input['endDay'] as String);
        if (end.isBefore(start))
          throw StateError('End date must follow the start date');
        final amount = _moneyValue(input['amount'], positive: true);
        if (input['categoryId'] != null) {
          await _validateFinanceCategory(
              db,
              input['categoryId'],
              input['subcategory'],
              'Expense',
              await _financeRow(db, 'budgets', id));
        } else if (input['subcategory'] != null) {
          throw StateError('Choose an expense category');
        }
        final month = dayKey(start).substring(0, 7);
        final label =
            '${input['categoryId'] == null ? 'overall' : 'budget'}:${financeRequestToken()}';
        final currency = input['currency'] ?? pref('currency', 'LKR');
        final overlapping = (await db.query('budgets',
                where: 'archived=0 AND currency=? AND period=?',
                whereArgs: [currency, input['period']]))
            .any((r) {
          if (r['id'] == id || r['subcategory'] != input['subcategory'])
            return false;
          final previousCategory = r['categoryId'] ??
              (isOverallBudget(r)
                  ? null
                  : rows('categories')
                      .where((c) =>
                          c['kind'] == 'Expense' && c['name'] == r['category'])
                      .firstOrNull?['id']);
          final (a, b) = budgetDates(r);
          return previousCategory == input['categoryId'] &&
              a.compareTo(dayKey(end)) <= 0 &&
              b.compareTo(dayKey(start)) >= 0;
        });
        if (overlapping)
          throw StateError(
              'An active budget already covers this scope and period');
        final row = {
          ...input, 'amount': amount, 'month': month, 'currency': currency,
          // Delimited internal key preserves the original table constraint.
          'category': label
        };
        if (id == null) {
          await db.insert('budgets', row);
        } else {
          await db.update('budgets', row, where: 'id=?', whereArgs: [id]);
        }
      }, reschedule: true);

  Iterable<RowData> paymentHistory(int rule) =>
      rows('occurrences').where((r) => r['rule'] == rule);

  Future<void> savePaymentRule(RowData rule, {int? id}) => write((db) async {
        final account = await _activeFinanceAccount(db, rule['account']);
        if (account['type'] == 'Fixed deposit')
          throw StateError('Choose a payment account');
        final day = _validFinanceDate(rule['next'] as String);
        final previous = await _financeRow(db, 'recurring', id);
        final kind = rule['kind'] as String;
        await _validateFinanceCategory(
            db, rule['category'], null, kind, previous);
        if (!paymentFrequencies.contains(rule['frequency']))
          throw StateError('Choose a recurrence');
        final interval = rule['intervalDays'];
        final reminder = rule['reminderDays'];
        if (interval is! int ||
            interval < 1 ||
            interval > 3660 ||
            reminder is! int ||
            reminder < -1 ||
            reminder > 365)
          throw StateError('Check the interval and reminder days');
        final row = {
          ...rule,
          'amount': _moneyValue(rule['amount'], positive: true),
          'anchor': previous != null && previous['next'] == rule['next']
              ? previous['anchor']
              : day.day
        };
        if (id != null &&
            (await db.query('occurrences',
                    where: 'rule=? AND day=?', whereArgs: [id, rule['next']]))
                .isNotEmpty) {
          throw StateError('That occurrence was already resolved');
        }
        if (id == null) {
          await db.insert('recurring', row);
        } else {
          await db.update('recurring', row, where: 'id=?', whereArgs: [id]);
        }
      }, reschedule: true);

  Future<void> resolvePayment(int ruleId, String due,
          {bool skip = false,
          int? amount,
          int? accountId,
          String? day,
          int? linkedTransaction}) =>
      write((db) async {
        final rule = await _financeRow(db, 'recurring', ruleId);
        if (rule == null) throw StateError('Payment rule is missing');
        if ((await db.query('occurrences',
                where: 'rule=? AND day=?', whereArgs: [ruleId, due]))
            .isNotEmpty) return;
        if (rule['next'] != due ||
            rule['cancelled'] == 1 ||
            rule['paused'] == 1) {
          throw StateError('This payment schedule has changed');
        }
        var transaction = linkedTransaction;
        if (!skip) {
          final preferred = await _financeRow(db, 'accounts', rule['account']);
          if (preferred == null)
            throw StateError('Preferred account is missing');
          if (transaction != null) {
            final entry = await _financeRow(db, 'transactions', transaction);
            final linked = await _financeRow(db, 'accounts', entry?['account']);
            if (entry == null ||
                linked == null ||
                entry['demo'] == 1 ||
                financeKind(entry) != rule['kind'] ||
                accountCurrency(preferred) != accountCurrency(linked)) {
              throw StateError(
                  'Choose an existing matching payment in the same currency');
            }
            await _assertUnlinkedFinanceTransaction(db, transaction);
          } else {
            final paidAccount =
                await _activeFinanceAccount(db, accountId ?? rule['account']);
            if (accountCurrency(paidAccount) != accountCurrency(preferred) ||
                paidAccount['type'] == 'Fixed deposit') {
              throw StateError(
                  'Choose an eligible account in the same currency');
            }
            final actual = _moneyValue(amount, positive: true);
            final recorded = day ?? today;
            _validFinanceDate(recorded, future: false);
            if (rule['kind'] == 'Expense')
              await _checkFinanceDebit(db, paidAccount, actual, recorded);
            transaction = await db.insert('transactions', {
              'kind': rule['kind'],
              'amount': actual,
              'day': recorded,
              'minute': DateTime.now().hour * 60 + DateTime.now().minute,
              'account': paidAccount['id'],
              'category': rule['category'],
              'description': rule['name'],
            });
          }
        }
        await db.insert('occurrences', {
          'rule': ruleId,
          'day': due,
          'status': skip ? 'Skipped' : 'Paid',
          'transactionId': skip ? null : transaction
        });
        final next = nextPaymentDate(DateTime.parse(due), rule['frequency'],
            rule['anchor'], rule['intervalDays']);
        await db.update('recurring', {'next': dayKey(next)},
            where: 'id=?', whereArgs: [ruleId]);
      }, reschedule: true);

  int outstanding(RowData loan) =>
      (loan['principal'] as int) -
      rows('repayments')
          .where((r) => r['loan'] == loan['id'])
          .fold<int>(0, (sum, r) => sum + (r['principal'] as int));

  Future<void> saveObligation(RowData record, {int? id}) => write((db) async {
        final account = await _activeFinanceAccount(db, record['account']);
        if (account['type'] == 'Fixed deposit' ||
            account['type'] == 'Credit card') {
          throw StateError('Use a cash or bank account for loan principal');
        }
        final start = _validFinanceDate(record['day'] as String, future: false);
        final due = _validFinanceDate(record['due'] as String);
        if (due.isBefore(start))
          throw StateError('Due date must follow the start date');
        final principal = _moneyValue(record['principal'], positive: true);
        final token = record['requestId'];
        if (id == null &&
            token != null &&
            (await db.query('loans', where: 'requestId=?', whereArgs: [token]))
                .isNotEmpty) return;
        if (!['Debt', 'Lending'].contains(record['kind']))
          throw StateError('Choose an obligation type');
        if (id == null) {
          if (record['kind'] == 'Lending' && record['existing'] != 1) {
            await _checkFinanceDebit(db, account, principal, record['day']);
          }
          await db.insert('loans', record);
        } else {
          final old = await _financeRow(db, 'loans', id);
          if (old == null) throw StateError('Obligation no longer exists');
          final metadata = Map.of(record)
            ..removeWhere((key, _) => [
                  'principal',
                  'account',
                  'day',
                  'kind',
                  'existing',
                  'requestId'
                ].contains(key));
          await db.update('loans', metadata, where: 'id=?', whereArgs: [id]);
        }
      }, reschedule: true);

  Future<void> recordObligationPayment(int loanId, int accountId, String day,
          int principal, int interest, int fee, String token) =>
      write((db) async {
        if ((await db
                .query('repayments', where: 'requestId=?', whereArgs: [token]))
            .isNotEmpty) return;
        final loan = await _financeRow(db, 'loans', loanId);
        if (loan == null || loan['closed'] == 1)
          throw StateError('This obligation is closed');
        final source = await _financeRow(db, 'accounts', loan['account']);
        final payment = await _activeFinanceAccount(db, accountId);
        if (source == null ||
            accountCurrency(source) != accountCurrency(payment) ||
            payment['type'] == 'Fixed deposit')
          throw StateError('Choose an account in the loan currency');
        _validFinanceDate(day, future: false);
        if (day.compareTo(loan['day']) < 0)
          throw StateError('Payment precedes the obligation');
        for (final value in [principal, interest, fee]) {
          _moneyValue(value);
        }
        if (principal + interest + fee == 0)
          throw StateError('Enter a payment amount');
        final prior = (await db.rawQuery(
                'SELECT COALESCE(SUM(principal),0) AS n FROM repayments WHERE loan=?',
                [loanId]))
            .single['n'] as int;
        if (principal > (loan['principal'] as int) - prior)
          throw StateError('Principal exceeds the remaining amount');
        final borrowed = loan['kind'] == 'Debt';
        if (borrowed || fee > principal + interest) {
          await _checkFinanceDebit(
              db,
              payment,
              borrowed
                  ? principal + interest + fee
                  : fee - principal - interest,
              day);
        }
        final interestTx = interest == 0
            ? null
            : await _financialCharge(
                db,
                payment,
                borrowed ? 'Expense' : 'Income',
                interest,
                day,
                'Loan interest',
                "${loan['name']} interest");
        final feeTx = fee == 0
            ? null
            : await _financialCharge(db, payment, 'Expense', fee, day,
                'Other financial charges', "${loan['name']} payment fee");
        await db.insert('repayments', {
          'loan': loanId,
          'account': accountId,
          'day': day,
          'principal': principal,
          'interest': interest,
          'fee': fee,
          'interestTransaction': interestTx,
          'feeTransaction': feeTx,
          'requestId': token
        });
        if (loan['schedule'] != 'One time' &&
            principal > 0 &&
            principal >= (loan['installment'] as int)) {
          final due = DateTime.parse(loan['due']);
          final next = nextPaymentDate(due, loan['schedule'], due.day, 1);
          await db.update('loans', {'due': dayKey(next)},
              where: 'id=?', whereArgs: [loanId]);
        }
      }, reschedule: true);

  Future<void> saveSavingsGoal(RowData goal, {int? id}) => write((db) async {
        final account = await _activeFinanceAccount(db, goal['savingsAccount']);
        if (['Credit card', 'Fixed deposit'].contains(account['type']))
          throw StateError('Choose a savings or cash account');
        if ((goal['name'] as String).trim().isEmpty)
          throw StateError('Enter a goal name');
        final title = _moneyValue(goal['target'], positive: true);
        final start = _moneyValue(goal['baseline']);
        _moneyValue(goal['essential']);
        _validFinanceDate(goal['day']);
        final previous = await _financeRow(db, 'goals', id);
        final old = previous?['savingsAccount'];
        if (old != null && old != account['id'])
          throw StateError('This savings goal already has a linked account');
        final reserved = await _reservedSavings(db, account['id']);
        final current = previous?['current'] as int? ?? start;
        if (old == null &&
            current > 0 &&
            reserved + current > await _databaseBalance(db, account)) {
          throw StateError('The selected account lacks unallocated funds');
        }
        final row = {
          ...goal,
          'target': title,
          'category': 'Financial',
          'unit': accountCurrency(account),
          'baseline': previous?['baseline'] ?? start,
          'current': current
        };
        if (id == null) {
          await db.insert('goals', row);
        } else {
          await db.update('goals', row, where: 'id=?', whereArgs: [id]);
        }
      }, reschedule: true);

  Future<void> saveSavingsContribution(
          int goalId, int delta, String day, String notes, String token,
          {int? otherAccount, int? id}) =>
      write((db) async {
        if (id == null &&
            (await db.query('savings_contributions',
                    where: 'requestId=?', whereArgs: [token]))
                .isNotEmpty) return;
        final goal = await _financeRow(db, 'goals', goalId);
        if (goal == null) throw StateError('Savings goal is missing');
        final account = await _activeFinanceAccount(db, goal['savingsAccount']);
        _validFinanceDate(day, future: false);
        final amount = _signedValue(delta);
        final old = await _financeRow(db, 'savings_contributions', id);
        if (id != null && (old == null || old['goal'] != goalId))
          throw StateError('Contribution is missing');
        final previousAmount = old?['amount'] as int? ?? 0;
        final newCurrent = (goal['current'] as int) - previousAmount + amount;
        if (newCurrent < 0)
          throw StateError('Withdrawal exceeds this goal allocation');
        final previousTx = old?['transactionId'] as int?;
        final previousMovement =
            await _financeRow(db, 'transactions', previousTx);
        if (previousTx != null) {
          await db.update('savings_contributions', {'transactionId': null},
              where: 'id=?', whereArgs: [id]);
          await db
              .delete('transactions', where: 'id=?', whereArgs: [previousTx]);
        }
        await db.update('goals', {'current': newCurrent},
            where: 'id=?', whereArgs: [goalId]);
        int? movement;
        if (otherAccount != null) {
          final other = await _activeFinanceAccount(db, otherAccount);
          if (['Credit card', 'Fixed deposit'].contains(other['type']))
            throw StateError('Choose a cash or bank account');
          movement = await _movement(db, this, amount > 0 ? other : account,
              amount > 0 ? account : other, amount.abs(), day, goal['name'],
              activity: amount > 0 && account['type'] == 'Savings account'
                  ? 'Savings transfer'
                  : null);
        }
        for (final accountId in {
          account['id'],
          previousMovement?['account'],
          previousMovement?['destination']
        }.whereType<int>()) {
          final affected = await _financeRow(db, 'accounts', accountId);
          if (affected != null) await _ensureSavingsCovered(db, affected);
        }
        final row = {
          'goal': goalId,
          'amount': amount,
          'day': day,
          'notes': notes,
          'transactionId': movement,
          'requestId': old?['requestId'] ?? token
        };
        if (id == null) {
          await db.insert('savings_contributions', row);
        } else {
          await db.update('savings_contributions', row,
              where: 'id=?', whereArgs: [id]);
        }
      }, reschedule: true);

  Future<void> createDeposit(RowData record, int principal, String token,
          {int? funding, int fee = 0}) =>
      write((db) async {
        if ((await db.query('deposit_events',
                where: 'requestId=?', whereArgs: [token]))
            .isNotEmpty) return;
        final start = _validFinanceDate(record['started'], future: false);
        final end = _validFinanceDate(record['maturity']);
        if (!end.isAfter(start))
          throw StateError('Maturity must follow the opening date');
        _moneyValue(principal, positive: true);
        _moneyValue(fee);
        final source =
            funding == null ? null : await _activeFinanceAccount(db, funding);
        if (source == null && fee != 0)
          throw StateError('A placement fee needs a funding account');
        if (source != null && source['type'] != 'Bank account')
          throw StateError('Choose a funding bank account');
        final id = await db.insert('accounts', {
          ...record,
          'type': 'Fixed deposit',
          'opening': source == null ? principal : 0,
          'available': 0,
          'fundingAccount': funding
        });
        final deposit = (await _financeRow(db, 'accounts', id))!;
        final movement = source == null
            ? null
            : await _movement(db, this, source, deposit, principal,
                record['started'], record['name'],
                activity: 'Fixed deposit placement', fee: fee);
        await db.insert('deposit_events', {
          'account': id,
          'kind': 'Placed',
          'day': record['started'],
          'principal': principal,
          'movement': movement,
          'fee': fee,
          'maturity': record['maturity'],
          'requestId': token
        });
      }, reschedule: true);

  Future<void> settleDeposit(int id, String action,
          {int? bank,
          required String day,
          String? renewal,
          required int interest,
          required int tax,
          required int fee,
          required String token}) =>
      write((db) async {
        if ((await db.query('deposit_events',
                where: 'requestId=?', whereArgs: [token]))
            .isNotEmpty) return;
        final deposit = await _activeFinanceAccount(db, id);
        if (deposit['type'] != 'Fixed deposit')
          throw StateError('Choose a fixed deposit');
        final date = _validFinanceDate(day, future: false);
        if (deposit['started'] != null && day.compareTo(deposit['started']) < 0)
          throw StateError('Date precedes the deposit');
        for (final amount in [interest, tax, fee]) {
          _moneyValue(amount);
        }
        if (tax > interest)
          throw StateError('Interest tax cannot exceed recorded interest');
        final principal = await _databaseBalance(db, deposit);
        final payout = action == 'Payout' || action == 'Close';
        final renew = action == 'Renew principal' ||
            action == 'Renew principal and interest';
        final reinvest = action == 'Renew principal and interest';
        if (!payout && !renew && action != 'Record interest')
          throw StateError('Choose a deposit action');
        if (renew &&
            (renewal == null ||
                !_validFinanceDate(renewal).isAfter(date) ||
                renewal.compareTo(deposit['maturity'] as String? ?? day) <=
                    0)) {
          throw StateError('Enter a later renewal maturity');
        }
        final destination =
            bank == null ? null : await _activeFinanceAccount(db, bank);
        if (!reinvest &&
            (payout && principal > 0 || interest > 0 || fee > 0) &&
            (destination == null ||
                destination['type'] != 'Bank account' ||
                accountCurrency(destination) != accountCurrency(deposit))) {
          throw StateError('Choose a bank account in the deposit currency');
        }
        if (action == 'Record interest' && interest == 0)
          throw StateError('Enter the actual interest received');
        final already = await db.query('deposit_events',
            where: "account=? AND day=? AND kind=?",
            whereArgs: [id, day, action]);
        if (already.isNotEmpty)
          throw StateError(
              'This deposit action was already recorded for the date');
        if (interest > 0 &&
            (await db.query('deposit_events',
                    where: 'account=? AND day=? AND interest>0',
                    whereArgs: [id, day]))
                .isNotEmpty) {
          throw StateError(
              'Interest for this deposit was already recorded on that date');
        }
        final movement = payout && principal > 0
            ? await _movement(db, this, deposit, destination!, principal, day,
                "${deposit['name']} principal")
            : null;
        final receiving = reinvest ? deposit : destination;
        final income = interest == 0
            ? null
            : await _financialCharge(db, receiving!, 'Income', interest, day,
                'Deposit interest', "${deposit['name']} interest");
        if (tax + fee > 0)
          await _checkFinanceDebit(db, receiving!, tax + fee, day);
        final charge = tax + fee == 0
            ? null
            : await _financialCharge(db, receiving!, 'Expense', tax + fee, day,
                'Other financial charges', "${deposit['name']} tax and fees");
        if (payout || renew) {
          final newPrincipal =
              principal + (reinvest ? interest - tax - fee : 0);
          await db.update(
              'accounts',
              {
                'fdStatus': payout ? 'Closed' : 'Renewed',
                if (payout) 'archived': 1,
                if (renew) ...{
                  'started': day,
                  'maturity': renewal,
                  'expected': newPrincipal +
                      (deposit['fdMethod'] == 'Manual'
                          ? 0
                          : estimatedDepositInterest(
                              newPrincipal,
                              deposit['fdRate'],
                              date,
                              DateTime.parse(renewal!),
                              deposit['fdMethod'],
                              deposit['fdFrequency'])),
                },
              },
              where: 'id=?',
              whereArgs: [id]);
        }
        await db.insert('deposit_events', {
          'account': id,
          'kind': action,
          'day': day,
          'principal': payout || renew ? principal : 0,
          'interest': interest,
          'tax': tax,
          'fee': fee,
          'maturity': deposit['maturity'],
          'movement': movement,
          'income': income,
          'charge': charge,
          'requestId': token
        });
      }, reschedule: true);
}

DateTime? savingsForecast(List<RowData> history, int remaining, DateTime now) {
  final deposits = history.where((r) => (r['amount'] as int) > 0).toList()
    ..sort((a, b) => (a['day'] as String).compareTo(b['day']));
  if (deposits.length < 2 || remaining <= 0) return null;
  final first = DateTime.parse(deposits.first['day']);
  final elapsed = _calendarDays(first, now);
  if (_calendarDays(first, DateTime.parse(deposits.last['day'])) < 28 ||
      elapsed < 28) return null;
  final net = history
      .where((r) => (r['day'] as String).compareTo(deposits.first['day']) >= 0)
      .fold<int>(0, (sum, r) => sum + (r['amount'] as int));
  if (net <= 0) return null;
  final days =
      (BigInt.from(remaining) * BigInt.from(elapsed) + BigInt.from(net - 1)) ~/
          BigInt.from(net);
  return days > BigInt.from(36500) ? null : shift(now, days.toInt());
}

extension FinancePeriods on Store {
  Future<void> copyBudgetMonth(
          List<RowData> previous, DateTime month, String currency) =>
      write((db) async {
        final start = dayKey(DateTime(month.year, month.month));
        final end = dayKey(DateTime(month.year, month.month + 1, 0));
        final monthKey = start.substring(0, 7);
        final existing = await db.query('budgets',
            where: "month=? AND currency=? AND archived=0 AND period='Monthly'",
            whereArgs: [monthKey, currency]);
        Object? category(RowData row) =>
            row['categoryId'] ??
            rows('categories')
                .where((r) =>
                    r['kind'] == 'Expense' && r['name'] == row['category'])
                .firstOrNull?['id'];
        var copied = 0;
        for (final budget in previous) {
          final scope = category(budget);
          if (existing.any((row) =>
              category(row) == scope &&
              row['subcategory'] == budget['subcategory'])) continue;
          final title = budget['title'] ??
              (isOverallBudget(budget) ? 'Overall budget' : budget['category']);
          final copy = {
            ...budget,
            'month': monthKey,
            'startDay': start,
            'endDay': end,
            'title': title,
            'currency': currency,
            'categoryId': scope,
            'category':
                "${isOverallBudget(budget) ? 'overall' : 'budget'}:${financeRequestToken()}"
          }..remove('id');
          if (scope == null && !isOverallBudget(budget)) continue;
          await db.insert('budgets', copy);
          copied++;
        }
        if (copied == 0)
          throw StateError('The selected month already includes those budgets');
      }, reschedule: true);

  Future<void> closeObligation(int id) => write((db) async {
        final row = await _financeRow(db, 'loans', id);
        final paid = (await db.rawQuery(
                'SELECT COALESCE(SUM(principal),0) AS total FROM repayments WHERE loan=?',
                [id]))
            .single['total'];
        if (row == null || row['principal'] != paid)
          throw StateError('Settle the outstanding principal before closing');
        await db.update('loans', {'closed': 1}, where: 'id=?', whereArgs: [id]);
      }, reschedule: true);
}

typedef FinanceReminder = ({
  int id,
  String title,
  String body,
  String day,
  int minute
});

List<FinanceReminder> financeReminders(
    Map<String, List<RowData>> data, DateTime now) {
  final settings = {
    for (final row in data['settings'] ?? <RowData>[]) row['key']: row['value']
  };
  bool enabled(String category) => settings['finance_notify_$category'] != '0';
  final result = <FinanceReminder>[];
  Iterable<RowData> rows(String table) => data[table] ?? [];
  final day = dayKey(now);
  void add(int id, String title, String body, String date, int minute) {
    if (DateTime.tryParse(date) == null) return;
    result.add((id: id, title: title, body: body, day: date, minute: minute));
  }

  for (final row in rows('recurring')
      .where((r) => r['paused'] == 0 && r['cancelled'] == 0)) {
    final subscription = row['subscription'] == 1;
    final id = row['id'] as int, due = DateTime.parse(row['next']);
    final lead = row['reminderDays'] as int,
        minute = row['reminderMinute'] as int;
    if (lead >= 0 && enabled(subscription ? 'subscriptions' : 'payments')) {
      add(
          1300000000 + id * 2,
          subscription ? 'Subscription renewal' : 'Payment due',
          "${row['name']} | Due ${row['next']}",
          dayKey(shift(due, -lead)),
          minute);
    }
    if (lead >= 0 && enabled('overdue')) {
      add(1300000001 + id * 2, 'Payment overdue', row['name'],
          dayKey(shift(due, 1)), minute);
    }
  }

  for (final row
      in rows('accounts').where((r) => r['archived'] == 0 && r['demo'] != 1)) {
    final id = row['id'] as int;
    final maturity = DateTime.tryParse(row['maturity'] ?? '');
    if (enabled('deposits') &&
        row['type'] == 'Fixed deposit' &&
        maturity != null) {
      final mask = row['fdReminders'] as int? ?? 8;
      for (final (index, days) in [30, 7, 1, 0].indexed) {
        if ((mask & (1 << index)) != 0) {
          add(
              510000000 + id * 4 + index,
              'Fixed deposit maturity',
              "${row['name']} | Matures ${row['maturity']}",
              dayKey(shift(maturity, -days)),
              row['maturityMinute'] ?? 540);
        }
      }
    }
    if (enabled('loans') &&
        row['type'] == 'Credit card' &&
        row['cardDue'] != null) {
      add(1500000000 + id, 'Credit card payment due', row['name'],
          row['cardDue'], 540);
    }
  }
  if (enabled('loans')) {
    for (final row in rows('loans')
        .where((r) => r['closed'] == 0 && (r['reminderDays'] as int) >= 0)) {
      final paid = rows('repayments')
          .where((p) => p['loan'] == row['id'])
          .fold<int>(0, (sum, p) => sum + (p['principal'] as int));
      if (paid >= (row['principal'] as int)) continue;
      final due = DateTime.parse(row['due']);
      add(
          1400000000 + (row['id'] as int),
          row['kind'] == 'Debt'
              ? 'Loan repayment due'
              : 'Money lent repayment due',
          "${row['name']} | Due ${row['due']}",
          dayKey(shift(due, -(row['reminderDays'] as int))),
          540);
    }
  }
  if (enabled('savings')) {
    for (final row in rows('goals').where(
        (r) => r['savingsAccount'] != null && r['savingsReminder'] == 1)) {
      if ((row['current'] as int) >= (row['target'] as int)) continue;
      final date = DateTime(now.year, now.month + 1, 1);
      if (day.compareTo(row['day']) <= 0) {
        add(1450000000 + (row['id'] as int), 'Savings contribution',
            row['name'], dayKey(date), 540);
      }
    }
  }
  return result;
}

List<int> crossedBudgetThresholds(int spent, int allocation, int mask) => [
      for (final (index, threshold) in [75, 90, 100].indexed)
        if (allocation > 0 &&
            (mask & (1 << index)) != 0 &&
            spent * 100 >= threshold * allocation)
          threshold,
    ];

extension _BudgetNotifications on Store {
  Future<void> _notifyBudgetThresholds() async {
    for (final budget in rows('budgets').where((r) => r['archived'] == 0)) {
      final (from, to) = budgetDates(budget);
      if (today.compareTo(from) < 0 || today.compareTo(to) > 0) continue;
      final usage = budgetUsage(budget);
      final thresholds = crossedBudgetThresholds(
          usage.spent, usage.allocation, budget['thresholds']);
      for (final threshold in thresholds) {
        final key =
            "finance_budget_notice:${budget['id']}:$from:$to:$threshold";
        final claimed = await db.transaction((transaction) async {
          await transaction.rawInsert(
              'INSERT OR IGNORE INTO settings(key,value) VALUES (?,?)',
              [key, '1']);
          return (await transaction.rawQuery('SELECT changes() AS count'))
                  .single['count'] ==
              1;
        });
        if (!claimed) continue;
        try {
          await alarms.showBudgetThreshold(
              1600000000 +
                  (budget['id'] as int) * 4 +
                  [75, 90, 100].indexOf(threshold),
              "${budget['title'] ?? budget['category']} budget",
              'Spending reached $threshold% of the current budget.');
        } catch (_) {
          await db.delete('settings', where: 'key=?', whereArgs: [key]);
          rethrow;
        }
      }
    }
  }
}
