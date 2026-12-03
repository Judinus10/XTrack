part of 'store.dart';

const financePeriods = [
  'Today',
  'Yesterday',
  'This Week',
  'Last Week',
  'This Month',
  'Last Month',
  'Last 3 Months',
  'Last 6 Months',
  'This Year',
  'Last Year',
  'Custom Date Range',
];

int financeDayCount(DateTime from, DateTime to) => _calendarDays(from, to);
DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

class FinancePeriod {
  const FinancePeriod(this.start, this.end,
      {this.comparisonStart, this.comparisonEnd});
  final DateTime start, end;
  final DateTime? comparisonStart, comparisonEnd;

  bool contains(String day) =>
      day.compareTo(dayKey(start)) >= 0 && day.compareTo(dayKey(end)) < 0;

  int get days => financeDayCount(start, end);
  FinancePeriod get previous => FinancePeriod(
      comparisonStart ?? shift(start, -days), comparisonEnd ?? start);

  factory FinancePeriod.preset(String key, DateTime date,
      {int firstWeekday = DateTime.monday}) {
    final now = _dateOnly(date), tomorrow = shift(now, 1);
    final week = shift(now, -((now.weekday - firstWeekday) % 7));
    final month = DateTime(now.year, now.month);
    final lastMonth = DateTime(now.year, now.month - 1);
    final year = DateTime(now.year);
    DateTime matchingEnd(DateTime prior, DateTime cap, int count) {
      final aligned = shift(prior, count);
      return aligned.isBefore(cap) ? aligned : cap;
    }

    return switch (key) {
      'Today' => FinancePeriod(now, tomorrow),
      'Yesterday' => FinancePeriod(shift(now, -1), now),
      'This Week' => FinancePeriod(week, tomorrow,
          comparisonStart: shift(week, -7), comparisonEnd: shift(tomorrow, -7)),
      'Last Week' => FinancePeriod(shift(week, -7), week),
      'This Month' => FinancePeriod(month, tomorrow,
          comparisonStart: lastMonth,
          comparisonEnd: matchingEnd(lastMonth, month, now.day)),
      'Last Month' => FinancePeriod(lastMonth, month,
          comparisonStart: DateTime(now.year, now.month - 2),
          comparisonEnd: lastMonth),
      'Last 3 Months' ||
      'Last 6 Months' =>
        _recentMonths(now, key == 'Last 3 Months' ? 3 : 6),
      'This Year' => FinancePeriod(year, tomorrow,
          comparisonStart: DateTime(now.year - 1),
          comparisonEnd: shift(
              DateTime(
                  now.year - 1,
                  now.month,
                  now.day
                      .clamp(1, DateTime(now.year - 1, now.month + 1, 0).day)),
              1)),
      'Last Year' => FinancePeriod(DateTime(now.year - 1), year,
          comparisonStart: DateTime(now.year - 2),
          comparisonEnd: DateTime(now.year - 1)),
      _ => FinancePeriod(month, tomorrow),
    };
  }

  static FinancePeriod _recentMonths(DateTime now, int months) {
    final current = DateTime(now.year, now.month - months + 1);
    final prior = DateTime(current.year, current.month - months);
    final finalMonth = DateTime(now.year, now.month - months);
    final matchedDay = now.day
        .clamp(1, DateTime(finalMonth.year, finalMonth.month + 1, 0).day);
    return FinancePeriod(current, shift(now, 1),
        comparisonStart: prior,
        comparisonEnd:
            shift(DateTime(finalMonth.year, finalMonth.month, matchedDay), 1));
  }
}

class FinanceFilter {
  const FinanceFilter(
      {this.period,
      this.currency,
      this.account,
      this.category,
      this.subcategory,
      this.kind,
      this.tags = const {}});
  final FinancePeriod? period;
  final String? currency, kind;
  final int? account, category, subcategory;
  final Set<String> tags;
}

typedef CashSummary = ({
  int income,
  int expenses,
  int net,
  int dailyExpense,
  double? savingsRate
});
typedef CashPoint = ({String label, int income, int expenses});
typedef CalendarFinanceEvent = ({
  String day,
  String name,
  String kind,
  String source,
  RowData row
});

class FinanceReport {
  FinanceReport(this.store, this.filter) {
    accounts = {
      for (final account in store.rows('accounts'))
        account['id'] as int: account
    };
    byId = {for (final row in store.rows('transactions')) row['id']: row};
    feeCategory = store
        .rows('categories')
        .where((r) => r['name'] == 'Financial' && r['kind'] == 'Expense')
        .firstOrNull?['id'];
    feeSubcategories = {
      for (final row in store.rows('finance_subcategories'))
        if (row['category'] == feeCategory)
          row['name'] as String: row['id'] as int
    };
    final tags = filter.tags.map((tag) => tag.toLowerCase()).toSet();
    records = byId.values.where((row) {
      if (row['demo'] == 1) return false;
      final account = accounts[row['account']];
      if (account == null ||
          (filter.currency != null &&
              store.accountCurrency(account) != filter.currency)) return false;
      if (filter.account != null &&
          row['account'] != filter.account &&
          row['destination'] != filter.account) return false;
      final principalKind = financeKind(row);
      final fee = (row['fee'] as int? ?? 0) > 0;
      if (filter.kind != null &&
          principalKind != filter.kind &&
          !(filter.kind == 'Expense' && fee)) return false;
      if (filter.period != null && !filter.period!.contains(row['day']))
        return false;
      if (tags.isNotEmpty &&
          !financeTags(row).any((tag) => tags.contains(tag.toLowerCase())))
        return false;
      if (filter.category == null && filter.subcategory == null) return true;
      if (fee &&
          _matches(
              feeCategory,
              feeSubcategories[principalKind == 'Withdrawal'
                  ? 'ATM fees'
                  : 'Bank charges'])) return true;
      final original = principalKind == 'Refund' ? byId[row['refundOf']] : row;
      if (original == null) return false;
      final splits = financeSplits(original);
      return (splits.isEmpty ? [original] : splits)
          .any((r) => _matches(r['category'], r['subcategory']));
    }).toList()
      ..sort(compareFinanceTransactions);
  }

  final Store store;
  final FinanceFilter filter;
  late final Map<int, RowData> accounts;
  late final Map<Object?, RowData> byId;
  late final List<RowData> records;
  late final int? feeCategory;
  late final Map<String, int> feeSubcategories;

  bool _matches(Object? category, Object? subcategory) =>
      (filter.category == null || category == filter.category) &&
      (filter.subcategory == null || subcategory == filter.subcategory);

  Iterable<RowData> get outgoing => records
      .where((r) => filter.account == null || r['account'] == filter.account);

  Map<(int?, int?), int> expensesFor(Iterable<RowData> source) =>
      Map.fromEntries(
        store
            .spendingAllocations(source.where((r) =>
                filter.account == null || r['account'] == filter.account))
            .entries
            .where((e) => _matches(e.key.$1, e.key.$2)),
      );

  late final expenses = expensesFor(records);

  CashSummary summarize(Iterable<RowData> source, int days) {
    final visible = source
        .where((r) => filter.account == null || r['account'] == filter.account);
    final income = financeTotal(visible, 'Income');
    final spending = filter.category == null && filter.subcategory == null
        ? financeTotal(visible, 'Expense')
        : expensesFor(visible).values.fold<int>(0, (a, b) => a + b);
    return (
      income: income,
      expenses: spending,
      net: income - spending,
      dailyExpense: days <= 0 ? 0 : (spending / days).round(),
      savingsRate: income == 0 ? null : (income - spending) * 100 / income
    );
  }

  CashSummary get summary => summarize(records, filter.period?.days ?? 0);

  Map<int?, int> get incomeSources {
    final totals = <int?, int>{};
    for (final row in outgoing.where((r) => financeKind(r) == 'Income')) {
      totals.update(
          row['category'], (previous) => previous + (row['amount'] as int),
          ifAbsent: () => row['amount']);
    }
    return totals;
  }

  List<CashPoint> cashPoints(FinancePeriod period, {String? grouping}) {
    if (period.days == 1 && grouping == null) {
      final buckets = List.generate(25, (_) => <RowData>[]);
      for (final row in records) {
        if (!period.contains(row['day'])) continue;
        final minute = row['minute'] as int?;
        buckets[minute == null ? 24 : minute ~/ 60].add(row);
      }
      return [
        for (final (index, items) in buckets.indexed)
          if (items.isNotEmpty || index < 24)
            _point(
                index == 24
                    ? 'No time'
                    : '${index.toString().padLeft(2, '0')}:00',
                items)
      ];
    }
    final monthly = grouping == 'Monthly' ||
        period.days > 366 ||
        (grouping == null && period.days > 62);
    final monthsPerPoint = period.days > 5479
        ? 12
        : period.days > 1826
            ? 3
            : 1;
    final stride = grouping == 'Weekly' ||
            period.days > 120 ||
            (grouping == null && period.days > 14)
        ? 7
        : 1;
    final output = <CashPoint>[];
    var cursor = period.start;
    final ascending = records.reversed.toList();
    var index = 0;
    while (cursor.isBefore(period.end)) {
      final next = monthly
          ? DateTime(cursor.year, cursor.month + monthsPerPoint)
          : shift(cursor, stride);
      final end = next.isAfter(period.end) ? period.end : next;
      final from = dayKey(cursor), to = dayKey(end);
      while (index < ascending.length &&
          (ascending[index]['day'] as String).compareTo(from) < 0) {
        index++;
      }
      final first = index;
      while (index < ascending.length &&
          (ascending[index]['day'] as String).compareTo(to) < 0) {
        index++;
      }
      output.add(_point(
          monthsPerPoint == 12
              ? from.substring(0, 4)
              : monthly
                  ? from.substring(0, 7)
                  : from.substring(5),
          ascending.getRange(first, index)));
      cursor = end;
    }
    return output;
  }

  CashPoint _point(String label, Iterable<RowData> values) {
    final result = summarize(values, 0);
    return (label: label, income: result.income, expenses: result.expenses);
  }

  ({String day, int amount})? get highestSpendingDay {
    final daily = <String, List<RowData>>{};
    for (final row in outgoing) {
      daily.putIfAbsent(row['day'], () => []).add(row);
    }
    ({String day, int amount})? largest;
    for (final entry in daily.entries) {
      final amount = summarize(entry.value, 1).expenses;
      if (amount > 0 && (largest == null || amount > largest.amount)) {
        largest = (day: entry.key, amount: amount);
      }
    }
    return largest;
  }

  Map<String, int> get accountMovements {
    final id = filter.account;
    if (id == null) return {};
    final entries = store.ledger.where((r) =>
        r['account_id'] == id &&
        (filter.period == null || filter.period!.contains(r['day'])));
    var incoming = 0,
        outgoingTotal = 0,
        received = 0,
        sent = 0,
        adjustments = 0;
    for (final entry in entries) {
      final amount = entry['delta'] as int;
      if (amount >= 0) {
        incoming += amount;
      } else {
        outgoingTotal -= amount;
      }
      final row = byId[entry['tx']];
      if (row == null) continue;
      if (financeMovements.contains(financeKind(row))) {
        if (row['destination'] == id) received += row['amount'] as int;
        if (row['account'] == id) sent += row['amount'] as int;
      } else if (financeKind(row) == 'Balance adjustment') {
        adjustments += amount;
      }
    }
    return {
      'All inflows': incoming,
      'All outflows': outgoingTotal,
      'Transfers received': received,
      'Transfers sent': sent,
      'Net adjustments': adjustments
    };
  }
}

int compareFinanceTransactions(RowData a, RowData b) {
  final day = (b['day'] as String).compareTo(a['day']);
  if (day != 0) return day;
  final minute =
      (b['minute'] as int? ?? -1).compareTo(a['minute'] as int? ?? -1);
  return minute == 0 ? (b['id'] as int).compareTo(a['id'] as int) : minute;
}

extension FinanceReports on Store {
  bool get privacyMode => pref('hidden', '0') == '1';

  int get financeWeekStart => pref('finance_week', 'Monday') == 'Sunday'
      ? DateTime.sunday
      : DateTime.monday;

  int get budgetCycleStart =>
      (int.tryParse(pref('finance_budget_start', '1')) ?? 1).clamp(1, 28);

  FinancePeriod budgetCycle(DateTime month) => FinancePeriod(
      DateTime(month.year, month.month, budgetCycleStart),
      DateTime(month.year, month.month + 1, budgetCycleStart));

  List<String> get reportCurrencies => {
        pref('currency', 'LKR'),
        for (final account in rows('accounts').where((a) => a['demo'] != 1))
          accountCurrency(account),
        for (final row in rows('finance_snapshots')) row['currency'] as String,
      }.toList();

  Future<void> _recordFinanceSnapshot() async {
    if (rows('accounts').every((a) => a['demo'] == 1)) return;
    final existing = {
      for (final r in rows('finance_snapshots').where((r) => r['day'] == today))
        r['currency']: r
    };
    final changes = <RowData>[];
    for (final currency in reportCurrencies) {
      final unitExists = rows('accounts')
          .any((a) => a['demo'] != 1 && accountCurrency(a) == currency);
      if (!unitExists && currency != pref('currency', 'LKR')) continue;
      final totals = financeTotals(currency: currency);
      if (existing[currency]?['assets'] == totals.assets &&
          existing[currency]?['liabilities'] == totals.liabilities) continue;
      changes.add({
        'day': today,
        'currency': currency,
        'assets': totals.assets,
        'liabilities': totals.liabilities
      });
    }
    if (changes.isEmpty) return;
    await db.transaction((t) async {
      for (final snapshot in changes) {
        await t.insert('finance_snapshots', snapshot,
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    data['finance_snapshots'] = [
      ...rows('finance_snapshots').where((r) => !changes
          .any((c) => c['day'] == r['day'] && c['currency'] == r['currency'])),
      ...changes
    ];
  }

  List<RowData> financeSnapshots(String currency, FinancePeriod period) =>
      rows('finance_snapshots')
          .where((r) => r['currency'] == currency && period.contains(r['day']))
          .toList()
        ..sort((a, b) => (a['day'] as String).compareTo(b['day']));

  List<({String day, int amount})> accountBalanceTrend(
      RowData account, FinancePeriod period) {
    final activity = ledger
        .where((r) => r['account_id'] == account['id'])
        .toList()
      ..sort((a, b) => (a['day'] as String).compareTo(b['day']));
    final created = account['created'] as String?;
    final ledgerStart = activity.firstOrNull?['day'] as String?;
    final first = created == null ||
            (ledgerStart != null && ledgerStart.compareTo(created) < 0)
        ? ledgerStart
        : created;
    if (first == null) return [];
    final output = <({String day, int amount})>[];
    var balance = account['opening'] as int, index = 0;
    var end = DateTime(period.start.year, period.start.month + 1, 0);
    final last = dayKey(shift(period.end, -1));
    do {
      final when = dayKey(end).compareTo(last) > 0 ? last : dayKey(end);
      while (index < activity.length &&
          (activity[index]['day'] as String).compareTo(when) <= 0) {
        balance += activity[index]['delta'] as int;
        index++;
      }
      if (when.compareTo(first) >= 0) output.add((day: when, amount: balance));
      if (when == last) break;
      end = DateTime(end.year, end.month + 2, 0);
    } while (true);
    return output;
  }

  List<String> get knownFinanceTags {
    final unique = <String, String>{};
    final saved =
        (jsonDecode(pref('finance_tags', '[]')) as List).whereType<String>();
    for (final tag in [
      ...saved,
      for (final r in rows('transactions')) ...financeTags(r)
    ]) {
      unique.putIfAbsent(tag.toLowerCase(), () => tag);
    }
    return unique.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Future<void> updateFinanceTag({String? existing, String? replacement}) =>
      write((t) async {
        final next = replacement?.trim();
        if (next != null &&
            (next.isEmpty || next.length > 80 || next.contains(','))) {
          throw StateError('Enter a tag of 1 to 80 characters without commas');
        }
        final prior = existing?.toLowerCase();
        List<String> update(Iterable<String> values) {
          final result = <String, String>{};
          for (final value in values) {
            final changed = value.toLowerCase() == prior ? next : value;
            if (changed != null)
              result.putIfAbsent(changed.toLowerCase(), () => changed);
          }
          return result.values.toList();
        }

        final saved = update(knownFinanceTags);
        if (next != null &&
            !saved.any((tag) => tag.toLowerCase() == next.toLowerCase()))
          saved.add(next);
        if (prior != null) {
          for (final row in await t.query('transactions')) {
            final tags = financeTags(row);
            if (tags.any((tag) => tag.toLowerCase() == prior)) {
              await t.update('transactions', {'tags': jsonEncode(update(tags))},
                  where: 'id=?', whereArgs: [row['id']]);
            }
          }
          for (final row in await t.query('finance_templates')) {
            final sample = Map<String, Object?>.from(
                jsonDecode(row['sample'] as String) as Map);
            sample['tags'] = jsonEncode(update(financeTags(sample)));
            await t.update('finance_templates', {'sample': jsonEncode(sample)},
                where: 'id=?', whereArgs: [row['id']]);
          }
        }
        await t.insert(
            'settings', {'key': 'finance_tags', 'value': jsonEncode(saved)},
            conflictAlgorithm: ConflictAlgorithm.replace);
      });

  List<CalendarFinanceEvent> financialCalendar(FinancePeriod period) {
    final output = <CalendarFinanceEvent>[];
    void add(String? day, String kind, String source, RowData row) {
      if (day == null || !period.contains(day)) return;
      output.add((
        day: day,
        name: row['name'] ?? row['description'] ?? kind,
        kind: kind,
        source: source,
        row: row
      ));
    }

    for (final row in rows('transactions').where((r) => r['demo'] != 1)) {
      add(row['day'], financeKind(row), 'Recorded', row);
    }
    for (final row in rows('recurring')
        .where((r) => r['paused'] == 0 && r['cancelled'] == 0)) {
      var next = DateTime.parse(row['next']);
      while (next.isBefore(period.end)) {
        add(
            dayKey(next),
            row['subscription'] == 1
                ? 'Subscription renewal'
                : row['kind'] == 'Income'
                    ? 'Expected income'
                    : 'Upcoming bill',
            'Scheduled',
            row);
        next = nextPaymentDate(
            next, row['frequency'], row['anchor'], row['intervalDays']);
      }
    }
    for (final row in rows('accounts')
        .where((r) => r['archived'] == 0 && r['demo'] != 1)) {
      if (row['type'] == 'Fixed deposit')
        add(row['maturity'], 'Fixed deposit maturity', 'Scheduled', row);
      if (row['type'] == 'Credit card')
        add(row['cardDue'], 'Credit card due', 'Scheduled', row);
    }
    for (final row
        in rows('loans').where((r) => r['closed'] == 0 && outstanding(r) > 0)) {
      add(
          row['due'],
          row['kind'] == 'Debt' ? 'Loan repayment due' : 'Receivable due',
          'Scheduled',
          row);
    }
    for (final row in rows('goals')
        .where((r) => r['savingsAccount'] != null && r['demo'] != 1)) {
      add(row['day'], 'Savings goal target', 'Scheduled', row);
      if (row['savingsReminder'] == 1 && row['current'] < row['target']) {
        var month = DateTime(period.start.year, period.start.month);
        while (month.isBefore(period.end)) {
          final day = dayKey(month);
          if (day.compareTo(today) >= 0 && day.compareTo(row['day']) <= 0) {
            add(day, 'Savings contribution reminder', 'Scheduled', row);
          }
          month = DateTime(month.year, month.month + 1);
        }
      }
    }
    return output..sort((a, b) => a.day.compareTo(b.day));
  }
}
