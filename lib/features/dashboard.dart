part of '../main.dart';
Widget overview(BuildContext c,Store s,Iterable<RowData> records,{bool excludeDemo=false}){
  final balance=s.financeTotals(excludeDemo:excludeDemo).available;
  return Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:const Color(0xff103d2a),borderRadius:BorderRadius.circular(20)),
    child:DefaultTextStyle(style:const TextStyle(color:Colors.white),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[const Expanded(child:Text('Available balance')),IconButton(tooltip:'Show or hide financial amounts',color:Colors.white,icon:Icon(s.pref('hidden','0')=='1'?Icons.visibility_off_outlined:Icons.visibility_outlined),onPressed:()=>guard(c,()=>s.setting('hidden',s.pref('hidden','0')=='1'?'0':'1')))]),
      FittedBox(fit:BoxFit.scaleDown,child:Text(s.money(balance),style:const TextStyle(fontSize:32,fontWeight:FontWeight.w700))),const SizedBox(height:16),
      Wrap(spacing:28,runSpacing:8,children:[for(final kind in ['Income','Expense'])Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(kind,style:const TextStyle(color:Colors.white70)),Text(s.money(total(records,kind)),style:const TextStyle(fontWeight:FontWeight.w600))])])])));
}
class Dashboard extends ConsumerWidget{
  const Dashboard({this.onGym, super.key});
  final VoidCallback? onGym;
  @override Widget build(BuildContext c,WidgetRef ref){
    final s=ref.watch(storeProvider),now=DateTime.now(),week=buckets('Week'),month=buckets('Month');
    final transactions=recent(s).where((r)=>r['demo']!=1).toList();
    final monthly=transactions.where((r)=>within(r['day'],month.first.start,month.last.end)).toList();
    final habits=s.habits.where((h)=>h['demo']!=1&&h['archived']==0&&scheduled(h,now)).toList();
    final pendingTasks=s.rows('tasks').where((t)=>t['demo']!=1&&t['completed']==null).toList()
      ..sort((a,b)=>(a['day'] as String).compareTo(b['day'] as String));
    final doneHabits=habits.where((h)=>logs(s,h).contains(today)).length;
    final greeting=now.hour<12?'Good morning':now.hour<18?'Good afternoon':'Good evening';
    return feed([
      Padding(padding:const EdgeInsets.fromLTRB(4,8,4,14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(greeting,style:Theme.of(c).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800)),
        const SizedBox(height:3),Text('${weekdays[now.weekday-1]}, ${now.day} ${months[now.month-1]}',style:Theme.of(c).textTheme.bodyMedium?.copyWith(color:Theme.of(c).colorScheme.onSurfaceVariant)),
      ])),
      overview(c,s,s.reportingTransactions(monthly),excludeDemo:true),
      if (_homeGym(c,s,now,onGym) case final gym?) gym,
      panel(c,[
        heading('Weekly cash flow',action:link('Analytics',()=>open(c,const Analytics()))),
        note('Income and expenses for this week'),
        _dashboardCashFlow(s,week),
      ]),
      panel(c,[
        heading('Today’s habits',action:link('View all',()=>open(c,screen('Habits',const HabitPage())))),
        if(habits.isNotEmpty)Padding(padding:const EdgeInsets.only(top:4,bottom:8),child:Text('$doneHabits of ${habits.length} complete',style:Theme.of(c).textTheme.bodySmall?.copyWith(color:Theme.of(c).colorScheme.onSurfaceVariant))),
        if(habits.isEmpty)Padding(padding:const EdgeInsets.only(top:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          note('No habits are scheduled for today.'),
          Align(alignment:Alignment.centerLeft,child:TextButton.icon(onPressed:()=>edit(c,'Habit'),icon:const Icon(Icons.add),label:const Text('Create a habit'))),
        ])),
        for(var i=0;i<habits.length;i++)...[
          if(i>0)const Divider(height:1),
          _dashboardHabit(c,s,habits[i]),
        ],
      ]),
      panel(c,[
        heading('Tasks',action:link('View all',()=>open(c,screen('Tasks',const TaskPage())))),
        if(pendingTasks.isEmpty)Padding(padding:const EdgeInsets.only(top:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          note('You’re all caught up. Add a task when you need one.'),
          Align(alignment:Alignment.centerLeft,child:TextButton.icon(onPressed:()=>edit(c,'Task'),icon:const Icon(Icons.add),label:const Text('Add a task'))),
        ])),
        for(final task in pendingTasks.take(4))_dashboardTask(c,s,task),
      ]),
    ]);
  }
}

Widget? _homeGym(BuildContext c, Store store, DateTime now, VoidCallback? onGym) {
  final schedule = store.rows('workout_schedule');
  final sessions = store.rows('workout_sessions');
  final active = sessions.where(isActiveWorkout).lastOrNull;
  final assignment = schedule.where((row) => row['weekday'] == now.weekday).firstOrNull;
  final routine = store.scheduledRoutine(now.weekday, 'gym') ??
      store.scheduledRoutine(now.weekday, 'home');
  final completed = sessions.where((row) => isCompletedWorkout(row) && row['day'] == dayKey(now)).toList()
    ..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
  final latest = completed.firstOrNull;
  if (active == null && latest == null && schedule.isEmpty && store.rows('workout_templates').isEmpty) return null;
  return panel(c, [
    heading('Gym', action: onGym == null ? null : link('Open Gym', onGym)),
    Text(active?['name'] as String? ?? routine?['name'] as String? ?? latest?['name'] as String? ??
      (assignment?['rest'] == 1 ? 'Rest day' : 'No workout assigned')),
    if (completed.isNotEmpty)
      Text('${completed.length} workout${completed.length == 1 ? '' : 's'} completed today'),
    if (active != null || store.rows('workout_templates').isNotEmpty)
      FilledButton.icon(
        onPressed: () => guard(c, () async {
          if (onGym != null) onGym();
          if (active != null) {
            await open<void>(c, WorkoutSessionPage(active['id']));
          } else {
            await startWorkout(c, store);
          }
        }),
        icon: const Icon(Icons.play_arrow),
        label: Text(active == null ? 'Start workout' : 'Resume workout'),
      ),
    if (latest != null)
      TextButton.icon(
        onPressed: () => open<void>(c, WorkoutSummaryPage(latest['id'], historical: true)),
        icon: const Icon(Icons.history),
        label: const Text('View today’s workout'),
      ),
  ]);
}

Widget _dashboardHabit(BuildContext c,Store s,RowData habit){
  final complete=logs(s,habit).contains(today),color=colors[habit['color']]??green;
  return ListTile(
    contentPadding:EdgeInsets.zero,
    leading:CircleAvatar(backgroundColor:color.withAlpha(24),foregroundColor:color,child:Icon(icons[habit['icon']]??Icons.check_circle_outline)),
    title:Text(habit['name'],maxLines:1,overflow:TextOverflow.ellipsis),
    subtitle:Text(complete?'Completed today':'Tap to mark today'),
    trailing:IconButton(
      tooltip:complete?'Mark incomplete':'Mark complete',
      onPressed:()=>guard(c,()=>s.log(habit['id'],today)),
      icon:Icon(complete?Icons.check_circle:Icons.radio_button_unchecked,color:complete?green:null),
    ),
    onTap:()=>guard(c,()=>s.log(habit['id'],today)),
  );
}

Widget _dashboardCashFlow(Store s,List<Bucket> week){
  if(s.pref('hidden','0')=='1')return note('Balances hidden');
  List<double> values(String kind)=>[for(final day in week)
    total(s.reportingTransactions().where((r)=>r['demo']!=1&&within(r['day'],day.start,day.end)),kind)/100];
  return bars([for(final day in week)day.label],[values('Income'),values('Expense')],['Income','Expenses'],[green,red]);
}

Widget _dashboardTask(BuildContext c,Store s,RowData task){
  final late=(task['day'] as String).compareTo(today)<0;
  return ListTile(
    contentPadding:EdgeInsets.zero,
    leading:Checkbox(value:false,onChanged:(_)=>guard(c,()=>s.change('tasks',task['id'],{'completed':today}))),
    title:Text(task['name'],maxLines:1,overflow:TextOverflow.ellipsis),
    subtitle:Text('${late?'Overdue':'Due'} · ${task['day']}',style:TextStyle(color:late?red:null)),
    trailing:const Icon(Icons.chevron_right),
    onTap:()=>edit(c,'Task',task),
  );
}
class Finance extends ConsumerStatefulWidget{
  const Finance({super.key});
  @override ConsumerState<Finance> createState()=>_FinanceState();
}
class _FinanceState extends ConsumerState<Finance>{
  String period='Month';
  @override Widget build(BuildContext c){
    final s=ref.watch(storeProvider),week=buckets('Week');
    final transactions=recent(s).where((r)=>r['demo']!=1).toList();
    final accounts=s.rows('accounts').where((a)=>a['demo']!=1&&a['archived']==0&&a['type']!='Fixed deposit').toList();
    final deposits=s.rows('accounts').where((a)=>a['demo']!=1&&a['archived']==0&&a['type']=='Fixed deposit').toList();
    final range=period=='Week'?week:period=='Year'?buckets('Year'):buckets('Month');
    final totals=s.reportingTransactions(transactions).where((r)=>within(r['day'],range.first.start,range.last.end)).toList();
    return feed([
      Wrap(spacing:8,children:[
        ActionChip(label:const Text('Accounts'),onPressed:()=>open(c,const AccountsPage())),
        ActionChip(label:const Text('Transactions'),onPressed:()=>open(c,const TransactionsPage())),
        ActionChip(label:const Text('Budgets'),onPressed:()=>open(c,const _BudgetsPage())),
        ActionChip(label:const Text('Savings'),onPressed:()=>open(c,const GoalPage(financeOnly:true))),
        ActionChip(label:const Text('Reports'),onPressed:()=>open(c,const ReportsPage())),
      ]),
      Wrap(spacing:8,children:[
        for(final kind in ['Income','Expense','Transfer','Withdrawal','Deposit'])
          ActionChip(label:Text(_financeActions[kind]!),onPressed:()=>edit(c,kind)),
      ]),
      Align(alignment:Alignment.centerRight,child:DropdownButton<String>(value:period,underline:const SizedBox.shrink(),items:const [
        DropdownMenuItem(value:'Week',child:Text('This week')),DropdownMenuItem(value:'Month',child:Text('This month')),DropdownMenuItem(value:'Year',child:Text('This year')),
      ],onChanged:(v){if(v!=null)setState(()=>period=v);})),
      overview(c,s,totals,excludeDemo:true),
      _financeTotalsPanel(c,s),
      panel(c,[heading('Accounts',action:link('View all',()=>open(c,const AccountsPage()))),
        if(accounts.isEmpty)TextButton.icon(onPressed:()=>edit(c,'Account'),icon:const Icon(Icons.add),label:const Text('Add account')),
        for(final a in accounts.take(3))_accountTile(c,s,a)]),
      panel(c,[heading('Fixed deposits',action:link(deposits.isEmpty?'Add':'View all',()=>deposits.isEmpty?_addFixedDeposit(c):open(c,const FixedDepositsPage()))),
        note('Fixed deposits are kept separate from your available balance.'),
        if(deposits.isEmpty)TextButton.icon(onPressed:()=>_addFixedDeposit(c),icon:const Icon(Icons.add),label:const Text('Add fixed deposit')),
        for(final a in deposits.take(2))_accountTile(c,s,a),
        if(deposits.length>2)link('View all deposits',()=>open(c,const FixedDepositsPage()))]),
      panel(c,[heading('Income vs expenses',action:link('Analytics',()=>open(c,const Analytics()))),_dashboardCashFlow(s,week)]),
      panel(c,[heading('Recent transactions',action:link('View all',()=>open(c,const TransactionsPage()))),
        if(transactions.isEmpty)note('Your transactions will appear here.'),
        for(final r in transactions.take(3))_transactionTile(c,s,r)]),
      panel(c,[heading('More finance tools'),Wrap(spacing:8,runSpacing:4,children:[
        ActionChip(label:const Text('Templates'),onPressed:()=>open(c,const _FinanceTemplates())),
        ActionChip(avatar:const Icon(Icons.trending_up),label:const Text('Assets'),onPressed:()=>open(c,const Records('Asset'))),
        ActionChip(avatar:const Icon(Icons.receipt_long_outlined),label:const Text('Upcoming payments'),onPressed:()=>open(c,const _UpcomingPayments())),
        ActionChip(label:const Text('Obligations'),onPressed:()=>open(c,const _ObligationsPage())),
        ActionChip(label:const Text('Finance reminders'),onPressed:()=>open(c,const _FinanceReminderSettings())),
      ])]),
    ]);
  }
}

Widget _accountTile(BuildContext c,Store s,RowData a){
  final fixed=a['type']=='Fixed deposit';
  return ListTile(contentPadding:EdgeInsets.zero,
    leading:CircleAvatar(backgroundColor:green.withAlpha(22),foregroundColor:colors[a['color']]??green,child:Icon(fixed?Icons.lock_outline:icons[a['icon']]??Icons.account_balance_wallet_outlined)),
    title:Text(a['name'],maxLines:1,overflow:TextOverflow.ellipsis),
    subtitle:Text(fixed?'Matures ${a['maturity']??'Date not set'}':a['type']),
    trailing:Row(mainAxisSize:MainAxisSize.min,children:[Text(s.money(s.balance(a),currency:s.accountCurrency(a)),style:const TextStyle(fontWeight:FontWeight.w600),maxLines:1),const Icon(Icons.chevron_right)]),
    onTap:()=>open(c,AccountDetail(a)));
}

void _addFixedDeposit(BuildContext c) => _editDeposit(c,storeOf(c));

Widget _financeTotalsPanel(BuildContext c, Store s) {
  final currencies = {s.pref('currency', 'LKR'), for (final a in s.rows('accounts'))
    if (a['demo'] != 1) s.accountCurrency(a)};
  return panel(c, [
    for (final currency in currencies)
      Builder(builder: (_) {
        final totals = s.financeTotals(currency: currency);
        String money(int value) => s.money(value, currency: currency);
        return Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            heading('Financial totals ($currency)'),
            if (currency != s.pref('currency', 'LKR')) Text('Available ${money(totals.available)}'),
            Text('Assets ${money(totals.assets)}'),
            Text('Liabilities ${money(totals.liabilities)}'),
            Text('Net worth ${money(totals.netWorth)}'),
          ],
        ));
      }),
  ]);
}

Widget _transactionTile(BuildContext c, Store s, RowData r, {int? accountId}) {
  final kind = financeKind(r);
  final transfer = financeMovements.contains(kind);
  final positive = transfer ? r['destination'] == accountId : r['kind'] == 'Income';
  final color = switch (kind) {
    'Income' => green,
    'Expense' => red,
    'Refund' => Colors.teal,
    'Balance adjustment' => Colors.deepPurple,
    'Withdrawal' => Colors.indigo,
    'Deposit' => Colors.blue,
    _ => Colors.blueGrey,
  };
  final description = (r['description'] as String).trim();
  final category = label(s, 'categories', r['category']);
  final source = s.rows('accounts').where((a) => a['id'] == r['account']).firstOrNull;
  final account = source?['name'] ?? '';
  final destination = label(s, 'accounts', r['destination']);
  final currency = source == null ? null : s.accountCurrency(source);
  final fee = r['fee'] as int? ?? 0;
  final amount = (r['amount'] as int) + (accountId == r['account'] ? fee : 0);
  final details = [
    kind,
    if (category.isNotEmpty && category != description) category,
    transfer ? '$account → $destination' : account,
    '${r['day']}${r['minute'] == null ? '' : ' · ${clock(c, r['minute'])}'}',
    if (fee > 0) 'Fee ${s.money(fee,currency:currency)}',
  ];
  return ListTile(
    contentPadding: EdgeInsets.zero,
    leading: CircleAvatar(backgroundColor: color.withAlpha(22), foregroundColor: color,
      child: Icon(switch(kind) {
        'Withdrawal' => Icons.local_atm_outlined, 'Deposit' => Icons.savings_outlined,
        'Refund' => Icons.replay, 'Balance adjustment' => Icons.balance,
        _ => transfer ? Icons.swap_horiz : positive ? Icons.south_west : Icons.north_east,
      })),
    title: Text(description.isNotEmpty ? description : category.isNotEmpty ? category : kind,
      maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text("${details.join(' · ')}\n"
        "${transfer && accountId == null ? '' : positive ? '+' : '−'}${s.money(amount,currency:currency)}"),
    isThreeLine: true,
    onTap: () => edit(c, kind, r),
  );
}

class AccountsPage extends ConsumerStatefulWidget{
  const AccountsPage({super.key,this.savingsOnly=false});
  final bool savingsOnly;
  @override ConsumerState<AccountsPage> createState()=>_AccountsPageState();
}
class _AccountsPageState extends ConsumerState<AccountsPage>{
  bool archived=false;
  @override Widget build(BuildContext c){
    final s=ref.watch(storeProvider);
    final rows=s.rows('accounts').where((a)=>(!widget.savingsOnly||a['type']=='Savings account')&&a['demo']!=1&&(archived?a['archived']==1:a['archived']==0)).toList();
    final regular=rows.where((a)=>a['type']!='Fixed deposit').toList();
    final deposits=rows.where((a)=>a['type']=='Fixed deposit').toList();
    final now=DateTime.now();
    final monthly=recent(s).where((r)=>r['demo']!=1&&within(r['day'],DateTime(now.year,now.month,1),DateTime(now.year,now.month+1,1))).toList();
    return Scaffold(appBar:AppBar(title:Text(widget.savingsOnly?'Savings':'Accounts'),actions:[
      IconButton(tooltip:'Add account',onPressed:()=>open(c,Editor(kind:'Account',initialAccountType:widget.savingsOnly?'Savings account':null)),icon:const Icon(Icons.add)),
      PopupMenuButton<String>(onSelected:(v)=>setState(()=>archived=v=='archived'),itemBuilder:(_)=>[PopupMenuItem(value:archived?'active':'archived',child:Text(archived?'Show active':'Show archived'))]),
    ]),body:SafeArea(child:feed([
      if(!widget.savingsOnly) overview(c,s,s.reportingTransactions(monthly),excludeDemo:true),
      panel(c,[heading(archived?'Archived accounts':'Your accounts',action:link('Add account',()=>open(c,Editor(kind:'Account',initialAccountType:widget.savingsOnly?'Savings account':null)))),
        if(regular.isEmpty)note(archived?'No archived accounts.':'No accounts yet. Add one to get started.'),
        for(final a in regular)_accountTile(c,s,a)]),
      if(!widget.savingsOnly) panel(c,[heading('Fixed deposits',action:link('View deposits',()=>open(c,const FixedDepositsPage()))),
        note('These are excluded from your available balance.'),
        if(deposits.isEmpty)TextButton.icon(onPressed:()=>_addFixedDeposit(c),icon:const Icon(Icons.add),label:const Text('Add fixed deposit')),
        if(archived) for(final a in deposits) _accountTile(c,s,a),
        if(deposits.isNotEmpty&&!archived)TextButton.icon(onPressed:()=>open(c,const FixedDepositsPage()),icon:const Icon(Icons.chevron_right),label:Text('${deposits.length} deposit${deposits.length==1?'':'s'}'))]),
    ])));
  }
}

class FixedDepositsPage extends ConsumerStatefulWidget {
  const FixedDepositsPage({super.key});
  @override
  ConsumerState<FixedDepositsPage> createState()=>_FixedDepositsState();
}

class _FixedDepositsState extends ConsumerState<FixedDepositsPage> {
  String filter = 'Active';
  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    final deposits = s.rows('accounts').where((r) => r['demo'] != 1 && r['type'] == 'Fixed deposit').where((r) {
      final maturity = DateTime.tryParse(r['maturity'] ?? '');
      final due = maturity == null ? null : dayKey(maturity);
      return switch (filter) {
        'Closed' => r['archived'] == 1,
        'Matured' => r['archived'] == 0 && due != null && due.compareTo(today) <= 0,
        'Upcoming' => r['archived'] == 0 && due != null && due.compareTo(today) > 0 &&
            due.compareTo(dayKey(shift(DateTime.now(), 30))) <= 0,
        'Renewed' => r['archived'] == 0 && r['fdStatus'] == 'Renewed',
        _ => r['archived'] == 0,
      };
    }).toList()..sort((a,b) => (a['maturity'] as String? ?? '9999').compareTo(b['maturity'] as String? ?? '9999'));
    return screen('Fixed deposits', feed([
      link('Add fixed deposit', () => _addFixedDeposit(c)),
      filters(['Active','Upcoming','Matured','Renewed','Closed'], filter, (value)=>setState(()=>filter=value)),
      if (deposits.isEmpty) note('No deposits in this view.'),
      for(final a in deposits) _fixedDepositCard(c,s,a),
    ]));
  }
}

Widget _fixedDepositCard(BuildContext c,Store s,RowData a) {
  final currency=s.accountCurrency(a);
  final maturity=a['maturity'] as String?;
  final status=a['archived']==1?'Closed':a['fdStatus']=='Renewed'?'Renewed':
      maturity != null && maturity.compareTo(today)<=0?'Matured':'Active';
  final events=s.rows('deposit_events').where((r)=>r['account']==a['id']).toList();
  final received=events.fold<int>(0,(total,row)=>total+(row['interest'] as int));
  return panel(c,[
    heading(a['name'],action:link('Details',()=>open(c,AccountDetail(a)))),
    Text("${a['bank'] ?? ''} | $status"),
    Text('Principal ${s.money(s.balance(a),currency:currency)}'),
    Text('Maturity ${maturity ?? 'Not set'}'),
    Text('Estimated maturity amount ${s.money(a['expected'] ?? s.balance(a),currency:currency)}'),
    if (a['fdRate'] != null && a['fdRate'] > 0) Text("Annual rate ${decimal(a['fdRate'])}% | ${a['fdMethod']} | ${a['fdFrequency']}"),
    Text('Recorded gross interest ${s.money(received,currency:currency)}'),
    if(a['archived']==0) Wrap(spacing:8,children:[
      FilledButton.tonal(onPressed:()=>_depositAction(c,s,a),child:const Text('Manage deposit')),
      TextButton(onPressed:()=>_editDeposit(c,s,a),child:const Text('Edit terms')),
    ]),
    for (final event in events.reversed) note("${event['day']} | ${event['kind']}"
        "${event['interest'] == 0 ? '' : ' | Interest ${s.money(event['interest'],currency:currency)}'}"
        "${event['tax'] == 0 && event['fee'] == 0 ? '' : ' | Tax and fees ${s.money(event['tax'] + event['fee'],currency:currency)}'}"),
  ]);
}

class TransactionsPage extends ConsumerStatefulWidget{
  const TransactionsPage({super.key,this.initialAccount});
  final int? initialAccount;
  @override ConsumerState<TransactionsPage> createState()=>_TransactionsPageState();
}
class _TransactionsPageState extends ConsumerState<TransactionsPage> {
  String kind = 'All', query = '', tag = 'All';
  late int? account = widget.initialAccount;
  int? category;
  bool sortAmount = false;
  DateTimeRange? dateRange;

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    final all = recent(s).where((row) => row['demo'] != 1).toList();
    final tags = {'All', for (final row in all) ...financeTags(row).map((t) => t.toLowerCase())}.toList();
    final rows = all.where((row) {
      if (kind != 'All' && financeKind(row) != kind &&
          !(kind == 'Expense' && (row['fee'] as int? ?? 0) > 0)) return false;
      if (account != null && row['account'] != account && row['destination'] != account) return false;
      if (category != null && row['category'] != category &&
          !financeSplits(row).any((split) => split['category'] == category) &&
          !(label(s,'categories',category)=='Financial' && (row['fee'] as int? ?? 0)>0)) return false;
      final range = dateRange;
      if (range != null && !within(row['day'], range.start, shift(range.end, 1))) return false;
      final rowTags = financeTags(row);
      if (tag != 'All' && !rowTags.any((t) => t.toLowerCase() == tag)) return false;
      final text = [
        row['description'], row['reference'], financeKind(row), row['day'], decimal(row['amount']),
        label(s, 'categories', row['category']), label(s, 'accounts', row['account']),
        label(s, 'accounts', row['destination']), ...rowTags,
      ].join(' ').toLowerCase();
      final search = query.trim().toLowerCase();
      return text.contains(search) || minor(search.replaceAll(',', '')) == row['amount'];
    }).toList();
    if (sortAmount) {
      final order = {for (var i = 0; i < rows.length; i++) rows[i]['id']: i};
      rows.sort((a, b) {
        final amount = (b['amount'] as int).compareTo(a['amount'] as int);
        return amount == 0 ? (order[a['id']] ?? 0).compareTo(order[b['id']] ?? 0) : amount;
      });
    }
    final grouped = <String, List<RowData>>{};
    if (!sortAmount) {
      for (final r in rows) {
        grouped.putIfAbsent(r['day'], () => []).add(r);
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Transactions'), actions: [
        IconButton(tooltip:'Templates', onPressed:()=>open(c,const _FinanceTemplates()),
          icon:const Icon(Icons.bookmarks_outlined)),
      ]),
      body: SafeArea(child: feed([
        TextField(decoration: const InputDecoration(hintText:'Search transactions',
          prefixIcon:Icon(Icons.search)), onChanged:(value)=>setState(()=>query=value)),
        filters(['All', ...financeKinds], kind, (value)=>setState(()=>kind=value)),
        ExpansionTile(title: const Text('Filters and sort'), children: [
          _financePicker('Account', s.rows('accounts').where((r)=>r['demo']!=1).toList(),
            account, (value)=>setState(()=>account=value), optional:true, none:'All accounts'),
          _financePicker('Category', s.rows('categories'), category,
            (value)=>setState(()=>category=value), optional:true, none:'All categories'),
          InputDecorator(decoration:const InputDecoration(labelText:'Tag'),
            child:DropdownButtonHideUnderline(child:DropdownButton<String>(
              isExpanded:true, value:tags.contains(tag)?tag:'All',
              items:[for(final entry in tags) DropdownMenuItem(value:entry,
                child:Text(entry=='All'?'All tags':entry,overflow:TextOverflow.ellipsis))],
              onChanged:(value)=>setState(()=>tag=value??'All'),
            ))),
          ListTile(title: const Text('Date range'),
            subtitle: Text(dateRange==null?'All dates':'${dayKey(dateRange!.start)} to ${dayKey(dateRange!.end)}'),
            onTap: () async {
              final selected = await showDateRangePicker(context:c, firstDate:DateTime(1900),
                lastDate:DateTime.now(), initialDateRange:dateRange);
              if (selected != null && mounted) setState(()=>dateRange=selected);
            },
            trailing:dateRange==null?null:IconButton(tooltip:'Clear date range',
              icon:const Icon(Icons.clear),onPressed:()=>setState(()=>dateRange=null))),
          SwitchListTile(title: const Text('Sort by highest amount'), value:sortAmount,
            onChanged:(value)=>setState(()=>sortAmount=value)),
        ]),
        if(rows.isEmpty) panel(c,[note('No transactions match these filters.')]),
        if(sortAmount && rows.isNotEmpty)
          panel(c,[for(final row in rows) _transactionTile(c,s,row,accountId:account)]),
        for (final entry in grouped.entries) ...[
          Padding(padding: const EdgeInsets.fromLTRB(4,8,4,4),
            child: Text(_transactionDayLabel(entry.key),style:Theme.of(c).textTheme.titleSmall)),
          panel(c,[for(final row in entry.value) _transactionTile(c,s,row,accountId:account)]),
        ],
        const SizedBox(height:56),
      ])),
      floatingActionButton:FloatingActionButton(onPressed:()=>_financeAdd(c,account:account),child:const Icon(Icons.add)),
    );
  }
}

String _transactionDayLabel(String day){
  if(day==today)return 'Today · ${day.substring(8)} ${months[int.parse(day.substring(5,7))-1]}';
  if(day==dayKey(shift(DateTime.now(),-1)))return 'Yesterday · ${day.substring(8)} ${months[int.parse(day.substring(5,7))-1]}';
  return '${day.substring(8)} ${months[int.parse(day.substring(5,7))-1]} ${day.substring(0,4)}';
}

class AccountDetail extends ConsumerWidget{
  const AccountDetail(this.initialAccount,{super.key});
  final RowData initialAccount;
  @override Widget build(BuildContext c,WidgetRef ref){
    final s=ref.watch(storeProvider);
    final account=s.rows('accounts').firstWhere((a)=>a['id']==initialAccount['id'],orElse:()=>initialAccount);
    final currency=s.accountCurrency(account);
    final rows=recent(s).where((r)=>r['demo']!=1&&(r['account']==account['id']||r['destination']==account['id'])).take(30).toList();
    final periods=[for(var i=5;i>=0;i--)DateTime(DateTime.now().year,DateTime.now().month-i,1)],labels=periods.map((d)=>months[d.month-1]).toList();
    final spots=<FlSpot>[for(var i=0;i<periods.length;i++)FlSpot(i.toDouble(),s.balance(account,until:dayKey(DateTime(periods[i].year,periods[i].month+1,0)))/100)];
    final fixed=account['type']=='Fixed deposit';
    return Scaffold(appBar:AppBar(title:Text(account['name']),actions:[IconButton(tooltip:'Edit account',onPressed:()=>edit(c,'Account',account),icon:const Icon(Icons.edit_outlined))]),
      body:SafeArea(child:feed([
        panel(c,[Row(children:[badge(account),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(account['type']),const SizedBox(height:6),Text(s.money(s.balance(account),currency:currency),style:Theme.of(c).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800))])),IconButton(tooltip:'Show or hide amounts',onPressed:()=>guard(c,()=>s.setting('hidden',s.pref('hidden','0')=='1'?'0':'1')),icon:Icon(s.pref('hidden','0')=='1'?Icons.visibility_off_outlined:Icons.visibility_outlined))]),
          if((account['bank'] as String? ?? '').isNotEmpty) Text(account['bank']),
          if((account['notes'] as String? ?? '').isNotEmpty) note(account['notes']),
          if(account['created']!=null) Text("Created ${account['created']}"),
          Text('Opening balance ${s.money(account['opening'],currency:currency)}'),
          if(account['archived']==1) const Text('Archived'),
          if(fixed)...[const SizedBox(height:12),Text('Matures on ${account['maturity']??'Date not set'}'),Text('Expected payout · ${s.money(account['expected'] as int? ?? s.balance(account),currency:currency)}'),if(account['archived']==0)Align(alignment:Alignment.centerRight,child:FilledButton.tonal(onPressed:()=>_depositAction(c,s,account),child:const Text('Manage deposit')))] ]),
        if(!fixed)panel(c,[heading('Monthly balance trend'),SizedBox(height:155,child:LineChart(LineChartData(minX:0,maxX:(spots.length-1).toDouble(),titlesData:axis(labels),gridData:const FlGridData(show:false),borderData:FlBorderData(show:false),lineBarsData:[LineChartBarData(spots:spots,color:green,barWidth:3,dotData:const FlDotData(show:true),belowBarData:BarAreaData(show:true,color:green.withAlpha(24)))])))]),
        if(s.rows('loans').any((row)=>row['account']==account['id']) ||
            s.rows('repayments').any((row)=>row['account']==account['id']))
          panel(c,[
            heading('Loan principal activity',action:link('Obligations',()=>open(c,const _ObligationsPage()))),
            for(final row in s.rows('loans').where((row)=>row['account']==account['id'] && row['existing']==0))
              ListTile(title:Text(row['name']),subtitle:Text("${row['day']} | ${row['kind']=='Debt'?'Borrowed':'Lent'}"),
                trailing:Text(s.money(row['principal'],currency:currency))),
            for(final row in s.rows('repayments').where((row)=>row['account']==account['id']))
              ListTile(title:Text(label(s,'loans',row['loan'])),subtitle:Text("${row['day']} | Principal repayment"),
                trailing:Text(s.money(row['principal'],currency:currency))),
          ]),
        if(account['type']=='Credit card') panel(c,[
          heading('Credit card'),
          if(account['creditLimit']!=null) Text('Credit limit ${s.money(account['creditLimit'],currency:currency)}'),
          if(account['statementDay']!=null) Text("Statement day ${account['statementDay']}"),
          if(account['cardDue']!=null) Text("Payment due ${account['cardDue']}"),
          if(account['archived']==0) FilledButton.tonal(onPressed:()=>_payCreditCard(c,s,account),child:const Text('Pay credit card')),
        ]),
        if(account['archived']==0) panel(c, [Wrap(spacing:8, children:[
          for(final kind in ['Transfer',if(account['type']=='Bank account') 'Withdrawal',
            if(account['type']=='Cash') 'Deposit','Balance adjustment'])
            ActionChip(label:Text(_financeActions[kind]!),onPressed:()=>open(c,_FinanceEditor(kind,initialAccount:account['id']))),
          ActionChip(label:const Text('Add transaction'),onPressed:()=>_financeAdd(c,account:account['id'])),
        ])]),
        panel(c,[heading('Recent activity',action:link('View all',()=>open(c,TransactionsPage(initialAccount:account['id'])))),
          if(rows.isEmpty)note('No transactions for this account yet.'),
          for(final r in rows)_transactionTile(c,s,r,accountId:account['id'])]),
      ])));
  }
}
