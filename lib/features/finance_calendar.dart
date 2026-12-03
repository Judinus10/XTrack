part of '../main.dart';

class _FinancialCalendar extends ConsumerStatefulWidget {
  const _FinancialCalendar();
  @override
  ConsumerState<_FinancialCalendar> createState() => _FinancialCalendarState();
}

class _FinancialCalendarState extends ConsumerState<_FinancialCalendar> {
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  String selected = today;

  void move(int offset) => setState(() {
        month = DateTime(month.year, month.month + offset);
        selected = dayKey(month);
      });

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    final start = shift(month, -((month.weekday - s.financeWeekStart) % 7));
    final period = FinancePeriod(month, DateTime(month.year, month.month + 1));
    final grouped = <String, List<CalendarFinanceEvent>>{};
    for (final entry in s.financialCalendar(period)) {
      grouped.putIfAbsent(entry.day, () => []).add(entry);
    }
    final events = grouped[selected] ?? [];
    return Scaffold(
        appBar: AppBar(
            title: const Text('Financial calendar'),
            actions: [_reportPrivacyButton(c, s)]),
        body: SafeArea(
            child: feed([
          Row(children: [
            IconButton(
                tooltip: 'Previous month',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => move(-1)),
            Expanded(
                child: Center(
                    child: Text('${months[month.month - 1]} ${month.year}'))),
            IconButton(
                tooltip: 'Next month',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => move(1)),
          ]),
          Table(children: [
            TableRow(children: [
              for (var i = 0; i < 7; i++)
                Center(
                    child: Text(weekdays[(s.financeWeekStart - 1 + i) % 7],
                        style: Theme.of(c).textTheme.labelSmall))
            ]),
            for (var week = 0; week < 6; week++)
              TableRow(children: [
                for (var offset = 0; offset < 7; offset++)
                  _calendarDay(c, shift(start, week * 7 + offset), grouped),
              ]),
          ]),
          Wrap(spacing: 12, children: [
            legend('Recorded', green),
            legend('Scheduled', Colors.blueGrey)
          ]),
          panel(c, [
            heading(selected),
            if (events.isEmpty)
              note('No recorded transactions or scheduled financial events.'),
            for (final event in events)
              if (event.source == 'Recorded')
                _transactionTile(c, s, event.row)
              else
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.event_outlined),
                    title: Text(event.name),
                    subtitle: Text('Scheduled | ${event.kind}'),
                    onTap: () => _openEvent(c, s, event)),
          ]),
        ])));
  }

  Widget _calendarDay(BuildContext c, DateTime date,
      Map<String, List<CalendarFinanceEvent>> grouped) {
    if (date.month != month.month) return const SizedBox(height: 48);
    final day = dayKey(date), entries = grouped[day] ?? [];
    final active = day == selected;
    return Semantics(
        button: true,
        selected: active,
        label: '$day, ${entries.length} financial events',
        child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => selected = day),
            child: Container(
                height: 48,
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: active
                        ? Theme.of(c).colorScheme.primaryContainer
                        : null),
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('${date.day}'),
                      SizedBox(
                          height: 8,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (entries.any((e) => e.source == 'Recorded'))
                              const Icon(Icons.circle, size: 5, color: green),
                            if (entries.any((e) => e.source == 'Scheduled'))
                              const Icon(Icons.circle,
                                  size: 5, color: Colors.blueGrey),
                          ])),
                    ]))));
  }

  void _openEvent(BuildContext c, Store s, CalendarFinanceEvent e) {
    if (e.kind.startsWith('Savings')) {
      open(c, _SavingsGoalDetail(e.row['id']));
    } else if (e.kind == 'Fixed deposit maturity' ||
        e.kind == 'Credit card due') {
      open(c, AccountDetail(e.row));
    } else if (e.kind == 'Loan repayment due' || e.kind == 'Receivable due') {
      open(c, const _ObligationsPage());
    } else {
      open(c, const _UpcomingPayments());
    }
  }
}

class _FinanceSettingsPage extends ConsumerWidget {
  const _FinanceSettingsPage();
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    Widget dropdown(
            String key, String title, List<String> values, String fallback) =>
        DropdownButtonFormField<String>(
            value: values.contains(s.pref(key, fallback))
                ? s.pref(key, fallback)
                : fallback,
            decoration: InputDecoration(labelText: title),
            isExpanded: true,
            items: [
              for (final value in values)
                DropdownMenuItem(
                    value: value,
                    child: Text(value, overflow: TextOverflow.ellipsis))
            ],
            onChanged: (value) {
              if (value != null) guard(c, () => s.setting(key, value));
            });
    final accounts = _planningAccounts(s);
    return screen(
        'Finance settings',
        feed([
          panel(c, [
            heading('Defaults'),
            dropdown('currency', 'Default and reporting currency',
                ['LKR', 'USD', 'EUR', 'GBP', 'INR'], 'LKR'),
            for (final (key, title) in [
              ('finance_income_account', 'Default income account'),
              ('finance_expense_account', 'Default expense account')
            ])
              _financePicker(
                  title,
                  accounts,
                  int.tryParse(s.pref(key, '')),
                  (value) =>
                      guard(c, () => s.setting(key, value?.toString() ?? '')),
                  optional: true,
                  none: 'Choose each time'),
            dropdown('finance_week', 'First day of week', ['Monday', 'Sunday'],
                'Monday'),
            dropdown('finance_budget_start', 'Monthly budget start day',
                [for (var i = 1; i <= 28; i++) '$i'], '1'),
            dropdown(
                'finance_transaction_date',
                'New transaction date',
                ['Current local date', 'Last recorded date'],
                'Current local date'),
            dropdown(
                'finance_transaction_time',
                'New transaction time',
                ['Current local time', 'Leave time blank'],
                'Current local time'),
          ]),
          panel(c, [
            heading('Privacy and management'),
            SwitchListTile(
                title: const Text('Hide balances and financial amounts'),
                value: s.privacyMode,
                onChanged: (value) =>
                    guard(c, () => s.setting('hidden', value ? '1' : '0'))),
            destination(c, 'Income categories', Icons.category_outlined,
                const _FinanceCategories('Income')),
            destination(c, 'Expense categories', Icons.category_outlined,
                const _FinanceCategories('Expense')),
            destination(
                c, 'Tags', Icons.label_outline, const _FinanceTagsPage()),
            destination(c, 'Financial reminders', Icons.notifications_outlined,
                const _FinanceReminderSettings()),
            destination(
                c,
                'Export finance data',
                Icons.file_download_outlined,
                _FinanceExportPage(
                    FinanceFilter(currency: s.pref('currency', 'LKR')))),
            destination(c, 'Security, backup and restore', Icons.lock_outline,
                const SettingsPage(security: true)),
          ]),
        ]));
  }
}

class _FinanceTagsPage extends ConsumerWidget {
  const _FinanceTagsPage();
  Future<void> rename(BuildContext c, Store s, [String? tag]) async {
    final next = await prompt(c, tag == null ? 'New tag' : 'Rename tag',
        initial: tag ?? '');
    if (c.mounted && next != null)
      await guard(
          c, () => s.updateFinanceTag(existing: tag, replacement: next));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    return screen(
        'Transaction tags',
        feed([
          link('Add tag', () => rename(c, s)),
          if (s.knownFinanceTags.isEmpty)
            note('Tags added to transactions appear here.'),
          for (final tag in s.knownFinanceTags)
            ListTile(
                title: Text(tag),
                onTap: () => rename(c, s, tag),
                trailing: IconButton(
                    tooltip: 'Remove tag',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      if (await confirm(c, 'Remove this tag?',
                              'The tag will be removed from transactions and templates. Financial records are kept.') &&
                          c.mounted) {
                        await guard(c, () => s.updateFinanceTag(existing: tag));
                      }
                    })),
        ]));
  }
}
