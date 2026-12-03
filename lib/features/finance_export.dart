part of '../main.dart';

String _safeCsvCell(Object? value) {
  final text = value?.toString() ?? '';
  return RegExp(r'^\s*[=+\-@\t\r\n]').hasMatch(text) ? "'$text" : text;
}

Uint8List financeCsv(Store store, FinanceReport report) {
  if (store.privacyMode)
    throw StateError('Reveal financial amounts before exporting.');
  final accountNames = {
    for (final row in store.rows('accounts')) row['id']: row['name']
  };
  final categories = {
    for (final row in store.rows('categories')) row['id']: _categoryName(row)
  };
  final subcategories = {
    for (final row in store.rows('finance_subcategories'))
      row['id']: row['name']
  };
  String time(int? minute) => minute == null
      ? ''
      : '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
  final lines = <List<dynamic>>[
    [
      'Transaction ID',
      'Date',
      'Time',
      'Type',
      'Amount',
      'Currency',
      'Account',
      'Destination account',
      'Category',
      'Subcategory',
      'Description',
      'Fee',
      'Tags',
      'Movement',
      'Original expense ID',
      'Split allocations'
    ],
    for (final row in report.records)
      [
        row['id'],
        row['day'],
        time(row['minute']),
        financeKind(row),
        decimal(row['amount']),
        store.accountCurrency(report.accounts[row['account']]!),
        _safeCsvCell(accountNames[row['account']]),
        _safeCsvCell(accountNames[row['destination']]),
        _safeCsvCell(categories[row['category']]),
        _safeCsvCell(subcategories[row['subcategory']]),
        _safeCsvCell(row['description']),
        decimal(row['fee'] as int? ?? 0),
        _safeCsvCell(financeTags(row).join(', ')),
        financeMovements.contains(financeKind(row))
            ? 'Internal transfer'
            : financeKind(row) == 'Refund'
                ? 'Purchase refund'
                : '',
        row['refundOf'] ?? '',
        _safeCsvCell(financeSplits(row)
            .map((r) => [
                  categories[r['category']],
                  subcategories[r['subcategory']],
                  decimal(r['amount']),
                ].whereType<String>().join(' / '))
            .join(' | ')),
      ],
  ];
  return Uint8List.fromList(
      utf8.encode(const ListToCsvConverter().convert(lines)));
}

const _reportPdfSections = [
  'Cash flow',
  'Category breakdown',
  'Account balances',
  'Budget summary',
  'Savings summary',
  'Net worth',
  'App activity',
];

String _pdfText(String value) => String.fromCharCodes(value.runes
    .map((point) => point == 10 || point >= 32 && point <= 255 ? point : 63));

Future<Uint8List> financePdf(
    Store s, FinanceReport report, Set<String> sections) async {
  if (s.privacyMode)
    throw StateError('Reveal financial amounts before exporting.');
  final currency = report.filter.currency ?? s.pref('currency', 'LKR');
  final period = report.filter.period ??
      FinancePeriod.preset('This Month', DateTime.now());
  final summary = report.summary;
  final document = pw.Document(title: 'XTrack financial report');
  String money(int amount) => s.money(amount, currency: currency);
  pw.Widget heading(String title) => pw.Header(level: 1, text: title);
  pw.Widget line(String text) => pw.Paragraph(text: _pdfText(text));
  pw.Widget figures(List<String> headers, List<List<String>> values) =>
      pw.TableHelper.fromTextArray(
        headers: headers,
        data: [for (final row in values) row.map(_pdfText).toList()],
        headerDecoration: const pw.BoxDecoration(color: PdfColors.green100),
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
        cellStyle: const pw.TextStyle(fontSize: 9),
        cellPadding: const pw.EdgeInsets.all(5),
      );
  final categories = _groupExpenses(report.expenses)
      .entries
      .where((r) => r.value != 0)
      .toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final points = report.cashPoints(period,
      grouping: period.days <= 14 ? 'Daily' : 'Monthly');
  final maximum = points.fold<int>(
      1,
      (v, p) => [v, p.income.abs(), p.expenses.abs()]
          .reduce((a, b) => a > b ? a : b));
  document.addPage(pw.MultiPage(
    maxPages: 500,
    footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${context.pageNumber}')),
    build: (_) => [
      pw.Header(level: 0, text: 'XTrack financial report'),
      line(
          '${dayKey(period.start)} to ${dayKey(shift(period.end, -1))} | $currency'),
      if (report.filter.account != null)
        line('Account ${label(s, 'accounts', report.filter.account)}'),
      if (report.filter.kind != null) line('Type ${report.filter.kind}'),
      if (report.filter.category != null)
        line('Category ${_reportCategory(s, report.filter.category)}'),
      if (report.filter.subcategory != null)
        line(
            'Subcategory ${label(s, 'finance_subcategories', report.filter.subcategory)}'),
      if (report.filter.tags.isNotEmpty)
        line('Tags (any): ${report.filter.tags.join(', ')}'),
      figures([
        'Recorded income',
        'Net expenses',
        'Income less expenses'
      ], [
        [money(summary.income), money(summary.expenses), money(summary.net)],
      ]),
      if (sections.contains('Cash flow')) ...[
        heading('Recorded cash flow'),
        figures([
          'Period',
          'Income',
          'Net expenses'
        ], [
          for (final p in points) [p.label, money(p.income), money(p.expenses)]
        ]),
        if (points.isNotEmpty && maximum > 1 && points.length <= 12) ...[
          line(
              'Relative amounts | Green income, red net expenses. Negative expenses are refunds in excess of spending.'),
          for (final p in points)
            pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 3),
                child: pw.Row(children: [
                  pw.SizedBox(
                      width: 60,
                      child: pw.Text(p.label,
                          style: const pw.TextStyle(fontSize: 8))),
                  pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Container(
                            width: 180 * p.income.abs() / maximum,
                            height: 4,
                            color: PdfColors.green700),
                        pw.SizedBox(height: 2),
                        pw.Container(
                            width: 180 * p.expenses.abs() / maximum,
                            height: 4,
                            color: PdfColors.red700),
                      ]),
                ])),
        ],
      ],
      if (sections.contains('Category breakdown')) ...[
        heading('Expense category breakdown'),
        if (categories.isEmpty)
          line('No expense allocations in this period.')
        else
          figures([
            'Category',
            'Net expense'
          ], [
            for (final entry in categories)
              [_reportCategory(s, entry.key), money(entry.value)]
          ]),
      ],
      if (sections.contains('Account balances')) ...[
        heading('Current account balances'),
        figures([
          'Account',
          'Type',
          'Opening',
          'Current'
        ], [
          for (final row in report.accounts.values
              .where((r) => r['demo'] != 1 && s.accountCurrency(r) == currency))
            [
              row['name'],
              row['type'],
              money(row['opening']),
              money(s.balance(row))
            ],
        ]),
      ],
      if (sections.contains('Budget summary')) ...[
        heading('Budget summary by full budget period'),
        figures([
          'Budget',
          'Allocated',
          'Spent',
          'Remaining'
        ], [
          for (final row in _reportBudgetRows(s, period, currency))
            [
              row['title'] ?? row['category'],
              money(s.budgetUsage(row).allocation),
              money(s.budgetUsage(row).spent),
              money(s.budgetUsage(row).remaining)
            ],
        ]),
      ],
      if (sections.contains('Savings summary')) ...[
        heading('Current savings allocations'),
        figures([
          'Goal',
          'Target',
          'Allocated',
          'Target date'
        ], [
          for (final row in s.rows('goals').where((r) =>
              r['demo'] != 1 &&
              report.accounts[r['savingsAccount']] != null &&
              s.accountCurrency(report.accounts[r['savingsAccount']]!) ==
                  currency))
            [
              row['name'],
              money(row['target']),
              money(row['current']),
              row['day']
            ],
        ]),
      ],
      if (sections.contains('Net worth')) ...[
        heading('Current net worth'),
        for (final totals in [s.financeTotals(currency: currency)])
          figures([
            'Assets',
            'Liabilities',
            'Net worth'
          ], [
            [
              money(totals.assets),
              money(totals.liabilities),
              money(totals.netWorth)
            ]
          ]),
      ],
      if (sections.contains('App activity')) ...[
        heading('App activity'),
        line(
            "Habit check-ins ${s.rows('habit_logs').where((r) => period.contains(r['day'])).length}"),
        line(
            "Tasks completed ${s.rows('tasks').where((r) => r['completed'] != null && period.contains(r['completed'])).length}"),
      ],
      line(
          'Expenses include recorded fees and are reduced by eligible refunds. Internal transfers, reconciliation and loan principal are outside recorded income and expenses.'),
    ],
  ));
  return document.save();
}

class _FinanceExportPage extends ConsumerStatefulWidget {
  const _FinanceExportPage(this.initial);
  final FinanceFilter initial;
  @override
  ConsumerState<_FinanceExportPage> createState() => _FinanceExportState();
}

class _FinanceExportState extends ConsumerState<_FinanceExportPage> {
  late int? account = widget.initial.account,
      category = widget.initial.category,
      subcategory = widget.initial.subcategory;
  late String? kind = widget.initial.kind, unit = widget.initial.currency;
  late Set<String> tags = {...widget.initial.tags};
  late FinancePeriod period = widget.initial.period ??
      FinancePeriod.preset('This Month', DateTime.now());
  final sections = {
    'Cash flow',
    'Category breakdown',
    'Budget summary',
    'Savings summary'
  };
  bool exporting = false;

  Future<void> export(BuildContext c, Store s, FinanceReport report,
      {required bool pdf, required bool share}) async {
    if (exporting || s.privacyMode) return;
    setState(() => exporting = true);
    try {
      if (!await confirm(c, 'Export sensitive financial information?',
          'The exported report contains unencrypted financial data. Choose where to save or who receives the file.'))
        return;
      if (!mounted) return;
      await guard(c, () async {
        final bytes = pdf
            ? await financePdf(s, report, {...sections})
            : financeCsv(s, report);
        if (!mounted) return;
        final saved = await Vault.device
            .invokeMethod<bool>(share ? 'shareReport' : 'report', {
          'name':
              'XTrack-Finance-${dayKey(shift(period.end, -1))}.${pdf ? 'pdf' : 'csv'}',
          'mime': pdf ? 'application/pdf' : 'text/csv',
          'bytes': bytes,
        });
        if (saved == true && !share && mounted) message(c, 'Report saved');
      });
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    final accounts = s.rows('accounts').where((r) => r['demo'] != 1).toList();
    final selected = accounts.where((r) => r['id'] == account).firstOrNull;
    final currency = selected == null
        ? unit ?? s.pref('currency', 'LKR')
        : s.accountCurrency(selected);
    final csv = FinanceReport(
        s,
        FinanceFilter(
            period: period,
            currency: selected == null ? unit : currency,
            account: account,
            category: category,
            subcategory: subcategory,
            kind: kind,
            tags: tags));
    final pdf = FinanceReport(
        s,
        FinanceFilter(
            period: period,
            currency: currency,
            account: account,
            category: category,
            subcategory: subcategory,
            kind: kind,
            tags: tags));
    return Scaffold(
        appBar: AppBar(
            title: const Text('Finance exports'),
            actions: [_reportPrivacyButton(c, s)]),
        body: SafeArea(
            child: feed([
          if (exporting) const LinearProgressIndicator(),
          if (s.privacyMode) note('Reveal financial amounts to export.'),
          panel(c, [
            heading('Export selection'),
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Date range'),
                subtitle: Text(
                    '${dayKey(period.start)} to ${dayKey(shift(period.end, -1))}'),
                onTap: () async {
                  final chosen = await showDateRangePicker(
                      context: c,
                      firstDate: DateTime(1900),
                      lastDate: DateTime.now(),
                      initialDateRange: DateTimeRange(
                          start: period.start, end: shift(period.end, -1)));
                  if (mounted && chosen != null)
                    setState(() => period =
                        FinancePeriod(chosen.start, shift(chosen.end, 1)));
                }),
            _financePicker('Account', accounts, account,
                (v) => setState(() => account = v),
                optional: true, none: 'All accounts'),
            if (account == null)
              DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Currency'),
                  value: unit ?? 'All original currencies',
                  isExpanded: true,
                  items: [
                    for (final value in [
                      'All original currencies',
                      ...s.reportCurrencies
                    ])
                      DropdownMenuItem(value: value, child: Text(value))
                  ],
                  onChanged: (v) => setState(
                      () => unit = v == 'All original currencies' ? null : v)),
            _financePicker(
                'Category',
                s.rows('categories'),
                category,
                (v) => setState(() {
                      category = v;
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
                  (v) => setState(() => subcategory = v),
                  optional: true,
                  none: 'Entire category'),
            DropdownButtonFormField<String>(
                decoration:
                    const InputDecoration(labelText: 'Transaction type'),
                value: kind ?? 'All',
                isExpanded: true,
                items: [
                  for (final value in ['All', ...financeKinds])
                    DropdownMenuItem(value: value, child: Text(value))
                ],
                onChanged: (v) => setState(() => kind = v == 'All' ? null : v)),
            if (s.knownFinanceTags.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Match any selected tag'),
              Wrap(spacing: 8, children: [
                for (final name in s.knownFinanceTags)
                  FilterChip(
                      label: Text(name),
                      selected: tags.contains(name),
                      onSelected: (v) => setState(
                          () => v ? tags.add(name) : tags.remove(name)))
              ]),
            ],
          ]),
          panel(c, [
            heading('Transactions CSV'),
            Text(
                '${csv.records.length} matching records with original currencies.'),
            Wrap(spacing: 8, children: [
              FilledButton.tonal(
                  onPressed: exporting || s.privacyMode
                      ? null
                      : () => export(c, s, csv, pdf: false, share: false),
                  child: const Text('Save CSV')),
              OutlinedButton(
                  onPressed: exporting || s.privacyMode
                      ? null
                      : () => export(c, s, csv, pdf: false, share: true),
                  child: const Text('Share CSV')),
            ]),
          ]),
          panel(c, [
            heading('PDF report ($currency)'),
            note(
                'Account balances, budgets, savings and net worth summarize the currency when selected.'),
            for (final section in _reportPdfSections)
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(section),
                  value: sections.contains(section),
                  onChanged: (v) => setState(() => v == true
                      ? sections.add(section)
                      : sections.remove(section))),
            Wrap(spacing: 8, children: [
              FilledButton.tonal(
                  onPressed: exporting || s.privacyMode
                      ? null
                      : () => export(c, s, pdf, pdf: true, share: false),
                  child: const Text('Save PDF')),
              OutlinedButton(
                  onPressed: exporting || s.privacyMode
                      ? null
                      : () => export(c, s, pdf, pdf: true, share: true),
                  child: const Text('Share PDF')),
            ]),
          ]),
          link('Import legacy transaction CSV',
              () => guard(c, () => importCsv(c, s))),
        ])));
  }
}
