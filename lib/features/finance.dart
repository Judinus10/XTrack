part of '../main.dart';

const _financeActions = {
  'Income': 'Add Income',
  'Expense': 'Add Expense',
  'Transfer': 'Transfer',
  'Withdrawal': 'Withdraw Money',
  'Deposit': 'Deposit Money',
  'Savings transfer': 'Savings transfer',
  'Fixed deposit placement': 'Fixed deposit placement',
  'Refund': 'Record Refund',
  'Balance adjustment': 'Reconcile Account',
};

Future<void> _financeAdd(BuildContext c, {int? account}) async {
  final choices =
      _financeActions.entries.where((e) => e.key != 'Balance adjustment');
  final action =
      await choose(c, 'New transaction', choices.map((e) => e.value).toList());
  if (action != null && c.mounted) {
    open(
        c,
        _FinanceEditor(choices.firstWhere((e) => e.value == action).key,
            initialAccount: account));
  }
}

String _categoryName(RowData row) => switch ((row['kind'], row['name'])) {
      ('Income', 'Freelance') => 'Freelance income',
      ('Income', 'Other') => 'Other income',
      (_, final String name) => name,
      _ => '',
    };

Widget _financePicker(
    String title, List<RowData> rows, int? value, ValueChanged<int?> onChanged,
    {bool optional = false, String none = 'None'}) {
  return InputDecorator(
    decoration: InputDecoration(labelText: title),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<int>(
        value: rows.any((row) => row['id'] == value) ? value : null,
        hint: Text(optional ? none : 'Choose $title'),
        isExpanded: true,
        isDense: true,
        items: [
          if (optional) DropdownMenuItem<int>(child: Text(none)),
          for (final row in rows)
            DropdownMenuItem<int>(
                value: row['id'],
                child:
                    Text(_categoryName(row), overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onChanged,
      ),
    ),
  );
}

class _FinanceEditor extends ConsumerStatefulWidget {
  const _FinanceEditor(this.kind,
      {this.row, this.initialAccount, this.sample, this.initialPurchase});
  final String kind;
  final RowData? row;
  final int? initialAccount, initialPurchase;
  final RowData? sample;

  @override
  ConsumerState<_FinanceEditor> createState() => _FinanceEditorState();
}

class _FinanceEditorState extends ConsumerState<_FinanceEditor> {
  final form = GlobalKey<FormState>();
  final fields = <String, TextEditingController>{};
  final requestId = base64UrlEncode(Vault.random(24));
  late String day;
  int? minute;
  late List<RowData> splits;
  int? account, destination, category, subcategory, purchase;
  String? receipt;
  bool busy = false, picking = false;

  String get kind => widget.kind;
  bool get moved => financeMovements.contains(kind);
  bool get adjustment => kind == 'Balance adjustment';
  bool get ordinary => kind == 'Income' || kind == 'Expense';
  bool get readOnly => adjustment && widget.row != null;
  int? get id => widget.row?['id'];

  @override
  void initState() {
    super.initState();
    final s = ref.read(storeProvider);
    final RowData row = widget.row ?? widget.sample ?? {};
    final now = DateTime.now();
    var suggestedDay = dayKey(now);
    if (s.pref('finance_transaction_date', 'Current local date') == 'Last recorded date') {
      final last = s.rows('transactions').where((r) => r['demo'] != 1).fold<RowData?>(
        null, (prior, row) => prior == null || row['id'] > prior['id'] ? row : prior);
      final lastDay = last?['day'] as String?;
      if (lastDay != null && lastDay.compareTo(suggestedDay) <= 0) suggestedDay = lastDay;
    }
    day = widget.row?['day'] ?? suggestedDay;
    minute = widget.row != null
        ? row['minute']
        : s.pref('finance_transaction_time', 'Current local time') ==
                'Leave time blank'
            ? null
            : now.hour * 60 + now.minute;
    final suggested = (kind == 'Income' || kind == 'Expense')
        ? int.tryParse(s.pref(
            kind == 'Income'
                ? 'finance_income_account'
                : 'finance_expense_account',
            ''))
        : null;
    account = row['account'] ??
        widget.initialAccount ??
        (s.rows('accounts').any((r) =>
                r['id'] == suggested && r['archived'] == 0 && r['demo'] != 1)
            ? suggested
            : null);
    destination = row['destination'];
    category = row['category'];
    subcategory = row['subcategory'];
    purchase = row['refundOf'] ?? widget.initialPurchase;
    receipt = widget.row?['receipt'];
    splits = financeSplits(row);
    for (final key in [
      'amount',
      'fee',
      'description',
      'paymentMethod',
      'reference',
      'tags',
      'reason'
    ]) {
      final value = row[key];
      fields[key] = TextEditingController(
          text: switch (key) {
        'amount' || 'fee' => value is int && value != 0 ? decimal(value) : '',
        'tags' => financeTags(row).join(', '),
        _ => value as String? ?? '',
      });
    }
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    final unused = receipt;
    if (unused != null && unused != widget.row?['receipt']) {
      unawaited(_deleteManagedImage(unused));
    }
    super.dispose();
  }

  String value(String key) => fields[key]?.text.trim() ?? '';

  Widget field(String key, String title,
          {bool number = false, bool optional = true}) =>
      TextFormField(
        controller: fields[key],
        maxLength: number
            ? 16
            : key == 'description' || key == 'tags'
                ? 500
                : 100,
        keyboardType: number
            ? TextInputType.numberWithOptions(decimal: true, signed: adjustment)
            : TextInputType.text,
        decoration: InputDecoration(labelText: title, counterText: ''),
        onChanged: number ? (_) => setState(() {}) : null,
        validator: (input) {
          if (value(key).isEmpty) return optional ? null : 'Enter $title';
          if (number) {
            final parsed = minor(value(key));
            if (parsed == null ||
                (!adjustment && parsed < 0) ||
                (key == 'amount' && !adjustment && parsed == 0)) {
              return 'Enter a valid amount with up to two decimal places';
            }
          }
          return null;
        },
      );

  RowData record() => {
        'kind': kind,
        'account': account,
        'destination': destination,
        'category': category,
        'subcategory': subcategory,
        'refundOf': purchase,
        'amount': minor(value('amount')),
        'fee': minor(value('fee')) ?? 0,
        'day': day,
        'minute': minute,
        'description': value('description'),
        'paymentMethod': value('paymentMethod'),
        'reference': value('reference'),
        'receipt': receipt,
        'reason': value('reason'),
        'tags': jsonEncode(value('tags').split(',')),
        'splits': jsonEncode(splits),
        'requestId': requestId,
      };

  Future<void> save() async {
    if (busy || picking || form.currentState?.validate() != true) return;
    if (moved &&
        value('fee').isNotEmpty &&
        (minor(value('fee')) == null || minor(value('fee'))! < 0)) {
      message(context, 'Enter a valid transaction fee');
      return;
    }
    setState(() => busy = true);
    final store = ref.read(storeProvider);
    final oldReceipt = widget.row?['receipt'] as String?;
    await guard(context, () async {
      await store.saveFinance(record(),
          id: id, actualBalance: adjustment ? minor(value('amount')) : null);
      final savedReceipt = receipt;
      receipt = null;
      if (savedReceipt != null && savedReceipt != oldReceipt && mounted) {
        await _acknowledgeImageAttachment(context, savedReceipt);
      }
      if (oldReceipt != savedReceipt) {
        await _deleteImageWhenUnused(store, oldReceipt);
      }
      if (mounted) {
        if (moved) {
          final balances = store
              .rows('accounts')
              .where((row) => row['id'] == account || row['id'] == destination)
              .map((row) =>
                  "${row['name']}: ${store.money(store.balance(row), currency: store.accountCurrency(row))}");
          message(context, 'Saved. ${balances.join(' | ')}');
        }
        Navigator.pop(context);
      }
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> delete() async {
    if (busy) return;
    setState(() => busy = true);
    if (await confirm(context, 'Delete transaction?',
        'Account balances and reports will update. You can recover the record from Recently deleted.')) {
      if (!mounted) return;
      await guard(context, () async {
        final transaction = id;
        if (transaction == null) return;
        await ref.read(storeProvider).remove('transactions', transaction);
        if (mounted) Navigator.pop(context);
      });
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> saveTemplate() async {
    if (busy || picking || !ordinary || form.currentState?.validate() != true)
      return;
    setState(() => busy = true);
    final name = await prompt(context, 'Template name');
    if (!mounted) return;
    if (name != null && name.isNotEmpty) {
      await guard(context, () async {
        final sample = record();
        for (final key in [
          'day',
          'minute',
          'receipt',
          'reference',
          'requestId'
        ]) {
          sample.remove(key);
        }
        await ref.read(storeProvider).save(
            'finance_templates', {'name': name, 'sample': jsonEncode(sample)});
        if (mounted) message(context, 'Template saved');
      });
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> selectReceipt(bool camera) async {
    if (picking || busy) return;
    setState(() => picking = true);
    try {
      final path = await _selectAndPreviewImage(context, camera: camera);
      if (path == null) return;
      if (!mounted) {
        await _deleteManagedImage(path);
        return;
      }
      final previous = receipt;
      setState(() => receipt = path);
      if (previous != null && previous != widget.row?['receipt']) {
        await _deleteManagedImage(previous);
      }
      await _acknowledgeRecoveredImage(path);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> removeReceipt() async {
    final previous = receipt;
    setState(() => receipt = null);
    if (previous != null && previous != widget.row?['receipt']) {
      await _deleteManagedImage(previous);
    }
  }

  Widget receiptOptions(BuildContext c) => Wrap(spacing: 8, children: [
        if (receipt != null)
          OutlinedButton(
              onPressed: () => open(
                  c,
                  Scaffold(
                    appBar: AppBar(title: const Text('Receipt')),
                    body: Center(
                        child: InteractiveViewer(
                      child: Image.file(File(receipt!),
                          errorBuilder: (_, __, ___) =>
                              const Text('Receipt file is unavailable')),
                    )),
                  )),
              child: const Text('View receipt')),
        OutlinedButton(
            onPressed: picking || busy ? null : () => selectReceipt(false),
            child:
                Text(receipt == null ? 'Choose receipt' : 'Replace receipt')),
        OutlinedButton(
            onPressed: picking || busy ? null : () => selectReceipt(true),
            child: const Text('Take photo')),
        if (receipt != null)
          TextButton(
              onPressed: busy || picking ? null : removeReceipt,
              child: const Text('Remove receipt')),
      ]);

  Future<void> selectDate() async {
    final date = await showDatePicker(
        context: context,
        initialDate: DateTime.parse(day),
        firstDate: DateTime(1900),
        lastDate: DateTime.now());
    if (date != null && mounted) setState(() => day = dayKey(date));
  }

  Future<void> selectTime() async {
    final selectedMinute =
        minute ?? DateTime.now().hour * 60 + DateTime.now().minute;
    final time = await showTimePicker(
        context: context,
        initialTime:
            TimeOfDay(hour: selectedMinute ~/ 60, minute: selectedMinute % 60));
    if (time != null && mounted)
      setState(() => minute = time.hour * 60 + time.minute);
  }

  List<RowData> categories(Store s, String type, int? current) => s
      .rows('categories')
      .where((r) =>
          r['kind'] == type && (r['archived'] != 1 || r['id'] == current))
      .toList();

  List<RowData> subcategories(Store s, int? parent, int? current) => s
      .rows('finance_subcategories')
      .where((r) =>
          r['category'] == parent && (r['archived'] != 1 || r['id'] == current))
      .toList();

  Future<void> editSplit(Store s, {int? index}) async {
    final existing = index == null ? null : splits[index];
    int? parent = existing?['category'], child = existing?['subcategory'];
    String amount = existing == null ? '' : decimal(existing['amount']);
    String? error;
    final split = await showDialog<RowData>(
        context: context,
        builder: (dialog) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                  title: Text(index == null ? 'Add split' : 'Edit split'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    _financePicker(
                        'Category',
                        categories(s, 'Expense', parent),
                        parent,
                        (id) => update(() {
                              parent = id;
                              child = null;
                            })),
                    _financePicker(
                        'Subcategory',
                        subcategories(s, parent, child),
                        child,
                        (id) => update(() => child = id),
                        optional: true),
                    TextFormField(
                        initialValue: amount,
                        onChanged: (text) => amount = text,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                            labelText: 'Amount', errorText: error)),
                  ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () {
                          final parsed = minor(amount);
                          if (parent == null || parsed == null || parsed <= 0) {
                            update(() => error =
                                'Choose a category and enter a positive amount');
                            return;
                          }
                          Navigator.pop(dialog, <String, Object?>{
                            'category': parent,
                            'subcategory': child,
                            'amount': parsed,
                          });
                        },
                        child: const Text('Save split')),
                  ],
                )));
    if (split != null && mounted) {
      setState(() {
        if (index == null) {
          splits.add(split);
        } else {
          splits[index] = split;
        }
      });
    }
  }

  int _balanceBeforeEdit(Store s, RowData row) =>
      s.balance(row) -
      s.ledger
          .where((r) =>
              id != null && r['tx'] == id && r['account_id'] == row['id'])
          .fold<int>(0, (sum, r) => sum + (r['delta'] as int));

  Widget _balancePreview(Store s, RowData row, int delta) {
    final before = _balanceBeforeEdit(s, row);
    final currency = s.accountCurrency(row);
    return ListTile(
      title: Text(row['name']),
      subtitle: Text(
          'Before movement ${s.money(before, currency: currency)}\nAfter movement ${s.money(before + delta, currency: currency)}'),
    );
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    if (s.privacyMode && widget.row != null && !readOnly) {
      return Scaffold(
          appBar:
              AppBar(title: Text(kind), actions: [_reportPrivacyButton(c, s)]),
          body: SafeArea(
              child: feed([
            note('Reveal financial amounts to view or edit this transaction.')
          ])));
    }
    if (readOnly) {
      final row = widget.row!;
      final source =
          s.rows('accounts').firstWhere((r) => r['id'] == row['account']);
      return screen(
          'Balance adjustment',
          feed([
            panel(c, [
              heading(source['name']),
              Text('${row['day']} · ${clock(c, row['minute'])}'),
              note(
                  '${row['kind'] == 'Income' ? '+' : '−'}${s.money(row['amount'], currency: s.accountCurrency(source))}'),
              if (row['recordedBalance'] is int)
                Text(
                    'Recorded balance ${s.money(row['recordedBalance'], currency: s.accountCurrency(source))}'),
              if (row['actualBalance'] is int)
                Text(
                    'Actual balance ${s.money(row['actualBalance'], currency: s.accountCurrency(source))}'),
              Text(row['reason'] ?? ''),
              if ((row['description'] as String).isNotEmpty)
                note(row['description']),
            ]),
          ]));
    }
    final accounts = s
        .rows('accounts')
        .where((r) =>
            r['demo'] == (widget.row?['demo'] ?? 0) &&
            (r['archived'] == 0 ||
                r['id'] == widget.row?['account'] ||
                r['id'] == widget.row?['destination']))
        .toList();
    final sources = accounts
        .where((r) =>
            (kind != 'Withdrawal' || r['type'] == 'Bank account') &&
            (kind != 'Deposit' || r['type'] == 'Cash'))
        .toList();
    if (account == null && sources.length == 1) account = sources.single['id'];
    final source = sources.where((r) => r['id'] == account).firstOrNull;
    final targets = moved
        ? accounts
            .where((r) =>
                r['id'] != account &&
                (source == null ||
                    s.accountCurrency(r) == s.accountCurrency(source)) &&
                (kind != 'Withdrawal' || r['type'] == 'Cash') &&
                (kind != 'Deposit' || r['type'] == 'Bank account') &&
                (kind != 'Savings transfer' ||
                    r['type'] == 'Savings account') &&
                (kind != 'Fixed deposit placement' ||
                    r['type'] == 'Fixed deposit'))
            .toList()
        : <RowData>[];
    if (destination == null && source != null && targets.length == 1) {
      destination = targets.single['id'];
    }
    final target = targets.where((r) => r['id'] == destination).firstOrNull;
    final currency =
        source == null ? s.pref('currency', 'LKR') : s.accountCurrency(source);
    final amount = minor(value('amount')) ?? 0;
    final fee = minor(value('fee')) ?? 0;
    final purchases = kind == 'Refund'
        ? recent(s)
            .where((r) =>
                financeKind(r) == 'Expense' &&
                r['demo'] == (widget.row?['demo'] ?? 0))
            .map((r) => {
                  'id': r['id'],
                  'name':
                      "${r['day']} · ${r['description'].toString().isEmpty ? label(s, 'categories', r['category']) : r['description']} · ${decimal(r['amount'])}",
                })
            .toList()
        : <RowData>[];
    final recorded = !adjustment || source == null
        ? 0
        : (source['opening'] as int) +
            s.ledger
                .where((r) =>
                    r['account_id'] == source['id'] &&
                    ((r['day'] as String).compareTo(day) < 0 ||
                        (r['day'] == day &&
                            (s
                                        .rows('transactions')
                                        .where((row) => row['id'] == r['tx'])
                                        .firstOrNull?['minute'] as int? ??
                                    0) <=
                                (minute ?? 1439))))
                .fold<int>(0, (sum, r) => sum + (r['delta'] as int));
    final title = id == null ? _financeActions[kind] ?? kind : 'Edit $kind';
    final widgets = <Widget>[
      _financePicker(
          moved ? 'From account' : 'Account',
          sources,
          account,
          (id) => setState(() {
                account = id;
                destination = null;
              })),
      if (moved)
        _financePicker('To account', targets, destination,
            (id) => setState(() => destination = id)),
      if (sources.isEmpty || (moved && targets.isEmpty))
        link('Create account', () => edit(c, 'Account')),
      if (kind == 'Refund')
        _financePicker('Original expense', purchases, purchase,
            (id) => setState(() => purchase = id)),
      field('amount',
          adjustment ? 'Actual balance ($currency)' : 'Amount ($currency)',
          number: true, optional: false),
      if (moved)
        field(
            'fee',
            switch (kind) {
              'Withdrawal' => 'ATM fee (optional)',
              'Deposit' => 'Deposit charge (optional)',
              _ => 'Transaction fee (optional)',
            },
            number: true),
      if (ordinary) ...[
        _financePicker(
            'Category',
            categories(s, kind, category),
            category,
            (id) => setState(() {
                  category = id;
                  subcategory = null;
                })),
        link('Manage categories', () => open(c, _FinanceCategories(kind))),
      ],
      Wrap(spacing: 8, children: [
        OutlinedButton.icon(
            onPressed: selectDate,
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(day)),
        OutlinedButton.icon(
            onPressed: selectTime,
            icon: const Icon(Icons.schedule),
            label: Text(minute == null ? 'Add time' : clock(c, minute))),
        if (minute != null)
          IconButton(
              tooltip: 'Clear time',
              icon: const Icon(Icons.clear),
              onPressed: () => setState(() => minute = null)),
      ]),
      if (moved && source?['type'] == 'Credit card')
        note('Money moved from this card increases the outstanding debt.'),
      if (moved && source != null) _balancePreview(s, source, -amount - fee),
      if (moved && target != null) _balancePreview(s, target, amount),
      if (adjustment && source != null) ...[
        note('Recorded balance ${s.money(recorded, currency: currency)}'),
        if (minor(value('amount')) != null)
          note('Adjustment ${s.money(amount - recorded, currency: currency)}'),
        link('Review or add missing transactions',
            () => open(c, TransactionsPage(initialAccount: source['id']))),
        field('reason', 'Reason', optional: false),
      ],
      field('description',
          adjustment || moved ? 'Notes (optional)' : 'Description (optional)'),
      if (!adjustment)
        ExpansionTile(
          title: const Text('Advanced Options'),
          children: [
            if (ordinary)
              _financePicker(
                  'Subcategory',
                  subcategories(s, category, subcategory),
                  subcategory,
                  (id) => setState(() => subcategory = id),
                  optional: true),
            field('paymentMethod', 'Payment method (optional)'),
            field('reference', 'Reference number (optional)'),
            field('tags', 'Tags separated by commas'),
            if (s.knownFinanceTags.isNotEmpty)
              Wrap(spacing: 8, children: [
                for (final tag in s.knownFinanceTags)
                  FilterChip(
                      label: Text(tag),
                      selected: value('tags').split(',').any(
                          (v) => v.trim().toLowerCase() == tag.toLowerCase()),
                      onSelected: (checked) => setState(() {
                            final values = value('tags')
                                .split(',')
                                .map((v) => v.trim())
                                .where((v) =>
                                    v.isNotEmpty &&
                                    v.toLowerCase() != tag.toLowerCase())
                                .toList();
                            if (checked) values.add(tag);
                            fields['tags']?.text = values.join(', ');
                          })),
              ]),
            receiptOptions(c),
            if (kind == 'Expense') ...[
              for (var i = 0; i < splits.length; i++)
                ListTile(
                  title: Text(label(s, 'categories', splits[i]['category'])),
                  subtitle: Text(decimal(splits[i]['amount'])),
                  onTap: () => editSplit(s, index: i),
                  trailing: IconButton(
                      tooltip: 'Remove split',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => splits.removeAt(i))),
                ),
              if (splits.isNotEmpty)
                note(
                    'Allocated ${decimal(splits.fold<int>(0, (sum, split) => sum + (split['amount'] as int)))} of ${decimal(amount)}'),
              link('Add split', () => editSplit(s)),
            ],
            if (ordinary)
              TextButton(
                  onPressed: busy ? null : saveTemplate,
                  child: const Text('Save as template')),
          ],
        ),
      if (kind == 'Expense' && id != null)
        link(
            'Record a refund',
            () => open(
                c,
                _FinanceEditor('Refund',
                    initialAccount: widget.row?['account'],
                    initialPurchase: id))),
      if (id != null)
        TextButton(
            onPressed: busy ? null : delete,
            child: const Text('Delete transaction')),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
          child: Form(
              key: form,
              child: feed([
                for (final item in widgets)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 12), child: item),
              ]))),
      bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
                onPressed: busy || picking ? null : save,
                child: Text(busy
                    ? 'Saving…'
                    : id != null
                        ? 'Save changes'
                        : switch (kind) {
                            'Withdrawal' => 'Confirm Withdrawal',
                            'Deposit' => 'Confirm Deposit',
                            'Balance adjustment' => 'Record adjustment',
                            _ => 'Save transaction',
                          })),
          )),
    );
  }
}

class _FinanceCategories extends ConsumerWidget {
  const _FinanceCategories(this.kind, {this.parent});
  final String kind;
  final int? parent;

  Future<void> rename(BuildContext c, Store s, String table,
      [RowData? row]) async {
    final name = await prompt(
        c, parent == null ? 'Category name' : 'Subcategory name',
        initial: row?['name'] ?? '');
    if (name == null || !c.mounted) return;
    if (name.isEmpty || name.length > 80) {
      message(c, 'Enter between 1 and 80 characters');
      return;
    }
    await guard(
        c,
        () => s.save(
            table,
            {
              'name': name,
              if (parent == null) 'kind': kind else 'category': parent,
            },
            id: row?['id']));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final table = parent == null ? 'categories' : 'finance_subcategories';
    final rows = s
        .rows(table)
        .where(
            (r) => parent == null ? r['kind'] == kind : r['category'] == parent)
        .toList();
    return screen(
        parent == null ? '$kind categories' : 'Subcategories',
        feed([
          link(parent == null ? 'Add category' : 'Add subcategory',
              () => rename(c, s, table)),
          if (rows.isEmpty) note('No subcategories yet.'),
          for (final row in rows)
            ListTile(
              title: Text(_categoryName(row)),
              subtitle: row['archived'] == 1 ? const Text('Archived') : null,
              onTap: parent == null
                  ? () => open(c, _FinanceCategories(kind, parent: row['id']))
                  : null,
              trailing: PopupMenuButton<String>(
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(
                      value: 'archive',
                      child:
                          Text(row['archived'] == 1 ? 'Unarchive' : 'Archive')),
                ],
                onSelected: (action) {
                  if (action == 'rename') {
                    rename(c, s, table, row);
                  } else {
                    guard(
                        c,
                        () => s.change(table, row['id'],
                            {'archived': row['archived'] == 1 ? 0 : 1}));
                  }
                },
              ),
            ),
        ]));
  }
}

class _FinanceTemplates extends ConsumerWidget {
  const _FinanceTemplates();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final templates = s.rows('finance_templates');
    return screen(
        'Transaction templates',
        feed([
          if (templates.isEmpty)
            note(
                'Save a template from Advanced Options on an income or expense form.'),
          for (final row in templates)
            ListTile(
              title: Text(row['name']),
              onTap: () {
                final sample =
                    Map<String, Object?>.from(jsonDecode(row['sample']) as Map);
                open(c,
                    _FinanceEditor(sample['kind'] as String, sample: sample));
              },
              trailing: IconButton(
                  tooltip: 'Delete template',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (await confirm(c, 'Delete template?',
                            'Recorded transactions are kept.') &&
                        c.mounted) {
                      await guard(
                          c, () => s.remove('finance_templates', row['id']));
                    }
                  }),
            ),
        ]));
  }
}
