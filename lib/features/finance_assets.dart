part of '../main.dart';

void _openSavingsGoal(BuildContext c, Store s, [RowData? row]) {
  final initial = {
    'name': row?['name'] ?? '',
    'target': row == null ? '' : decimal(row['target']),
    'baseline': row == null ? '0' : decimal(row['baseline'] ?? row['current']),
    'day': row?['day'] ??
        dayKey(DateTime(DateTime.now().year + 1, DateTime.now().month, 1)),
    'savingsAccount': row?['savingsAccount'],
    'goalNotes': row?['goalNotes'] ?? '',
    'emergency': row?['emergency'] ?? 0,
    'essential': decimal(row?['essential'] ?? 0),
    'targetMonths': row?['targetMonths']?.toString() ?? '',
    'savingsReminder': row?['savingsReminder'] ?? 0,
  };
  open(
      c,
      _PlanningForm(
          row == null ? 'New savings goal' : 'Edit savings goal',
          initial,
          (f) => [
                f.text('name', 'Goal name'),
                f.text('target', 'Target amount', number: true),
                if (row?['savingsAccount'] == null) ...[
                  f.pick(
                      'savingsAccount',
                      'Linked savings account',
                      _planningAccounts(s)
                          .where((r) => r['type'] != 'Credit card')
                          .toList()),
                  if (row == null)
                    f.text('baseline', 'Starting allocation', number: true),
                ] else
                  Text(
                      "Linked account ${label(s, 'accounts', row?['savingsAccount'])}"),
                f.date('day', 'Target date'),
                f.text('goalNotes', 'Notes'),
                f.toggle('emergency', 'Emergency fund'),
                if (f['emergency'] == 1) ...[
                  f.text('essential', 'Essential monthly expenses',
                      number: true),
                  f.text('targetMonths', 'Target months (optional)',
                      number: true),
                ],
                f.toggle('savingsReminder', 'Monthly contribution reminder'),
              ],
          (v) => s.saveSavingsGoal({
                ...v,
                'name': _requiredText(v, 'name', 'a goal name'),
                'target': _formAmount(v, 'target', positive: true),
                'baseline': _formAmount(v, 'baseline'),
                'essential': _formAmount(v, 'essential'),
                'targetMonths': v['targetMonths'] == ''
                    ? null
                    : _formInt(v, 'targetMonths', 1, 1200),
                'icon': row?['icon'] ?? 'Flag',
                'color': row?['color'] ?? 'Green',
              }, id: row?['id'])));
}

class _SavingsGoalDetail extends ConsumerWidget {
  const _SavingsGoalDetail(this.id);
  final int id;

  void contribution(BuildContext c, Store s, RowData goal,
      {bool withdraw = false, RowData? row}) {
    final token = financeRequestToken();
    final source =
        s.rows('accounts').firstWhere((r) => r['id'] == goal['savingsAccount']);
    final currency = s.accountCurrency(source);
    final movement = s
        .rows('transactions')
        .where((r) => r['id'] == row?['transactionId'])
        .firstOrNull;
    open(
        c,
        _PlanningForm(
            row == null
                ? withdraw
                    ? 'Withdraw contribution'
                    : 'Add contribution'
                : 'Edit contribution',
            {
              'amount':
                  row == null ? '' : decimal((row['amount'] as int).abs()),
              'day': row?['day'] ?? today,
              'notes': row?['notes'] ?? '',
              'other': movement?[withdraw ? 'destination' : 'account'],
            },
            (f) => [
                  f.text('amount', 'Amount ($currency)', number: true),
                  f.date('day', 'Date', future: false),
                  f.pick(
                      'other',
                      withdraw ? 'Transfer to' : 'Transfer from',
                      _planningAccounts(s, currency: currency)
                          .where((r) =>
                              r['id'] != source['id'] &&
                              r['type'] != 'Credit card')
                          .toList(),
                      none: 'Allocation only'),
                  f.text('notes', 'Notes'),
                ],
            (v) => s.saveSavingsContribution(
                id,
                _formAmount(v, 'amount', positive: true) * (withdraw ? -1 : 1),
                v['day'],
                v['notes'],
                token,
                otherAccount: v['other'],
                id: row?['id'])));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final goal = s.rows('goals').where((r) => r['id'] == id).firstOrNull;
    if (goal == null)
      return screen('Savings goal', note('This goal is no longer available.'));
    final history = s
        .rows('savings_contributions')
        .where((r) => r['goal'] == id)
        .toList()
      ..sort((a, b) => (a['day'] as String).compareTo(b['day']));
    final remaining = ((goal['target'] as int) - (goal['current'] as int))
        .clamp(0, goal['target'] as int);
    final days =
        DateTime.parse(goal['day']).difference(DateTime.parse(today)).inDays;
    final currency = goal['unit'] as String;
    final forecast = savingsForecast(history, remaining, DateTime.parse(today));
    final essential = goal['essential'] as int;
    return screen(
        goal['name'],
        feed([
          heading(goal['emergency'] == 1 ? 'Emergency fund' : 'Savings goal',
              action: link('Edit', () => _openSavingsGoal(c, s, goal))),
          Text(
              "Target date ${goal['day']} | ${label(s, 'accounts', goal['savingsAccount'])}"),
          metricGrid(c, {
            'Target': s.money(goal['target'], currency: currency),
            'Allocated': s.money(goal['current'], currency: currency),
            'Remaining': s.money(remaining, currency: currency),
            'Completed': '${_reportPercent(s,goal['current']*100/goal['target'])}',
            if (days > 0 && remaining > 0)
              'Required monthly': s.money((remaining * 30 + days - 1) ~/ days,
                  currency: currency),
            if (!s.privacyMode && forecast != null) 'Estimated completion': dayKey(forecast),
            if (!s.privacyMode && goal['emergency'] == 1 && essential > 0)
              'Months covered':
                  (goal['current'] / essential).toStringAsFixed(1),
            if (goal['emergency'] == 1 && goal['targetMonths'] != null)
              'Target months': '${goal['targetMonths']}',
          }),
          if (goal['emergency'] == 1 && essential == 0)
            note('Enter essential monthly expenses to estimate coverage.'),
          if ((goal['goalNotes'] as String).isNotEmpty) note(goal['goalNotes']),
          Wrap(spacing: 8, children: [
            FilledButton.tonal(
                onPressed: () => contribution(c, s, goal),
                child: const Text('Add contribution')),
            OutlinedButton(
                onPressed: () => contribution(c, s, goal, withdraw: true),
                child: const Text('Withdraw contribution')),
          ]),
          heading('Contribution history'),
          if (history.isEmpty) note('No contributions recorded.'),
          for (final r in history.reversed)
            ListTile(
                title: Text(s.money(r['amount'], currency: currency)),
                subtitle: Text(
                    "${r['day']} | ${r['transactionId'] == null ? 'Allocation' : 'Account transfer'}${(r['notes'] as String).isEmpty ? '' : ' | ${r['notes']}'}"),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => contribution(c, s, goal,
                    row: r, withdraw: r['amount'] < 0)),
        ]));
  }
}

void _editDeposit(BuildContext c, Store s, [RowData? row]) {
  final token = financeRequestToken(), now = DateTime.now();
  open(
      c,
      _PlanningForm(
          row == null ? 'New fixed deposit' : 'Edit fixed deposit',
          {
            'name': row?['name'] ?? '',
            'bank': row?['bank'] ?? '',
            'notes': row?['notes'] ?? '',
            'started': row?['started'] ?? today,
            'maturity': row?['maturity'] ??
                dayKey(DateTime(now.year + 1, now.month, now.day)),
            'principal': row == null ? '' : decimal(s.balance(row)),
            'funding': null,
            'fee': '0',
            'fdRate': decimal(row?['fdRate'] ?? 0),
            'fdMethod': row?['fdMethod'] ?? 'Manual',
            'fdFrequency': row?['fdFrequency'] ?? 'At maturity',
            'expected': decimal(row?['expected'] ?? 0),
            'fdReminders': row?['fdReminders'] ?? 8,
            'currency': row?['currency'] ?? s.pref('currency', 'LKR'),
          },
          (f) => [
                f.text('name', 'Deposit name'),
                f.text('bank', 'Institution'),
                if (row == null) ...[
                  f.options('currency', 'Currency',
                      ['LKR', 'USD', 'EUR', 'GBP', 'INR']),
                  f.text('principal', 'Principal', number: true),
                  f.pick(
                      'funding',
                      'Funding bank',
                      _planningAccounts(s,
                          banks: true, currency: f['currency']),
                      none: 'Existing deposit opening balance'),
                  if (f['funding'] != null)
                    f.text('fee', 'Placement fee', number: true),
                ],
                f.date('started', 'Opening date', future: false),
                f.date('maturity', 'Maturity date'),
                f.text('fdRate', 'Annual interest rate (%)', number: true),
                f.options('fdMethod', 'Interest method',
                    ['Manual', 'Simple', 'Compound']),
                f.options(
                    'fdFrequency',
                    'Interest payment or compounding frequency',
                    ['At maturity', 'Monthly', 'Quarterly', 'Yearly']),
                if (f['fdMethod'] == 'Manual')
                  f.text('expected', 'Expected maturity amount', number: true),
                f.text('notes', 'Notes'),
                const Text('Maturity reminders'),
                Wrap(spacing: 8, children: [
                  for (final (index, days) in [30, 7, 1, 0].indexed)
                    FilterChip(
                        label: Text(
                            days == 0 ? 'On maturity' : '$days days before'),
                        selected:
                            ((f['fdReminders'] as int) & (1 << index)) != 0,
                        onSelected: (_) => f.set('fdReminders',
                            (f['fdReminders'] as int) ^ (1 << index))),
                ]),
              ], (v) async {
        final start = DateTime.parse(v['started']),
            end = DateTime.parse(v['maturity']);
        if (!end.isAfter(start))
          throw StateError('Maturity must follow the opening date');
        final principal = row == null
            ? _formAmount(v, 'principal', positive: true)
            : s.balance(row);
        final rate = _formAmount(v, 'fdRate');
        if (rate > 100000)
          throw StateError('Enter an annual interest rate up to 1,000%');
        final expected = v['fdMethod'] == 'Manual'
            ? _formAmount(v, 'expected')
            : principal +
                estimatedDepositInterest(principal, rate, start, end,
                    v['fdMethod'], v['fdFrequency']);
        final record = {
          for (final key in [
            'bank',
            'notes',
            'started',
            'maturity',
            'fdMethod',
            'fdFrequency',
            'fdReminders',
            'currency'
          ])
            key: v[key],
          'name': _requiredText(v, 'name', 'a deposit name'),
          'expected': expected,
          'fdRate': rate,
        };
        if (row == null) {
          await s.createDeposit(
              {...record, 'created': today, 'icon': 'Bank', 'color': 'Green'},
              principal,
              token,
              funding: v['funding'],
              fee: v['funding'] == null ? 0 : _formAmount(v, 'fee'));
        } else {
          await s.change('accounts', row['id'], record);
        }
      }));
}

void _depositAction(BuildContext c, Store s, RowData row) {
  final token = financeRequestToken(), currency = s.accountCurrency(row);
  open(
      c,
      _PlanningForm(
          'Manage fixed deposit',
          {
            'action': 'Payout',
            'bank': null,
            'day': today,
            'renewal': null,
            'interest': '0',
            'tax': '0',
            'fee': '0',
          },
          (f) => [
                f.options('action', 'Deposit action', [
                  'Payout',
                  'Renew principal',
                  'Renew principal and interest',
                  'Record interest',
                  'Close'
                ]),
                if (f['action'] != 'Renew principal and interest')
                  f.pick('bank', 'Receiving bank',
                      _planningAccounts(s, banks: true, currency: currency),
                      none: 'None'),
                f.date('day', 'Actual date', future: false),
                if ((f['action'] as String).startsWith('Renew'))
                  f.date('renewal', 'New maturity date'),
                f.text('interest', 'Actual gross interest ($currency)',
                    number: true),
                f.text('tax', 'Interest tax', number: true),
                f.text('fee', 'Fees', number: true),
                note(
                    'Current principal ${s.money(s.balance(row), currency: currency)}'),
              ], (v) async {
        if (!await confirm(c, 'Confirm deposit action?',
                'This updates the deposit and records the actual movements.') ||
            !c.mounted) {
          throw StateError('Deposit was left open for review');
        }
        await s.settleDeposit(row['id'], v['action'],
            bank: v['bank'],
            day: v['day'],
            renewal: v['renewal'],
            interest: _formAmount(v, 'interest'),
            tax: _formAmount(v, 'tax'),
            fee: _formAmount(v, 'fee'),
            token: token);
      }, button: 'Review and confirm'));
}

class _ObligationsPage extends ConsumerWidget {
  const _ObligationsPage();

  void editLoan(BuildContext c, Store s, String kind, [RowData? row]) {
    final token = financeRequestToken();
    open(
        c,
        _PlanningForm(
            row == null
                ? kind == 'Debt'
                    ? 'Add borrowed money'
                    : 'Add money lent'
                : 'Edit obligation',
            {
              'name': row?['name'] ?? '',
              'account': row?['account'],
              'principal': row == null ? '' : decimal(row['principal']),
              'day': row?['day'] ?? today,
              'due': row?['due'] ?? dayKey(shift(DateTime.now(), 30)),
              'existing': row?['existing'] ?? 0,
              'rate': decimal(row?['rate'] ?? 0),
              'schedule': row?['schedule'] ?? 'One time',
              'installment': decimal(row?['installment'] ?? 0),
              'notes': row?['notes'] ?? '',
              'reminderDays': (row?['reminderDays'] ?? 1).toString(),
            },
            (f) => [
                  f.text('name', 'Person or institution'),
                  if (row == null) ...[
                    f.pick(
                        'account',
                        'Linked account',
                        _planningAccounts(s)
                            .where((r) => r['type'] != 'Credit card')
                            .toList()),
                    f.text('principal', 'Original principal', number: true),
                    f.date('day', 'Start date', future: false),
                    f.toggle('existing',
                        'Existing obligation (opening principal only)'),
                  ],
                  f.date('due', 'Next due date'),
                  f.text('rate', 'Annual interest rate (%)', number: true),
                  f.options('schedule', 'Payment schedule',
                      ['One time', 'Weekly', 'Monthly', 'Quarterly', 'Yearly']),
                  f.text('installment', 'Expected principal payment (optional)',
                      number: true),
                  f.text('notes', 'Notes'),
                  f.text('reminderDays',
                      'Reminder days before due (blank to disable)',
                      number: true),
                ],
            (v) => s.saveObligation({
                  ...v,
                  'name': _requiredText(v, 'name', 'a person or institution'),
                  'kind': kind,
                  'account': _selected(v, 'account'),
                  'principal': _formAmount(v, 'principal', positive: true),
                  'rate': _formAmount(v, 'rate'),
                  'installment': _formAmount(v, 'installment'),
                  'reminderDays': v['reminderDays'] == ''
                      ? -1
                      : _formInt(v, 'reminderDays', -1, 365),
                  'requestId': token,
                }, id: row?['id'])));
  }

  void payLoan(BuildContext c, Store s, RowData row, String currency) {
    final token = financeRequestToken();
    open(
        c,
        _PlanningForm(
            row['kind'] == 'Debt'
                ? 'Record repayment'
                : 'Record money received',
            {
              'account': row['account'],
              'day': today,
              'principal': '0',
              'interest': '0',
              'fee': '0',
            },
            (f) => [
                  f.pick('account', 'Payment account',
                      _planningAccounts(s, currency: currency)),
                  f.date('day', 'Date', future: false),
                  f.text('principal', 'Principal ($currency)', number: true),
                  f.text('interest', 'Interest', number: true),
                  f.text('fee', 'Fees', number: true),
                ],
            (v) => s.recordObligationPayment(
                row['id'],
                _selected(v, 'account'),
                v['day'],
                _formAmount(v, 'principal'),
                _formAmount(v, 'interest'),
                _formAmount(v, 'fee'),
                token)));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider), loans = s.rows('loans');
    final accounts = {for (final a in s.rows('accounts')) a['id']: a};
    final cards = accounts.values
        .where((r) => r['type'] == 'Credit card' && r['demo'] != 1);
    final obligations = <String, (int, int)>{};
    for (final row in loans) {
      final account = accounts[row['account']];
      if (account == null) continue;
      final currency = s.accountCurrency(account),
          outstanding = s.outstanding(row);
      final totals = obligations[currency] ?? (0, 0);
      obligations[currency] = row['kind'] == 'Debt'
          ? (totals.$1 + outstanding, totals.$2)
          : (totals.$1, totals.$2 + outstanding);
    }
    for (final card in cards) {
      final currency = s.accountCurrency(card),
          totals = obligations[currency] ?? (0, 0);
      final owed = -s.balance(card);
      obligations[currency] = (totals.$1 + (owed > 0 ? owed : 0), totals.$2);
    }
    return screen(
        'Financial obligations',
        feed([
          Wrap(spacing: 8, children: [
            ActionChip(
                label: const Text('Add borrowed money'),
                onPressed: () => editLoan(c, s, 'Debt')),
            ActionChip(
                label: const Text('Add money lent'),
                onPressed: () => editLoan(c, s, 'Lending')),
            ActionChip(
                label: const Text('Credit card account'),
                onPressed: () => open(
                    c,
                    const Editor(
                        kind: 'Account', initialAccountType: 'Credit card'))),
          ]),
          for (final e in obligations.entries)
            metricGrid(c, {
              'You owe (${e.key})': s.money(e.value.$1, currency: e.key),
              'Owed to you (${e.key})': s.money(e.value.$2, currency: e.key),
            }),
          heading('Repayment commitments'),
          if (loans.isEmpty && cards.isEmpty) note('No obligations recorded.'),
          for (final row in [
            ...loans
          ]..sort((a, b) => (a['due'] as String).compareTo(b['due'])))
            Builder(builder: (_) {
              final account = accounts[row['account']];
              final currency = account == null
                  ? s.pref('currency', 'LKR')
                  : s.accountCurrency(account);
              final outstanding = s.outstanding(row),
                  closed = row['closed'] == 1;
              return panel(c, [
                heading(row['name'],
                    action:
                        link('Edit', () => editLoan(c, s, row['kind'], row))),
                Text(row['kind'] == 'Debt' ? 'Borrowed' : 'Lent'),
                Text(
                    'Original ${s.money(row['principal'], currency: currency)} | Outstanding ${s.money(outstanding, currency: currency)}'),
                Text(closed
                    ? 'Closed'
                    : outstanding == 0
                        ? 'Paid in full'
                        : "${(row['due'] as String).compareTo(today) < 0 ? 'Overdue' : 'Due'} ${row['due']} | ${row['schedule']}"),
                if (row['installment'] > 0)
                  Text(
                      "Expected principal ${s.money(row['installment'], currency: currency)}"),
                if (!s.privacyMode && row['rate'] > 0)
                  Text("Annual rate ${decimal(row['rate'])}%"),
                if ((row['notes'] as String).isNotEmpty) note(row['notes']),
                if (!closed && outstanding > 0)
                  FilledButton.tonal(
                      onPressed: () => payLoan(c, s, row, currency),
                      child: const Text('Record payment')),
                if (!closed && outstanding == 0)
                  link('Close obligation', () async {
                    if (await confirm(c, 'Close obligation?',
                            'Repayment records and transactions will be kept.') &&
                        c.mounted) {
                      await guard(c, () => s.closeObligation(row['id']));
                    }
                  }),
                for (final payment in s
                    .rows('repayments')
                    .where((r) => r['loan'] == row['id']))
                  note(
                      "${payment['day']} | Principal ${s.money(payment['principal'], currency: currency)} | Interest ${s.money(payment['interest'], currency: currency)} | Fees ${s.money(payment['fee'], currency: currency)}"),
              ]);
            }),
          if (cards.isNotEmpty) heading('Credit cards'),
          for (final card in cards)
            ListTile(
                title: Text(card['name']),
                subtitle: Text(
                    "Outstanding ${s.money((-s.balance(card)).clamp(0, 99999999999999), currency: s.accountCurrency(card))}"
                    "${card['cardDue'] == null ? '' : ' | Due ${card['cardDue']}'}"),
                onTap: () => open(c, AccountDetail(card))),
        ]));
  }
}

void _payCreditCard(BuildContext c, Store s, RowData card) {
  final token = financeRequestToken(), currency = s.accountCurrency(card);
  open(
      c,
      _PlanningForm(
          'Pay credit card',
          {'account': null, 'amount': '', 'day': today},
          (f) => [
                Text(card['name']),
                f.pick(
                    'account',
                    'Funding account',
                    _planningAccounts(s, currency: currency)
                        .where((r) => r['type'] != 'Credit card')
                        .toList()),
                f.text('amount', 'Payment amount ($currency)', number: true),
                f.date('day', 'Payment date', future: false),
              ],
          (v) => s.saveFinance({
                'kind': 'Transfer',
                'account': _selected(v, 'account'),
                'destination': card['id'],
                'amount': _formAmount(v, 'amount', positive: true),
                'day': v['day'],
                'description': 'Credit card payment',
                'requestId': token
              })));
}

class _FinanceReminderSettings extends ConsumerWidget {
  const _FinanceReminderSettings();
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    const types = {
      'budget': 'Budget thresholds',
      'payments': 'Upcoming bills',
      'overdue': 'Overdue payments',
      'subscriptions': 'Subscription renewals',
      'savings': 'Savings contributions',
      'deposits': 'Fixed deposit maturities',
      'loans': 'Loan and card payments',
    };
    return screen(
        'Finance reminders',
        feed([
          SwitchListTile(
              title: const Text('App notifications'),
              value: s.pref('notifications', '0') == '1',
              onChanged: (v) => guard(c, () => remindersEnabled(c, s, v))),
          for (final entry in types.entries)
            SwitchListTile(
                title: Text(entry.value),
                value: s.pref('finance_notify_${entry.key}', '1') == '1',
                onChanged: (v) => guard(
                    c,
                    () => s.setting(
                        'finance_notify_${entry.key}', v ? '1' : '0'))),
        ]));
  }
}
