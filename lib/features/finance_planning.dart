part of '../main.dart';

class _PlanningForm extends ConsumerStatefulWidget {
  const _PlanningForm(this.title, this.initial, this.fields, this.save,
      {this.button = 'Save'});
  final String title, button;
  final RowData initial;
  final List<Widget> Function(_PlanningFormState form) fields;
  final Future<void> Function(RowData values) save;
  @override
  ConsumerState<_PlanningForm> createState() => _PlanningFormState();
}

class _PlanningFormState extends ConsumerState<_PlanningForm> {
  late final RowData values = Map.of(widget.initial);
  bool busy = false;
  dynamic operator [](String key) => values[key];

  void set(String key, Object? value) => setState(() => values[key] = value);

  Widget text(String key, String title, {bool number = false}) => TextFormField(
        key: ValueKey(key),
        initialValue: values[key]?.toString(),
        maxLength: number ? 16 : 250,
        decoration: InputDecoration(labelText: title, counterText: ''),
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        onChanged: (value) => values[key] = value.trim(),
      );

  Widget options(String key, String title, List<String> choices) =>
      DropdownButtonFormField<String>(
        value: choices.contains(values[key]) ? values[key] : null,
        decoration: InputDecoration(labelText: title),
        isExpanded: true,
        items: [
          for (final value in choices)
            DropdownMenuItem(
                value: value,
                child: Text(value, overflow: TextOverflow.ellipsis))
        ],
        onChanged: (value) => set(key, value),
      );

  Widget pick(String key, String title, List<RowData> rows,
          {String? none, String? clear}) =>
      _financePicker(
        title,
        rows,
        values[key],
        (value) => setState(() {
          values[key] = value;
          if (clear != null) values[clear] = null;
        }),
        optional: none != null,
        none: none ?? 'None',
      );

  Widget toggle(String key, String title) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value: values[key] == 1,
      onChanged: (value) => set(key, value ? 1 : 0));

  Widget date(String key, String title, {bool future = true}) => ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(values[key] ?? 'Choose date'),
        trailing: const Icon(Icons.calendar_today_outlined),
        onTap: () async {
          final now = DateTime.now();
          final current = DateTime.tryParse(values[key] ?? '') ?? now;
          final selected = await showDatePicker(
              context: context,
              firstDate: DateTime(1900),
              lastDate: future ? DateTime(2200) : now,
              initialDate: !future && current.isAfter(now) ? now : current);
          if (mounted && selected != null) set(key, dayKey(selected));
        },
      );

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    if (s.privacyMode)
      return Scaffold(
          appBar: AppBar(
              title: Text(widget.title), actions: [_reportPrivacyButton(c, s)]),
          body: SafeArea(
              child:
                  feed([note('Reveal financial amounts to use this form.')])));
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
          child: feed([
        for (final child in widget.fields(this))
          Padding(padding: const EdgeInsets.only(bottom: 12), child: child),
      ])),
      bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        setState(() => busy = true);
                        await guard(c, () async {
                          await widget.save(Map.of(values));
                          if (c.mounted) Navigator.pop(c);
                        });
                        if (mounted) setState(() => busy = false);
                      },
                child: Text(busy ? 'Saving...' : widget.button)),
          )),
    );
  }
}

String _requiredText(RowData values, String key, String title) {
  final value = values[key] as String?;
  if (value == null || value.isEmpty) throw StateError('Enter $title');
  return value;
}

int _formAmount(RowData values, String key, {bool positive = false}) {
  final value = minor((values[key] ?? '').toString());
  if (value == null || value < (positive ? 1 : 0))
    throw StateError('Enter a valid $key amount');
  return value;
}

int _formInt(RowData values, String key, int min, int max) {
  final value = int.tryParse((values[key] ?? '').toString());
  if (value == null || value < min || value > max)
    throw StateError('Enter $key between $min and $max');
  return value;
}

int _selected(RowData values, String key) {
  final selected = values[key];
  if (selected is! int) throw StateError('Choose $key');
  return selected;
}

List<RowData> _planningAccounts(Store s,
        {String? currency, bool banks = false}) =>
    s
        .rows('accounts')
        .where((r) =>
            r['demo'] != 1 &&
            r['archived'] == 0 &&
            r['type'] != 'Fixed deposit' &&
            (!banks || r['type'] == 'Bank account') &&
            (currency == null || s.accountCurrency(r) == currency))
        .toList();

List<RowData> _expenseCategories(Store s, [int? current]) => s
    .rows('categories')
    .where((r) =>
        r['kind'] == 'Expense' && (r['archived'] == 0 || r['id'] == current))
    .toList();

String _monthKey(DateTime date) => dayKey(date).substring(0, 7);

class _BudgetsPage extends ConsumerStatefulWidget {
  const _BudgetsPage(
      {this.initialMonth, this.initialBudget, this.initialCurrency});
  final String? initialCurrency;
  final DateTime? initialMonth;
  final int? initialBudget;
  @override
  ConsumerState<_BudgetsPage> createState() => _BudgetsState();
}

class _BudgetsState extends ConsumerState<_BudgetsPage> {
  late DateTime selected =
      widget.initialMonth ?? _activeBudgetMonth(ref.read(storeProvider));

  DateTime _activeBudgetMonth(Store s) {
    final now = DateTime.now();
    return DateTime(
        now.year, now.month - (now.day < s.budgetCycleStart ? 1 : 0));
  }

  bool archived = false;

  int? categoryId(Store s, RowData? row) =>
      row?['categoryId'] ??
      _expenseCategories(s)
          .where((item) => item['name'] == row?['category'])
          .firstOrNull?['id'];

  String budgetName(Store s, RowData row) =>
      row['title'] ??
      (isOverallBudget(row)
          ? 'Overall budget'
          : label(s, 'categories', categoryId(s, row)));

  void editBudget(BuildContext c, Store s,
      {RowData? row, bool duplicate = false}) {
    final cycle = s.budgetCycle(selected);
    final dates = row == null || duplicate
        ? (dayKey(cycle.start), dayKey(shift(cycle.end, -1)))
        : budgetDates(row);
    open(
        c,
        _PlanningForm(
            row == null
                ? 'New budget'
                : duplicate
                    ? 'Duplicate budget'
                    : 'Edit budget',
            {
              'title': row == null ? '' : budgetName(s, row),
              'period': row?['period'] ?? 'Monthly',
              'amount': row == null ? '' : decimal(row['amount']),
              'startDay': dates.$1,
              'endDay': dates.$2,
              'categoryId': categoryId(s, row),
              'subcategory': row?['subcategory'],
              'rollover': row?['rollover'] ?? 0,
              'thresholds': row?['thresholds'] ?? 7,
              'currency': row?['currency'] ??
                  widget.initialCurrency ??
                  s.pref('currency', 'LKR'),
            },
            (f) => [
                  f.text('title', 'Budget name'),
                  f.options(
                      'period', 'Period', ['Monthly', 'Weekly', 'Custom']),
                  f.pick('categoryId', 'Expense category',
                      _expenseCategories(s, f['categoryId']),
                      none: 'All expenses', clear: 'subcategory'),
                  if (f['categoryId'] != null)
                    f.pick(
                        'subcategory',
                        'Subcategory',
                        s
                            .rows('finance_subcategories')
                            .where((r) =>
                                r['category'] == f['categoryId'] &&
                                (r['archived'] == 0 ||
                                    r['id'] == f['subcategory']))
                            .toList(),
                        none: 'Entire category'),
                  f.text('amount', "Budget amount (${f['currency']})",
                      number: true),
                  f.date('startDay', 'Start date'),
                  if (f['period'] == 'Custom') f.date('endDay', 'End date'),
                  f.toggle('rollover',
                      'Carry forward unused funds from the preceding period'),
                  const Text('Warning thresholds'),
                  Wrap(spacing: 8, children: [
                    for (final (index, percent) in [75, 90, 100].indexed)
                      FilterChip(
                          label: Text('$percent%'),
                          selected:
                              ((f['thresholds'] as int) & (1 << index)) != 0,
                          onSelected: (_) => f.set('thresholds',
                              (f['thresholds'] as int) ^ (1 << index))),
                  ]),
                ], (v) async {
          final start = DateTime.parse(v['startDay']);
          if (v['period'] == 'Weekly') v['endDay'] = dayKey(shift(start, 6));
          if (v['period'] == 'Monthly') {
            final selectedCycle = s.budgetCycle(start);
            final previous = row == null || duplicate ? null : budgetDates(row);
            if (previous == null ||
                previous.$1 != v['startDay'] ||
                row?['period'] != 'Monthly') {
              v['startDay'] = dayKey(selectedCycle.start);
              v['endDay'] = dayKey(shift(selectedCycle.end, -1));
            }
          }
          await s.saveBudget({
            ...v,
            'title': _requiredText(v, 'title', 'a budget name'),
            'amount': _formAmount(v, 'amount', positive: true)
          }, id: duplicate ? null : row?['id']);
        }));
  }

  Future<void> copyMonth(
      BuildContext c, Store s, List<RowData> previous, String currency) async {
    if (previous.isEmpty ||
        !await confirm(c, 'Copy previous month?',
            'Copies each monthly budget and its warning settings into the selected month.') ||
        !c.mounted) return;
    await guard(c, () => s.copyBudgetMonth(previous, selected, currency));
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider),
        currency = widget.initialCurrency ?? s.pref('currency', 'LKR');
    final month = _monthKey(selected),
        previousMonth = _monthKey(DateTime(selected.year, selected.month - 1));
    final cycle = s.budgetCycle(selected);
    final start = dayKey(cycle.start), end = dayKey(shift(cycle.end, -1));
    final budgets = s.rows('budgets').where((r) {
      final dates = budgetDates(r);
      return r['currency'] == currency &&
          (r['archived'] == 1) == archived &&
          dates.$1.compareTo(end) <= 0 &&
          dates.$2.compareTo(start) >= 0;
    }).toList();
    if (widget.initialBudget != null)
      budgets.sort((a, b) => (a['id'] == widget.initialBudget ? 0 : 1)
          .compareTo(b['id'] == widget.initialBudget ? 0 : 1));
    final previous = s
        .rows('budgets')
        .where((r) =>
            r['month'] == previousMonth &&
            r['currency'] == currency &&
            r['period'] == 'Monthly' &&
            r['archived'] == 0)
        .toList();
    final monthly = budgets.where((r) => r['period'] == 'Monthly');
    final overall = monthly.where(isOverallBudget).firstOrNull;
    final allocation = overall != null
        ? s.budgetUsage(overall).allocation
        : monthly
            .where((r) =>
                r['subcategory'] == null ||
                !monthly.any((parent) =>
                    parent['subcategory'] == null &&
                    categoryId(s, parent) == categoryId(s, r)))
            .fold<int>(0, (sum, r) => sum + s.budgetUsage(r).allocation);
    int spent(FinancePeriod period) => financeTotal(
        s
            .transactionsInCurrency(currency)
            .where((r) => r['demo'] != 1 && period.contains(r['day'])),
        'Expense');
    final used = spent(cycle);
    return screen(
        'Budgets',
        feed([
          Row(children: [
            IconButton(
                tooltip: 'Previous month',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => setState(() =>
                    selected = DateTime(selected.year, selected.month - 1))),
            Expanded(
                child: Center(
                    child: Text(
                        '${months[selected.month - 1]} ${selected.year}'))),
            IconButton(
                tooltip: 'Next month',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => setState(() =>
                    selected = DateTime(selected.year, selected.month + 1))),
          ]),
          Wrap(spacing: 8, children: [
            ActionChip(
                label: const Text('New budget'),
                onPressed: () => editBudget(c, s)),
            ActionChip(
                label: const Text('Monthly plan'),
                onPressed: () => open(c, _BudgetPlan(month, currency))),
            ActionChip(
                label: const Text('Copy previous month'),
                onPressed: previous.isEmpty
                    ? null
                    : () => copyMonth(c, s, previous, currency)),
            FilterChip(
                label: const Text('Archived'),
                selected: archived,
                onSelected: (value) => setState(() => archived = value)),
          ]),
          if (!archived)
            metricGrid(c, {
              'Monthly allocation': s.money(allocation),
              'Spent': s.money(used),
              'Remaining': s.money(allocation - used),
              'Used': _reportPercent(
                  s, allocation == 0 ? null : used * 100 / allocation),
              'Previous month spent': s.money(spent(
                  s.budgetCycle(DateTime(selected.year, selected.month - 1)))),
            }),
          if (budgets.isEmpty) note('No budgets for this month.'),
          for (final budget in budgets)
            Builder(builder: (c) {
              final usage = s.budgetUsage(budget);
              final ratio = usage.spent / usage.allocation;
              final color = ratio > 1
                  ? red
                  : ratio >= .75
                      ? Colors.amber.shade800
                      : green;
              final dates = budgetDates(budget);
              return panel(c, [
                heading(budgetName(s, budget),
                    action: PopupMenuButton<String>(
                      onSelected: (action) {
                        if (action == 'archive') {
                          guard(
                              c,
                              () => s.change('budgets', budget['id'],
                                  {'archived': archived ? 0 : 1}));
                        } else {
                          editBudget(c, s,
                              row: budget, duplicate: action == 'duplicate');
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'edit', child: Text('Edit')),
                        const PopupMenuItem(
                            value: 'duplicate',
                            child: Text('Duplicate into selected month')),
                        PopupMenuItem(
                            value: 'archive',
                            child: Text(archived ? 'Unarchive' : 'Archive')),
                      ],
                    )),
                Text("${budget['period']} | ${dates.$1} to ${dates.$2}"),
                Text(
                    '${s.money(usage.spent)} of ${s.money(usage.allocation)} | ${_reportPercent(s, ratio * 100)}'),
                const SizedBox(height: 8),
                if (!s.privacyMode)
                  LinearProgressIndicator(
                      value: ratio.clamp(0.0, 1.0), color: color),
                note(
                    '${usage.daysLeft} days left | ${s.money(usage.remaining.abs())} ${usage.remaining < 0 ? 'overspent' : 'remaining'}'),
                Text('Daily average ${s.money(usage.dailySpent)}'),
                Text('Daily allowance ${s.money(usage.allowance)}'),
              ]);
            }),
        ]));
  }
}

class _BudgetPlan extends ConsumerWidget {
  const _BudgetPlan(this.month, this.currency);
  final String month, currency;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final plan = s
        .rows('finance_plans')
        .where((r) => r['month'] == month && r['currency'] == currency)
        .firstOrNull;
    final rules = s.rows('recurring').where((r) =>
        r['kind'] == 'Expense' && r['paused'] == 0 && r['cancelled'] == 0);
    final first = DateTime.parse('$month-01'),
        end = DateTime(first.year, first.month + 1);
    final commitments = rules.fold<int>(0, (sum, rule) {
          final account = s
              .rows('accounts')
              .where((a) => a['id'] == rule['account'])
              .firstOrNull;
          if (account == null || s.accountCurrency(account) != currency)
            return sum;
          var next = DateTime.parse(rule['next']);
          while (next.isBefore(end)) {
            if (!next.isBefore(first)) sum += rule['amount'] as int;
            next = nextPaymentDate(
                next, rule['frequency'], rule['anchor'], rule['intervalDays']);
          }
          return sum;
        }) +
        s
            .rows('loans')
            .where((r) =>
                r['kind'] == 'Debt' &&
                r['closed'] == 0 &&
                (r['due'] as String).startsWith(month) &&
                _planningAccounts(s, currency: currency)
                    .any((a) => a['id'] == r['account']))
            .fold<int>(
                0,
                (sum, r) =>
                    sum + (r['installment'] as int).clamp(0, s.outstanding(r)));
    return screen(
        'Monthly plan',
        feed([
          heading('$month ($currency)',
              action: link('Edit', () {
                open(
                    c,
                    _PlanningForm(
                        'Edit monthly plan',
                        {
                          for (final key in ['income', 'expenses', 'savings'])
                            key: decimal(plan?[key] ?? 0),
                        },
                        (f) => [
                              f.text('income', 'Expected income', number: true),
                              f.text('expenses', 'Other planned expenses',
                                  number: true),
                              f.text('savings', 'Planned savings',
                                  number: true),
                            ],
                        (v) => s.save(
                            'finance_plans',
                            {
                              'month': month,
                              'currency': currency,
                              for (final key in [
                                'income',
                                'expenses',
                                'savings'
                              ])
                                key: _formAmount(v, key),
                            },
                            id: plan?['id'])));
              })),
          metricGrid(c, {
            'Expected income':
                s.money(plan?['income'] ?? 0, currency: currency),
            'Other planned expenses':
                s.money(plan?['expenses'] ?? 0, currency: currency),
            'Planned savings':
                s.money(plan?['savings'] ?? 0, currency: currency),
            'Scheduled commitments': s.money(commitments, currency: currency),
            'Remaining planned funds': s.money(
                (plan?['income'] ?? 0) -
                    (plan?['expenses'] ?? 0) -
                    (plan?['savings'] ?? 0) -
                    commitments,
                currency: currency),
          }),
        ]));
  }
}

class _UpcomingPayments extends ConsumerStatefulWidget {
  const _UpcomingPayments();
  @override
  ConsumerState<_UpcomingPayments> createState() => _UpcomingPaymentsState();
}

class _UpcomingPaymentsState extends ConsumerState<_UpcomingPayments> {
  String tab = 'Upcoming';

  void editRule(BuildContext c, Store s,
      {RowData? row, bool subscription = false}) {
    final fields = {
      'name': row?['name'] ?? '',
      'amount': row == null ? '' : decimal(row['amount']),
      'account': row?['account'],
      'category': row?['category'],
      'next': row?['next'] ?? today,
      'frequency': row?['frequency'] ?? 'Monthly',
      'kind': row?['kind'] ?? 'Expense',
      'subscription': row?['subscription'] ?? (subscription ? 1 : 0),
      'paused': row?['paused'] ?? 0,
      'reminderDays': (row?['reminderDays'] ?? 1).toString(),
      'notes': row?['notes'] ?? '',
      'intervalDays': (row?['intervalDays'] ?? 1).toString(),
    };
    open(
        c,
        _PlanningForm(
            row == null ? 'New payment' : 'Edit payment',
            fields,
            (f) => [
                  f.text('name', 'Name'),
                  f.text('amount', 'Expected amount', number: true),
                  f.pick('account', 'Preferred account', _planningAccounts(s)),
                  if (row?['kind'] == 'Income') const Text('Scheduled income'),
                  f.pick(
                      'category',
                      'Category',
                      s
                          .rows('categories')
                          .where((r) =>
                              r['kind'] == f['kind'] &&
                              (r['archived'] == 0 || r['id'] == f['category']))
                          .toList()),
                  f.date('next', 'Next due date'),
                  f.options('frequency', 'Repeat', paymentFrequencies),
                  if (f['frequency'] == 'Custom')
                    f.text('intervalDays', 'Interval in days', number: true),
                  f.text('reminderDays',
                      'Reminder days before due (blank to disable)',
                      number: true),
                  f.text('notes', 'Notes'),
                  f.toggle('subscription', 'Subscription'),
                  f.toggle('paused', 'Paused'),
                ], (v) {
          final remind = v['reminderDays'] == ''
              ? -1
              : _formInt(v, 'reminderDays', -1, 365);
          return s.savePaymentRule({
            ...v,
            'name': _requiredText(v, 'name', 'a payment name'),
            'amount': _formAmount(v, 'amount', positive: true),
            'reminderDays': remind,
            'intervalDays': v['frequency'] == 'Custom'
                ? _formInt(v, 'intervalDays', 1, 3660)
                : 1,
          }, id: row?['id']);
        }));
  }

  void pay(BuildContext c, Store s, RowData rule) {
    final account =
        s.rows('accounts').where((a) => a['id'] == rule['account']).firstOrNull;
    final currency = account == null
        ? s.pref('currency', 'LKR')
        : s.accountCurrency(account);
    open(
        c,
        _PlanningForm(
            rule['kind'] == 'Income' ? 'Confirm receipt' : 'Mark as paid',
            {
              'amount': decimal(rule['amount']),
              'account': rule['account'],
              'day': today,
              'mode': 'Create transaction',
              'linked': null,
            },
            (f) => [
                  Text("${rule['name']} | Due ${rule['next']}"),
                  f.options('mode', 'Payment entry',
                      ['Create transaction', 'Link existing transaction']),
                  if (f['mode'] == 'Create transaction') ...[
                    f.text('amount', 'Actual amount ($currency)', number: true),
                    f.pick('account', 'Payment account',
                        _planningAccounts(s, currency: currency)),
                    f.date('day', 'Payment date', future: false),
                  ] else
                    f.pick(
                        'linked',
                        'Existing transaction',
                        recent(s)
                            .where((r) =>
                                r['demo'] != 1 &&
                                financeKind(r) == rule['kind'] &&
                                !s.rows('occurrences').any((occurrence) =>
                                    occurrence['transactionId'] == r['id']))
                            .map((r) => {
                                  'id': r['id'],
                                  'name':
                                      "${r['day']} | ${r['description']} | ${s.money(r['amount'], currency: currency)}"
                                })
                            .toList()),
                ],
            (v) => s.resolvePayment(rule['id'], rule['next'],
                accountId: v['mode'] == 'Create transaction'
                    ? _selected(v, 'account')
                    : null,
                amount: v['mode'] == 'Create transaction'
                    ? _formAmount(v, 'amount', positive: true)
                    : null,
                day: v['day'],
                linkedTransaction: v['mode'] == 'Link existing transaction'
                    ? _selected(v, 'linked')
                    : null),
            button: 'Confirm payment'));
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider), rules = s.rows('recurring');
    final subs = rules.where((r) => r['subscription'] == 1);
    final estimates = <String, double>{};
    for (final r
        in subs.where((r) => r['paused'] == 0 && r['cancelled'] == 0)) {
      final account =
          s.rows('accounts').where((a) => a['id'] == r['account']).firstOrNull;
      if (account == null) continue;
      estimates.update(
          s.accountCurrency(account), (value) => value + _annualSubscription(r),
          ifAbsent: () => _annualSubscription(r));
    }
    final filtered = switch (tab) {
      'Subscriptions' => subs,
      'Overdue' => rules.where((r) =>
          r['paused'] == 0 &&
          r['cancelled'] == 0 &&
          (r['next'] as String).compareTo(today) < 0),
      _ => rules.where((r) =>
          (r['next'] as String).compareTo(today) >= 0 || r['paused'] == 1),
    };
    final occurrences = s
        .rows('occurrences')
        .where((r) => ['Paid', 'Skipped'].contains(tab) && r['status'] == tab)
        .toList()
      ..sort((a, b) => (b['day'] as String).compareTo(a['day']));
    final activeView = !['Paid', 'Skipped'].contains(tab);
    return screen(
        'Upcoming payments',
        feed([
          Wrap(spacing: 8, children: [
            ActionChip(
                label: const Text('Add payment'),
                onPressed: () => editRule(c, s)),
            ActionChip(
                label: const Text('Add subscription'),
                onPressed: () => editRule(c, s, subscription: true)),
            ActionChip(
                label: const Text('Loan repayments'),
                onPressed: () => open(c, const _ObligationsPage())),
          ]),
          filters(['Upcoming', 'Overdue', 'Paid', 'Skipped', 'Subscriptions'],
              tab, (value) => setState(() => tab = value)),
          if (tab == 'Subscriptions')
            panel(c, [
              heading('Estimated active subscription costs'),
              if (estimates.isEmpty) note('No active subscriptions.'),
              for (final e in estimates.entries)
                note(
                    '${s.money((e.value / 12).round(), currency: e.key)} monthly | ${s.money(e.value.round(), currency: e.key)} annually'),
            ]),
          if (activeView && filtered.isEmpty ||
              !activeView && occurrences.isEmpty)
            note('No payments in this view.'),
          if (activeView)
            for (final rule in filtered)
              Builder(builder: (_) {
                final account = s
                    .rows('accounts')
                    .where((a) => a['id'] == rule['account'])
                    .firstOrNull;
                final currency = account == null
                    ? s.pref('currency', 'LKR')
                    : s.accountCurrency(account);
                final active = rule['paused'] == 0 && rule['cancelled'] == 0;
                return panel(c, [
                  heading(rule['name'],
                      action: link('Edit', () => editRule(c, s, row: rule))),
                  Text(
                      "${s.money(rule['amount'], currency: currency)} | ${rule['frequency']} | ${account?['name'] ?? ''}"),
                  Text(rule['cancelled'] == 1
                      ? 'Cancelled in XTrack'
                      : "${active ? 'Due' : 'Paused'} | ${rule['next']}"),
                  if (rule['subscription'] == 1)
                    note(
                        'Estimated ${s.money((_annualSubscription(rule) / 12).round(), currency: currency)} monthly | '
                        '${s.money(_annualSubscription(rule).round(), currency: currency)} annually'),
                  if ((rule['notes'] as String).isNotEmpty) note(rule['notes']),
                  Wrap(spacing: 8, children: [
                    if (active) ...[
                      FilledButton.tonal(
                          onPressed: () => pay(c, s, rule),
                          child: Text(rule['kind'] == 'Income'
                              ? 'Confirm receipt'
                              : 'Mark as paid')),
                      TextButton(
                          onPressed: () => guard(
                              c,
                              () => s.resolvePayment(rule['id'], rule['next'],
                                  skip: true)),
                          child: const Text('Skip')),
                    ],
                    if (rule['cancelled'] != 1) ...[
                      TextButton(
                          onPressed: () => guard(
                              c,
                              () => s.change('recurring', rule['id'],
                                  {'paused': active ? 1 : 0})),
                          child: Text(active ? 'Pause' : 'Resume')),
                      if (rule['subscription'] == 1)
                        TextButton(
                            onPressed: () async {
                              if (await confirm(c, 'Cancel tracking?',
                                      'This stops tracking in XTrack. Manage the service itself with the provider.') &&
                                  c.mounted) {
                                await guard(
                                    c,
                                    () => s.change('recurring', rule['id'],
                                        {'cancelled': 1, 'paused': 1}));
                              }
                            },
                            child: const Text('Cancel tracking')),
                    ],
                  ]),
                ]);
              }),
          if (!activeView)
            for (final row in occurrences)
              ListTile(
                  title: Text(label(s, 'recurring', row['rule'])),
                  subtitle: Text("${row['day']} | ${row['status']}"),
                  onTap: row['transactionId'] == null
                      ? null
                      : () {
                          final tx = s
                              .rows('transactions')
                              .where((r) => r['id'] == row['transactionId'])
                              .firstOrNull;
                          if (tx != null) edit(c, financeKind(tx), tx);
                        }),
        ]));
  }
}

double _annualSubscription(RowData rule) =>
    (rule['amount'] as int) *
    switch (rule['frequency']) {
      'Daily' => 365.0,
      'Weekly' => 365 / 7,
      'Monthly' => 12.0,
      'Quarterly' => 4.0,
      'Yearly' => 1.0,
      _ => 365 / (rule['intervalDays'] as int).clamp(1, 3660),
    };
