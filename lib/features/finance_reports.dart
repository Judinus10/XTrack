part of '../main.dart';

const _reportTabs = [
  'Cash flow',
  'Spending',
  'Income',
  'Accounts',
  'Budgets',
  'Savings',
  'Net worth',
  'Deposits',
  'Debts'
];

String _reportCategory(Store s, int? id) {
  final row = s.rows('categories').where((r) => r['id'] == id).firstOrNull;
  return row == null ? 'Uncategorized' : _categoryName(row);
}

String _reportPercent(Store s, double? value) => s.privacyMode
    ? 'Hidden'
    : value == null || !value.isFinite
        ? 'Unavailable'
        : '${value.toStringAsFixed(1)}%';

Widget _reportPrivacyButton(BuildContext c, Store s) => IconButton(
      tooltip:
          s.privacyMode ? 'Reveal financial amounts' : 'Hide financial amounts',
      icon: Icon(s.privacyMode
          ? Icons.visibility_off_outlined
          : Icons.visibility_outlined),
      onPressed: () =>
          guard(c, () => s.setting('hidden', s.privacyMode ? '0' : '1')),
    );

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage(
      {super.key, this.initialTab = 'Cash flow', this.initialAccount});
  final String initialTab;
  final int? initialAccount;
  @override
  ConsumerState<ReportsPage> createState() => _ReportsState();
}

class _ReportsState extends ConsumerState<ReportsPage> {
  String preset = 'This Month', grouping = 'Auto', depositStatus = 'All';
  String? unit, kind, institution;
  late String tab = widget.initialTab;
  late int? account = widget.initialAccount;
  int? category, subcategory;
  DateTimeRange? custom;
  final tags = <String>{};

  FinanceFilter makeFilter(FinancePeriod period, String currency) =>
      FinanceFilter(
        period: period,
        currency: currency,
        account: account,
        category: category,
        subcategory: subcategory,
        kind: kind,
        tags: {...tags},
      );

  Future<void> choosePeriod(BuildContext c, String? selection) async {
    if (selection == null) return;
    if (selection != 'Custom Date Range') {
      setState(() => preset = selection);
      return;
    }
    final chosen = await showDateRangePicker(
        context: c,
        firstDate: DateTime(1900),
        lastDate: DateTime.now(),
        initialDateRange: custom);
    if (mounted && chosen != null)
      setState(() {
        custom = chosen;
        preset = selection;
      });
  }

  void drill(BuildContext c, FinanceReport report,
          {int? category, int? subcategory, String? kind}) =>
      open(
          c,
          TransactionsPage(
              initial: FinanceFilter(
                  period: report.filter.period,
                  account: report.filter.account,
                  currency: report.filter.currency,
                  category: category ?? report.filter.category,
                  subcategory: subcategory ?? report.filter.subcategory,
                  kind: kind ?? report.filter.kind,
                  tags: report.filter.tags)));

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    final accountRows =
        s.rows('accounts').where((r) => r['demo'] != 1).toList();
    final selected = accountRows.where((r) => r['id'] == account).firstOrNull;
    final currency = selected == null
        ? (s.reportCurrencies.contains(unit)
            ? unit!
            : s.pref('currency', 'LKR'))
        : s.accountCurrency(selected);
    final dates = preset == 'Custom Date Range' ? custom : null;
    final period = dates == null
        ? FinancePeriod.preset(preset, DateTime.now(),
            firstWeekday: s.financeWeekStart)
        : FinancePeriod(dates.start, shift(dates.end, 1));
    final report = FinanceReport(s, makeFilter(period, currency));
    final previous = FinanceReport(s, makeFilter(period.previous, currency));
    final labels = s.knownFinanceTags;
    final amountSections = <Widget>[
      ...switch (tab) {
        'Spending' => spending(c, s, report, previous, period, currency),
        'Income' => income(c, s, report, period, currency),
        'Accounts' => accountAnalysis(c, s, period, currency, selected),
        'Budgets' => _reportBudgets(c, s, period, currency),
        'Savings' => _reportSavings(c, s, period, currency),
        'Net worth' => _reportNetWorth(c, s, period, currency),
        'Deposits' => deposits(c, s, period, currency),
        'Debts' => _reportDebts(c, s, period, currency),
        _ => cashFlowAnalysis(c, s, report, previous, period, currency),
      },
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Finance reports'), actions: [
        _reportPrivacyButton(c, s),
        IconButton(
            tooltip: 'Financial calendar',
            icon: const Icon(Icons.calendar_month_outlined),
            onPressed: () => open(c, const _FinancialCalendar())),
        IconButton(
            tooltip: 'Export reports',
            icon: const Icon(Icons.file_download_outlined),
            onPressed: () =>
                open(c, _FinanceExportPage(makeFilter(period, currency)))),
      ]),
      body: SafeArea(
          child: feed([
        Row(children: [
          Expanded(
              child: DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Period'),
                  value: preset,
                  isExpanded: true,
                  items: [
                    for (final p in financePeriods)
                      DropdownMenuItem(
                          value: p,
                          child: Text(p, overflow: TextOverflow.ellipsis))
                  ],
                  onChanged: (value) => choosePeriod(c, value))),
          if (preset == 'Custom Date Range')
            IconButton(
                tooltip: 'Edit date range',
                icon: const Icon(Icons.date_range),
                onPressed: () => choosePeriod(c, preset)),
        ]),
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
                '${dayKey(period.start)} to ${dayKey(shift(period.end, -1))} | $currency')),
        if (['Accounts', 'Cash flow', 'Spending', 'Income'].contains(tab))
          ExpansionTile(title: const Text('Report filters'), children: [
            if (s.reportCurrencies.length > 1)
              DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Currency'),
                  value: currency,
                  items: [
                    for (final item in s.reportCurrencies)
                      DropdownMenuItem(value: item, child: Text(item))
                  ],
                  onChanged: (value) => setState(() {
                        unit = value;
                        account = null;
                      })),
            _financePicker('Account', accountRows, account,
                (value) => setState(() => account = value),
                optional: true, none: 'All accounts'),
            if (tab != 'Accounts') ...[
              _financePicker(
                  'Category',
                  s.rows('categories'),
                  category,
                  (value) => setState(() {
                        category = value;
                        subcategory = null;
                      }),
                  optional: true,
                  none: 'All categories'),
              if (category != null)
                _financePicker(
                    'Subcategory',
                    s
                        .rows('finance_subcategories')
                        .where((r) => r['category'] == category)
                        .toList(),
                    subcategory,
                    (value) => setState(() => subcategory = value),
                    optional: true,
                    none: 'Entire category'),
              DropdownButtonFormField<String>(
                  decoration:
                      const InputDecoration(labelText: 'Transaction type'),
                  value: kind ?? 'All',
                  isExpanded: true,
                  items: [
                    for (final name in ['All', ...financeKinds])
                      DropdownMenuItem(value: name, child: Text(name))
                  ],
                  onChanged: (value) =>
                      setState(() => kind = value == 'All' ? null : value)),
              if (labels.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('Match any selected tag'),
                Wrap(spacing: 8, children: [
                  for (final name in labels)
                    FilterChip(
                        label: Text(name),
                        selected: tags.contains(name),
                        onSelected: (checked) => setState(
                            () => checked ? tags.add(name) : tags.remove(name)))
                ]),
              ],
            ],
          ])
        else if (s.reportCurrencies.length > 1)
          DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: 'Currency'),
              value: currency,
              items: [
                for (final item in s.reportCurrencies)
                  DropdownMenuItem(value: item, child: Text(item))
              ],
              onChanged: (value) => setState(() {
                    unit = value;
                    account = null;
                  })),
        filters(_reportTabs, tab, (value) => setState(() => tab = value)),
        if (s.privacyMode)
          panel(c, [note('Financial amounts and charts are hidden.')])
        else
          ...amountSections,
        if (['Cash flow', 'Spending', 'Income'].contains(tab))
          panel(c, [
            heading('Matching transactions',
                action: link('View records', () => drill(c, report))),
            if (report.records.isEmpty) note('No records match these filters.'),
            for (final row in report.records.take(5))
              _transactionTile(c, s, row, accountId: account)
          ]),
      ])),
    );
  }

  List<Widget> cashFlowAnalysis(BuildContext c, Store s, FinanceReport report,
      FinanceReport previous, FinancePeriod period, String currency) {
    final value = report.summary, prior = previous.summary;
    String money(int amount) => s.money(amount, currency: currency);
    return [
      metricGrid(c, {
        'Recorded income': money(value.income),
        'Net expenses': money(value.expenses),
        'Income less expenses': money(value.net),
        'Average daily expense': money(value.dailyExpense),
        'Savings rate': _reportPercent(s, value.savingsRate)
      }),
      panel(c, [
        heading('Recorded cash flow'),
        _cashBars(
            s,
            report.cashPoints(period,
                grouping: const ['This Week', 'Last Week'].contains(preset)
                    ? 'Daily'
                    : null),
            currency),
        note(
            'Income and net expenses include recorded interest, fees and refunds. Internal movements and loan principal have their own account activity.'),
        if (value.savingsRate == null)
          note('Savings rate requires recorded income.'),
      ]),
      panel(c, [
        heading('Previous period'),
        Text(
            '${dayKey(period.previous.start)} to ${dayKey(shift(period.previous.end, -1))}'),
        if (previous.records.isEmpty)
          note('No prior records for this comparison.')
        else ...[
          Text(
              'Income ${money(prior.income)} | Change ${money(value.income - prior.income)}'),
          Text(
              'Expenses ${money(prior.expenses)} | Change ${money(value.expenses - prior.expenses)}'),
          Text(
              'Net ${money(prior.net)} | Change ${money(value.net - prior.net)}'),
        ],
      ]),
    ];
  }

  List<Widget> spending(BuildContext c, Store s, FinanceReport report,
      FinanceReport previous, FinancePeriod period, String currency) {
    final groups = _groupExpenses(report.expenses);
    final sorted = groups.entries.where((r) => r.value != 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final prior = _groupExpenses(previous.expenses);
    final lastMonth = FinanceReport(
        s,
        makeFilter(
            FinancePeriod.preset(
                'Last Month', period.end.subtract(const Duration(hours: 1))),
            currency));
    final high = report.highestSpendingDay;
    final detail = report.summary;
    final monthCount = (period.end.year - period.start.year) * 12 +
        period.end.month -
        period.start.month +
        (period.end.day == 1 ? 0 : 1);
    return [
      metricGrid(c, {
        'Net expenses': s.money(detail.expenses, currency: currency),
        'Average daily expense':
            s.money(detail.dailyExpense, currency: currency),
        'Average per calendar month shown': s.money(
            (detail.expenses / (monthCount.clamp(1, 9999))).round(),
            currency: currency),
        'Previous calendar month':
            s.money(lastMonth.summary.expenses, currency: currency),
        if (high != null)
          'Highest spending day (${high.day})':
              s.money(high.amount, currency: currency)
      }),
      panel(c, [
        heading('Spending trend'),
        DropdownButton<String>(
            value: grouping,
            items: [
              for (final name in ['Auto', 'Daily', 'Weekly', 'Monthly'])
                DropdownMenuItem(value: name, child: Text(name))
            ],
            onChanged: (v) => setState(() => grouping = v ?? 'Auto')),
        _cashBars(
            s,
            report.cashPoints(period,
                grouping: grouping == 'Auto' ? null : grouping),
            currency,
            expenseOnly: true),
        if (period.days > 120)
          note(
              'Long date ranges are grouped into wider intervals for readability.')
      ]),
      panel(c, [
        heading('Expense categories'),
        if (sorted.isEmpty) note('No expense allocations in this period.'),
        for (final entry in sorted)
          ExpansionTile(
              tilePadding: EdgeInsets.zero,
              leading: const Icon(Icons.pie_chart_outline),
              title: Text(_reportCategory(s, entry.key)),
              subtitle: Text('${s.money(entry.value, currency: currency)}'
                  '${detail.expenses > 0 ? ' | ${_reportPercent(s, entry.value * 100 / detail.expenses)} of net expenses' : ''}'
                  '${previous.records.isEmpty ? '' : ' | Change ${s.money(entry.value - (prior[entry.key] ?? 0), currency: currency)}'}'),
              children: [
                if (entry.value > 0)
                  meter(entry.value /
                      (sorted.first.value > 0
                          ? sorted.first.value
                          : entry.value)),
                for (final item in report.expenses.entries.where((e) =>
                    e.key.$1 == entry.key && e.key.$2 != null && e.value != 0))
                  ListTile(
                      title:
                          Text(label(s, 'finance_subcategories', item.key.$2)),
                      subtitle: Text(s.money(item.value, currency: currency)),
                      onTap: () => drill(c, report,
                          category: entry.key, subcategory: item.key.$2)),
                link('View category transactions',
                    () => drill(c, report, category: entry.key)),
              ]),
        if (report.records.any((row) => financeKind(row) == 'Refund'))
          note(
              'Refunds reduce spending on the refund date. Refunds on split expenses offset allocations in entry order.'),
      ]),
    ];
  }

  List<Widget> income(BuildContext c, Store s, FinanceReport report,
      FinancePeriod period, String currency) {
    final sources = report.incomeSources.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final monthly = report.cashPoints(period, grouping: 'Monthly');
    final from = dayKey(period.start).substring(0, 7),
        to = dayKey(shift(period.end, -1)).substring(0, 7);
    final planned = s
        .rows('finance_plans')
        .where((row) =>
            row['currency'] == currency &&
            (row['month'] as String).compareTo(from) >= 0 &&
            (row['month'] as String).compareTo(to) <= 0)
        .toList();
    return [
      panel(c, [
        heading('Monthly recorded income'),
        _cashBars(s, monthly, currency, incomeOnly: true),
        if (planned.isNotEmpty)
          note(
              'Expected income in full monthly plans ${s.money(planned.fold<int>(0, (sum, row) => sum + (row['income'] as int)), currency: currency)}')
      ]),
      panel(c, [
        heading('Income sources'),
        if (sources.isEmpty) note('No recorded income in this period.'),
        for (final entry in sources) ...[
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_reportCategory(s, entry.key)),
              subtitle: Text(
                  '${s.money(entry.value, currency: currency)} | ${_reportPercent(s, entry.value * 100 / report.summary.income)}'),
              onTap: () =>
                  drill(c, report, category: entry.key, kind: 'Income')),
          meter(entry.value / report.summary.income),
        ],
      ]),
    ];
  }

  List<Widget> accountAnalysis(BuildContext c, Store s, FinancePeriod period,
      String currency, RowData? row) {
    if (row == null)
      return [
        panel(c, [
          note(
              'Choose an account to see its inflows, outflows and ledger balances.'),
          ...s.rows('accounts').where((r) => r['demo'] != 1).map((r) =>
              ListTile(
                  title: Text(r['name']),
                  subtitle: Text(r['type']),
                  onTap: () => setState(() => account = r['id'])))
        ])
      ];
    final report = FinanceReport(s,
        FinanceFilter(period: period, currency: currency, account: row['id']));
    return [
      metricGrid(c, {
        'Recorded opening balance': s.money(row['opening'], currency: currency),
        'Current balance': s.money(s.balance(row), currency: currency),
        for (final item in report.accountMovements.entries)
          item.key: s.money(item.value, currency: currency),
        'Recorded income': s.money(report.summary.income, currency: currency),
        'Net expenses': s.money(report.summary.expenses, currency: currency),
      }),
      panel(c, [
        heading('Ledger balance over time',
            action: link('Account details', () => open(c, AccountDetail(row)))),
        _moneyLine(s, s.accountBalanceTrend(row, period), currency),
        if (row['created'] == null)
          note(
              'History begins with the first known ledger activity for this account.'),
        link('View account transactions', () => drill(c, report)),
      ]),
    ];
  }

  List<Widget> deposits(
      BuildContext c, Store s, FinancePeriod period, String currency) {
    final all = s.rows('accounts').where((r) =>
        r['type'] == 'Fixed deposit' &&
        r['demo'] != 1 &&
        s.accountCurrency(r) == currency);
    final institutions = {
      for (final row in all)
        if ((row['bank'] as String? ?? '').isNotEmpty) row['bank'] as String
    }.toList()
      ..sort();
    final rows = all
        .where((r) =>
            (institution == null || r['bank'] == institution) &&
            (depositStatus == 'All' ||
                _depositReportStatus(r) == depositStatus))
        .toList();
    final active = rows.where((r) => r['archived'] == 0);
    final events = s.rows('deposit_events').where((e) =>
        period.contains(e['day']) && rows.any((r) => r['id'] == e['account']));
    final spread = <String, int>{};
    for (final row in active) {
      final name = (row['bank'] as String? ?? '').isEmpty
          ? 'Unspecified'
          : row['bank'] as String;
      spread.update(name, (v) => v + s.balance(row),
          ifAbsent: () => s.balance(row));
    }
    final interest = s.transactionsInCurrency(currency).where((r) =>
        r['demo'] != 1 &&
        financeKind(r) == 'Income' &&
        period.contains(r['day']) &&
        label(s, 'categories', r['category']) == 'Deposit interest');
    final actual = institution == null && depositStatus == 'All'
        ? interest.fold<int>(0, (sum, row) => sum + (row['amount'] as int))
        : events.fold<int>(0, (sum, row) => sum + (row['interest'] as int));
    return [
      panel(c, [
        heading('Deposit filters',
            action: link('Manage', () => open(c, const FixedDepositsPage()))),
        DropdownButtonFormField<String>(
            value: institutions.contains(institution) ? institution : null,
            decoration: const InputDecoration(labelText: 'Institution'),
            isExpanded: true,
            items: [
              const DropdownMenuItem<String>(child: Text('All institutions')),
              for (final name in institutions)
                DropdownMenuItem(value: name, child: Text(name))
            ],
            onChanged: (value) => setState(() => institution = value)),
        filters(['All', 'Active', 'Matured', 'Renewed', 'Closed'],
            depositStatus, (v) => setState(() => depositStatus = v))
      ]),
      metricGrid(c, {
        'Active principal': s.money(
            active.fold<int>(0, (sum, row) => sum + s.balance(row)),
            currency: currency),
        'Estimated maturity proceeds': s.money(
            active.fold<int>(
                0,
                (sum, row) =>
                    sum + (row['expected'] as int? ?? s.balance(row))),
            currency: currency),
        'Actual interest received': s.money(actual, currency: currency),
      }),
      panel(c, [
        heading('Principal by institution'),
        if (spread.isEmpty)
          note('No active fixed deposits match these filters.'),
        for (final e in spread.entries)
          ListTile(
              title: Text(e.key),
              subtitle: Text(s.money(e.value, currency: currency)))
      ]),
      panel(c, [
        heading('Maturities and renewals'),
        for (final r in [...rows]..sort((a, b) =>
            (a['maturity'] as String? ?? '9999')
                .compareTo(b['maturity'] as String? ?? '9999')))
          ListTile(
              title: Text(r['name']),
              subtitle: Text(
                  '${_depositReportStatus(r)} | ${r['maturity'] ?? 'No maturity date'}'),
              onTap: () => open(c, AccountDetail(r))),
        for (final event
            in events.where((e) => (e['kind'] as String).startsWith('Renew')))
          ListTile(
              title: Text(label(s, 'accounts', event['account'])),
              subtitle: Text("${event['day']} | ${event['kind']}")),
      ]),
    ];
  }
}

Map<int?, int> _groupExpenses(Map<(int?, int?), int> allocations) {
  final grouped = <int?, int>{};
  for (final e in allocations.entries) {
    grouped.update(e.key.$1, (amount) => amount + e.value,
        ifAbsent: () => e.value);
  }
  return grouped;
}

String _depositReportStatus(RowData row) => row['archived'] == 1
    ? 'Closed'
    : (row['maturity'] as String? ?? '9999').compareTo(today) <= 0
        ? 'Matured'
        : row['fdStatus'] == 'Renewed'
            ? 'Renewed'
            : 'Active';

Widget _cashBars(Store s, List<CashPoint> points, String currency,
    {bool expenseOnly = false,
    bool incomeOnly = false,
    String incomeLabel = 'Income'}) {
  if (s.privacyMode) return note('Financial amounts are hidden.');
  if (points.isEmpty ||
      points.every((p) =>
          (expenseOnly || p.income == 0) && (incomeOnly || p.expenses == 0))) {
    return note('No recorded amounts for this period.');
  }
  final chart = bars([
    for (final p in points) p.label
  ], [
    if (!expenseOnly) [for (final p in points) p.income / 100],
    if (!incomeOnly) [for (final p in points) p.expenses / 100],
  ], [
    if (!expenseOnly) '$incomeLabel ($currency)',
    if (!incomeOnly) 'Expenses ($currency)'
  ], [
    if (!expenseOnly) green,
    if (!incomeOnly) red
  ]);
  if (points.length <= 8) return chart;
  return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
              width:
                  (points.length * 58.0).clamp(box.maxWidth, double.infinity),
              child: chart)));
}

Widget _moneyLine(
    Store s, List<({String day, int amount})> samples, String currency) {
  if (s.privacyMode) return note('Financial amounts are hidden.');
  if (samples.isEmpty)
    return note('There are no recorded balances for this period.');
  if (samples.length == 1)
    return note(
        '${samples.single.day} | ${s.money(samples.single.amount, currency: currency)}');
  final step = (samples.length / 5).ceil();
  final labels = [
    for (final (i, r) in samples.indexed)
      i % step == 0 || i == samples.length - 1 ? r.day.substring(5) : ''
  ];
  return SizedBox(
      height: 170,
      child: LineChart(LineChartData(
          minX: 0,
          maxX: (samples.length - 1).toDouble(),
          titlesData: axis(labels),
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          lineBarsData: [
            LineChartBarData(
                color: green,
                barWidth: 2,
                dotData: FlDotData(show: samples.length < 16),
                spots: [
                  for (final (i, r) in samples.indexed)
                    FlSpot(i.toDouble(), r.amount / 100)
                ])
          ])));
}

Iterable<RowData> _reportBudgetRows(
        Store s, FinancePeriod period, String currency) =>
    s.rows('budgets').where((r) {
      final (start, end) = budgetDates(r);
      return r['currency'] == currency &&
          r['archived'] == 0 &&
          start.compareTo(dayKey(period.end)) < 0 &&
          end.compareTo(dayKey(period.start)) >= 0;
    });

List<Widget> _reportBudgets(
    BuildContext c, Store s, FinancePeriod period, String currency) {
  final current = _reportBudgetRows(s, period, currency).toList();
  final prior = _reportBudgetRows(s, period.previous, currency);
  return [
    panel(c, [
      heading('Budget performance',
          action: link('Manage budgets', () => open(c, const _BudgetsPage()))),
      note(
          'Each result uses its full budget period, including any rollover. Category limits may be subdivisions of an overall budget.'),
      if (current.isEmpty) note('No budgets overlap the report period.'),
      for (final item in current) ...[
        Builder(builder: (_) {
          final value = s.budgetUsage(item), dates = budgetDates(item);
          final ratio = value.spent / value.allocation;
          return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item['title'] ?? item['category']),
              subtitle: Text('${dates.$1} to ${dates.$2}\n'
                  '${s.money(value.spent, currency: currency)} of ${s.money(value.allocation, currency: currency)} | ${_reportPercent(s, ratio * 100)}\n'
                  '${s.money(value.remaining.abs(), currency: currency)} ${value.remaining < 0 ? 'overspent' : 'remaining'}'),
              isThreeLine: true,
              leading: Icon(
                  value.remaining < 0
                      ? Icons.warning_amber
                      : Icons.check_circle_outline,
                  color: value.remaining < 0 ? red : green),
              onTap: () => open(
                  c,
                  _BudgetsPage(
                      initialCurrency: currency,
                      initialMonth: DateTime.parse(dates.$1),
                      initialBudget: item['id'])));
        }),
      ]
    ]),
    panel(c, [
      heading('Previous-period budgets'),
      if (prior.isEmpty) note('No overlapping budgets in the previous period.'),
      for (final item in prior)
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(item['title'] ?? item['category']),
            subtitle: Text(
                'Spent ${s.money(s.budgetUsage(item).spent, currency: currency)}')),
    ]),
  ];
}

List<Widget> _reportSavings(
    BuildContext c, Store s, FinancePeriod period, String currency) {
  final accountIds = {
    for (final r in s.rows('accounts'))
      if (r['demo'] != 1 && s.accountCurrency(r) == currency) r['id']
  };
  final goals = s
      .rows('goals')
      .where((r) => r['demo'] != 1 && accountIds.contains(r['savingsAccount']))
      .toList();
  final ids = goals.map((r) => r['id']).toSet();
  final contributions = s
      .rows('savings_contributions')
      .where((r) => ids.contains(r['goal']) && period.contains(r['day']))
      .toList()
    ..sort((a, b) => (b['day'] as String).compareTo(a['day']));
  final month = <String, int>{};
  for (final row in contributions.reversed) {
    month.update((row['day'] as String).substring(0, 7),
        (a) => a + (row['amount'] as int),
        ifAbsent: () => row['amount']);
  }
  return [
    metricGrid(c, {
      'Current savings allocations': s.money(
          goals.fold<int>(0, (a, r) => a + (r['current'] as int)),
          currency: currency),
      'Net contributions this period': s.money(
          contributions.fold<int>(0, (a, r) => a + (r['amount'] as int)),
          currency: currency)
    }),
    panel(c, [
      heading('Savings goals',
          action: link(
              'Open goals', () => open(c, const GoalPage(financeOnly: true)))),
      if (goals.isEmpty) note('No linked savings goals in this currency.'),
      for (final goal in goals) ...[
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(goal['name']),
            subtitle: Text(
                "Due ${goal['day']} | ${s.money((goal['target'] - goal['current']).clamp(0, goal['target']), currency: currency)} remaining"),
            trailing:
                Text(_reportPercent(s, goal['current'] * 100 / goal['target'])),
            onTap: () => open(c, _SavingsGoalDetail(goal['id']))),
        meter(goal['current'] / goal['target']),
      ],
    ]),
    panel(c, [
      heading('Contribution history'),
      _cashBars(
          s,
          [
            for (final e in month.entries)
              (label: e.key, income: e.value, expenses: 0)
          ],
          currency,
          incomeOnly: true,
          incomeLabel: 'Net contributions'),
      for (final row in contributions.take(12))
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label(s, 'goals', row['goal'])),
            subtitle: Text(row['day']),
            trailing: Text(s.money(row['amount'], currency: currency)),
            onTap: () => open(c, _SavingsGoalDetail(row['goal']))),
    ]),
  ];
}

List<Widget> _reportNetWorth(
    BuildContext c, Store s, FinancePeriod period, String currency) {
  final totals = s.financeTotals(currency: currency);
  final latest = s.financeSnapshots(currency, period.previous).lastOrNull;
  final previous = latest == null
      ? null
      : (latest['assets'] as int) - (latest['liabilities'] as int);
  return [
    metricGrid(c, {
      'Current assets': s.money(totals.assets, currency: currency),
      'Current liabilities': s.money(totals.liabilities, currency: currency),
      'Current net worth': s.money(totals.netWorth, currency: currency),
      'Previous period': previous == null
          ? 'No snapshot'
          : s.money(previous, currency: currency),
      if (previous != null)
        'Change from ${latest?['day']}':
            s.money(totals.netWorth - previous, currency: currency),
    }),
    panel(c, [
      heading('Net-worth snapshots'),
      _moneyLine(
          s,
          [
            for (final row in s.financeSnapshots(currency, period))
              (
                day: row['day'] as String,
                amount: (row['assets'] as int) - (row['liabilities'] as int)
              )
          ],
          currency),
      note(
          'Snapshots record values observed when XTrack is opened or records change. Missing dates have no recorded valuation.'),
    ]),
  ];
}

List<Widget> _reportDebts(
    BuildContext c, Store s, FinancePeriod period, String currency) {
  final accountIds = {
    for (final r in s.rows('accounts'))
      if (r['demo'] != 1 && s.accountCurrency(r) == currency) r['id']
  };
  final loans =
      s.rows('loans').where((r) => accountIds.contains(r['account'])).toList();
  final borrowed = loans.where((r) => r['kind'] == 'Debt').toList();
  final borrowedIds = borrowed.map((r) => r['id']).toSet();
  int sum(Iterable<RowData> rows, int Function(RowData) value) =>
      rows.fold<int>(0, (total, r) => total + value(r));
  final payments = s.rows('repayments').where(
      (r) => borrowedIds.contains(r['loan']) && period.contains(r['day']));
  final overdue = borrowed.where((r) =>
      r['closed'] == 0 &&
      (r['due'] as String).compareTo(today) < 0 &&
      s.outstanding(r) > 0);
  int dueAmount(RowData r) => r['installment'] > 0
      ? (r['installment'] as int).clamp(0, s.outstanding(r))
      : s.outstanding(r);
  return [
    metricGrid(c, {
      'Original borrowed principal':
          s.money(sum(borrowed, (r) => r['principal']), currency: currency),
      'Outstanding borrowed principal':
          s.money(sum(borrowed, s.outstanding), currency: currency),
      'Principal repaid in period':
          s.money(sum(payments, (r) => r['principal']), currency: currency),
      'Interest paid in period':
          s.money(sum(payments, (r) => r['interest']), currency: currency),
      'Outstanding receivables': s.money(
          sum(loans.where((r) => r['kind'] == 'Lending'), s.outstanding),
          currency: currency),
      'Overdue commitments':
          s.money(sum(overdue, dueAmount), currency: currency),
      'Credit card debt': s.money(
          sum(
              s.rows('accounts').where((r) =>
                  accountIds.contains(r['id']) && r['type'] == 'Credit card'),
              (r) => (-s.balance(r)).clamp(0, 99999999999999)),
          currency: currency),
    }),
    panel(c, [
      heading('Repayment progress',
          action: link('Obligations', () => open(c, const _ObligationsPage()))),
      if (loans.isEmpty) note('No loan records in this currency.'),
      for (final loan in [...loans]
        ..sort((a, b) => (a['due'] as String).compareTo(b['due']))) ...[
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(loan['name']),
            subtitle: Text("${loan['kind'] == 'Debt' ? 'Borrowed' : 'Lent'} | "
                "${s.outstanding(loan) == 0 ? 'Paid in full' : '${(loan['due'] as String).compareTo(today) < 0 ? 'Overdue' : 'Next due'} ${loan['due']} | ${s.money(dueAmount(loan), currency: currency)}'}"),
            trailing: Text(_reportPercent(
                s,
                (loan['principal'] - s.outstanding(loan)) *
                    100 /
                    loan['principal']))),
        meter((loan['principal'] - s.outstanding(loan)) / loan['principal']),
      ],
    ]),
  ];
}
