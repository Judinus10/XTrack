part of '../main.dart';
Widget overview(BuildContext c,Store s,Iterable<RowData> records,{bool excludeDemo=false}){
  final balance=s.financeTotals(excludeDemo:excludeDemo).available;
  return Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:const Color(0xff103d2a),borderRadius:BorderRadius.circular(20)),
    child:DefaultTextStyle(style:const TextStyle(color:Colors.white),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[const Expanded(child:Text('Available balance')),IconButton(tooltip:'Show or hide financial amounts',color:Colors.white,icon:Icon(s.pref('hidden','0')=='1'?Icons.visibility_off_outlined:Icons.visibility_outlined),onPressed:()=>guard(c,()=>s.setting('hidden',s.pref('hidden','0')=='1'?'0':'1')))]),
      FittedBox(fit:BoxFit.scaleDown,child:Text(s.money(balance),style:const TextStyle(fontSize:32,fontWeight:FontWeight.w700))),const SizedBox(height:16),
      Wrap(spacing:28,runSpacing:8,children:[for(final kind in ['Income','Expense'])Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(kind=='Income'?'Month income':'Month expenses',style:const TextStyle(color:Colors.white70)),Text(s.money(total(records,kind)),style:const TextStyle(fontWeight:FontWeight.w600))])])])));
}
class Dashboard extends ConsumerWidget{
  const Dashboard({this.onGym, super.key});
  final VoidCallback? onGym;
  @override Widget build(BuildContext c,WidgetRef ref){
    final s=ref.watch(storeProvider),now=DateTime.now();
    final transactions=recent(s).where((r)=>r['demo']!=1).toList();
    final monthly=transactions.where((r)=>FinancePeriod.preset('This Month',now).contains(r['day'])).toList();
    final week=FinancePeriod.preset('This Week',now,firstWeekday:s.financeWeekStart);
    final payments=_overviewPayments(s);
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
        heading('Weekly cash flow',action:link('Finance reports',()=>open(c,const ReportsPage()))),
        _dashboardCashFlow(s,week),
        Wrap(spacing:8,children:[for(final kind in ['Income','Expense'])
          ActionChip(label:Text(_financeActions[kind]!),onPressed:()=>edit(c,kind))]),
        if(payments.isNotEmpty)link("${payments.first['name']} due ${payments.first['next']}",()=>open(c,const _UpcomingPayments())),
        if(transactions.isNotEmpty)_transactionTile(c,s,transactions.first),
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

Widget _dashboardCashFlow(Store s,FinancePeriod period){
  final currency=s.pref('currency','LKR');
  final report=FinanceReport(s,FinanceFilter(period:period,currency:currency));
  return _cashBars(s,report.cashPoints(period,grouping:'Daily'),currency);
}

List<RowData> _overviewPayments(Store s) => s.rows('recurring').where((r)=>
    r['paused']==0&&r['cancelled']==0&&(r['next'] as String).compareTo(dayKey(shift(DateTime.now(),7)))<=0)
    .toList()..sort((a,b)=>(a['next'] as String).compareTo(b['next']));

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
  String period='Weekly';
  @override Widget build(BuildContext c){
    final s=ref.watch(storeProvider),now=DateTime.now();
    final currency=s.pref('currency','LKR');
    final transactions=recent(s).where((r)=>r['demo']!=1).toList();
    final accounts=s.rows('accounts').where((a)=>a['demo']!=1&&a['archived']==0&&a['type']!='Fixed deposit').toList();
    final deposits=s.rows('accounts').where((a)=>a['demo']!=1&&a['archived']==0&&a['type']=='Fixed deposit').toList();
    final month=FinancePeriod.preset('This Month',now);
    final report=FinanceReport(s,FinanceFilter(period:month,currency:currency));
    final chartPeriod=period=='Weekly'?FinancePeriod.preset('This Week',now,firstWeekday:s.financeWeekStart):month;
    final chart=FinanceReport(s,FinanceFilter(period:chartPeriod,currency:currency));
    final cycle=s.budgetCycle(now.day<s.budgetCycleStart?DateTime(now.year,now.month-1):now);
    final budgets=_reportBudgetRows(s,cycle,currency).toList();
    final overall=budgets.where((r)=>isOverallBudget(r)&&r['period']=='Monthly').firstOrNull;
    final payments=_overviewPayments(s);
    final loans=s.rows('loans').where((r)=>r['closed']==0&&s.outstanding(r)>0&&
      (r['due'] as String).compareTo(dayKey(shift(now,7)))<=0).toList()
      ..sort((a,b)=>(a['due'] as String).compareTo(b['due']));
    final goals=s.rows('goals').where((g)=>g['demo']!=1&&g['category']=='Financial').toList();
    final entered=s.financeTotals(currency:currency);
    final aggregates=<String,int>{};
    for(final row in s.rows('accounts').where((r)=>r['demo']!=1&&r['archived']==0&&s.accountCurrency(r)==currency)){
      aggregates.update(row['type'],(v)=>v+s.balance(row),ifAbsent:()=>s.balance(row));
    }
    final previous=FinanceReport(s,FinanceFilter(period:month.previous,currency:currency));
    final food=s.rows('categories').where((r)=>r['name']=='Food'&&r['kind']=='Expense').firstOrNull?['id'];
    final foodNow=_groupExpenses(report.expenses)[food]??0,foodThen=_groupExpenses(previous.expenses)[food]??0;
    final insights=<String>[
      if(!s.privacyMode&&foodThen>0&&foodNow>foodThen)
        'Food spending is ${((foodNow-foodThen)*100/foodThen).round()}% higher than the comparable days last month.',
      if(!s.privacyMode&&report.summary.expenses>report.summary.income&&report.records.isNotEmpty)
        'Recorded expenses exceed recorded income this month.',
      if(payments.any((r)=>(r['next'] as String).compareTo(today)<0)) 'You have overdue payments.',
      if(deposits.any((r)=>r['maturity']!=null&&r['maturity'].compareTo(today)>=0&&r['maturity'].compareTo(dayKey(shift(now,7)))<=0))
        'A fixed deposit matures within seven days.',
      if(!s.privacyMode&&goals.any((r)=>r['savingsAccount']!=null&&r['current']*4>=r['target']*3&&r['current']<r['target']))
        'A savings goal has reached at least 75% of its target.',
    ];
    return feed([
      overview(c,s,report.records,excludeDemo:true),
      Wrap(spacing:8,children:[
        for(final kind in ['Income','Expense','Transfer','Withdrawal','Deposit'])
          ActionChip(label:Text(_financeActions[kind]!),onPressed:()=>edit(c,kind)),
      ]),
      panel(c,[heading('Account balances',action:link('Accounts',()=>open(c,const AccountsPage()))),
        if(accounts.isEmpty)link('Add account',()=>edit(c,'Account')),
        for(final a in accounts.take(3))_accountTile(c,s,a),
        ExpansionTile(tilePadding:EdgeInsets.zero,title:const Text('Balance summary'),children:[
          for(final (name,amount) in [
            ('Cash in hand',aggregates['Cash']??0),('Bank balance',aggregates['Bank account']??0),
            ('Savings accounts',aggregates['Savings account']??0),('Fixed deposit principal',aggregates['Fixed deposit']??0),
            if(aggregates.containsKey('Investment account'))('Investments',aggregates['Investment account']??0),
            ('Total assets',entered.assets),('Total liabilities',entered.liabilities),('Net worth',entered.netWorth),
          ]) ListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text(name),subtitle:Text(s.money(amount,currency:currency))),
          note('Available balance excludes locked deposits, credit limits and funds allocated to savings goals.'),
          link('View all currency balances',()=>open(c,const ReportsPage(initialTab:'Net worth'))),
        ]),
      ]),
      panel(c,[heading('Cash flow',action:link('Reports',()=>open(c,const ReportsPage()))),
        filters(['Weekly','Monthly'],period,(v)=>setState(()=>period=v)),
        _cashBars(s,chart.cashPoints(chartPeriod,grouping:period=='Weekly'?'Daily':null),currency),
      ]),
      panel(c,[heading('Budget overview',action:link('Budgets',()=>open(c,const _BudgetsPage()))),
        if(budgets.isEmpty)note('No budgets in the current cycle.'),
        for(final budget in (overall==null?budgets.take(3):[overall]))
          Builder(builder:(_){
            final usage=s.budgetUsage(budget);
            final near=usage.spent*4>=usage.allocation*3;
            return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(budget['title']??budget['category']),
              Text('${s.money(usage.spent)} used of ${s.money(usage.allocation)}'),
              if(!s.privacyMode) LinearProgressIndicator(
                value:(usage.spent/usage.allocation).clamp(0.0,1.0),
                color:usage.remaining<0?red:near?Colors.amber.shade800:green),
            ]);
          }),
      ]),
      panel(c,[heading('Upcoming payments',action:link('View all',()=>open(c,const _UpcomingPayments()))),
        if(payments.isEmpty&&loans.isEmpty)note('No bills or repayments due in the next seven days.'),
        for(final r in payments.take(3))
          ListTile(contentPadding:EdgeInsets.zero,title:Text(r['name']),subtitle:Text("Due ${r['next']}"),
            onTap:()=>open(c,const _UpcomingPayments())),
        for(final r in loans.take(2))
          ListTile(contentPadding:EdgeInsets.zero,title:Text(r['name']),subtitle:Text("Repayment due ${r['due']}"),
            onTap:()=>open(c,const _ObligationsPage())),
      ]),
      panel(c,[heading('Savings goals',action:link('Savings',()=>open(c,const GoalPage(financeOnly:true)))),
        if(goals.isEmpty)note('No financial goals yet.'),
        for(final g in goals.take(3))goalTile(c,s,g),
      ]),
      panel(c,[heading('Fixed deposits',action:link('View all',()=>open(c,const FixedDepositsPage()))),
        if(deposits.isEmpty)link('Add fixed deposit',()=>_addFixedDeposit(c)),
        for(final d in deposits.take(3))_accountTile(c,s,d),
      ]),
      panel(c,[heading('Recent transactions',action:link('Transactions',()=>open(c,const TransactionsPage()))),
        if(transactions.isEmpty)note('No transactions recorded.'),
        for(final r in transactions.take(4))_transactionTile(c,s,r),
      ]),
      if(insights.isNotEmpty)panel(c,[heading('Financial insights'),for(final entry in insights) note(entry)]),
      Wrap(spacing:8,children:[
        ActionChip(label:const Text('Calendar'),onPressed:()=>open(c,const _FinancialCalendar())),
        ActionChip(label:const Text('Obligations'),onPressed:()=>open(c,const _ObligationsPage())),
        ActionChip(label:const Text('Templates'),onPressed:()=>open(c,const _FinanceTemplates())),
        ActionChip(label:const Text('Assets'),onPressed:()=>open(c,const Records('Asset'))),
        ActionChip(label:const Text('Finance settings'),onPressed:()=>open(c,const _FinanceSettingsPage())),
      ]),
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
      if(!widget.savingsOnly) _financeTotalsPanel(c,s),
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
    if (!s.privacyMode && a['fdRate'] != null && a['fdRate'] > 0) Text("Annual rate ${decimal(a['fdRate'])}% | ${a['fdMethod']} | ${a['fdFrequency']}"),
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
  const TransactionsPage({super.key,this.initialAccount,this.initial=const FinanceFilter()});
  final int? initialAccount;
  final FinanceFilter initial;
  @override ConsumerState<TransactionsPage> createState()=>_TransactionsPageState();
}
class _TransactionsPageState extends ConsumerState<TransactionsPage> {
  late String kind=widget.initial.kind??'All';
  String query='';
  late int? account=widget.initialAccount??widget.initial.account;
  late int? category=widget.initial.category,subcategory=widget.initial.subcategory;
  late Set<String> tags={...widget.initial.tags};
  late FinancePeriod? dateRange=widget.initial.period;
  bool sortAmount=false;

  FinanceFilter get selection=>FinanceFilter(period:dateRange,currency:widget.initial.currency,account:account,
    category:category,subcategory:subcategory,kind:kind=='All'?null:kind,tags:tags);

  @override
  Widget build(BuildContext c) {
    final s=ref.watch(storeProvider);
    final labels=s.knownFinanceTags;
    final search=query.trim().toLowerCase();
    final rows=FinanceReport(s,selection).records.where((row){
      if(search.isEmpty)return true;
      final text=[row['description'],row['reference'],financeKind(row),row['day'],
        if(!s.privacyMode)decimal(row['amount']),label(s,'categories',row['category']),
        label(s,'accounts',row['account']),label(s,'accounts',row['destination']),...financeTags(row)].join(' ').toLowerCase();
      return text.contains(search)||(!s.privacyMode&&minor(search.replaceAll(',',''))==row['amount']);
    }).toList();
    if(sortAmount&&!s.privacyMode)rows.sort((a,b){
      final diff=(b['amount'] as int).compareTo(a['amount'] as int);
      return diff==0?compareFinanceTransactions(a,b):diff;
    });
    final items=<Object>[];
    String? current;
    for(final row in rows){
      if((!sortAmount||s.privacyMode)&&current!=row['day']){
        current=row['day'];items.add(row['day'] as String);
      }
      items.add(row);
    }
    final filterWidgets=Column(children:[
      TextField(decoration:const InputDecoration(hintText:'Search transactions',prefixIcon:Icon(Icons.search)),
        onChanged:(value)=>setState(()=>query=value)),
      filters(['All',...financeKinds],kind,(v)=>setState(()=>kind=v)),
      ExpansionTile(title:const Text('Filters and sort'),children:[
        _financePicker('Account',s.rows('accounts').where((r)=>r['demo']!=1).toList(),account,
          (v)=>setState(()=>account=v),optional:true,none:'All accounts'),
        _financePicker('Category',s.rows('categories'),category,
          (v)=>setState((){category=v;subcategory=null;}),optional:true,none:'All categories'),
        if(category!=null)_financePicker('Subcategory',s.rows('finance_subcategories').where((r)=>r['category']==category).toList(),
          subcategory,(v)=>setState(()=>subcategory=v),optional:true,none:'Entire category'),
        if(labels.isNotEmpty)Wrap(spacing:8,children:[for(final name in labels)
          FilterChip(label:Text(name),selected:tags.contains(name),onSelected:(v)=>setState(()=>v?tags.add(name):tags.remove(name)))]),
        ListTile(title:const Text('Date range'),
          subtitle:Text(dateRange==null?'All dates':'${dayKey(dateRange!.start)} to ${dayKey(shift(dateRange!.end,-1))}'),
          onTap:()async{
            final range=dateRange;
            final v=await showDateRangePicker(context:c,firstDate:DateTime(1900),lastDate:DateTime.now(),
              initialDateRange:range==null?null:DateTimeRange(start:range.start,end:shift(range.end,-1)));
            if(v!=null&&mounted)setState(()=>dateRange=FinancePeriod(v.start,shift(v.end,1)));
          },
          trailing:dateRange==null?null:IconButton(tooltip:'Clear dates',icon:const Icon(Icons.clear),onPressed:()=>setState(()=>dateRange=null))),
        if(!s.privacyMode)SwitchListTile(title:const Text('Sort by highest amount'),value:sortAmount,onChanged:(v)=>setState(()=>sortAmount=v)),
      ]),
      if(rows.isEmpty)note('No transactions match these filters.'),
    ]);
    return Scaffold(
      appBar:AppBar(title:const Text('Transactions'),actions:[
        _reportPrivacyButton(c,s),
        IconButton(tooltip:'Export transactions',onPressed:()=>open(c,_FinanceExportPage(selection)),icon:const Icon(Icons.file_download_outlined)),
        IconButton(tooltip:'Templates',onPressed:()=>open(c,const _FinanceTemplates()),icon:const Icon(Icons.bookmarks_outlined)),
      ]),
      body:SafeArea(child:ListView.builder(padding:const EdgeInsets.fromLTRB(16,8,16,88),
        itemCount:items.length+1,itemBuilder:(c,index){
          if(index==0)return filterWidgets;
          final item=items[index-1];
          return item is String ? Padding(padding:const EdgeInsets.only(top:16,bottom:4),
            child:Text(_transactionDayLabel(item),style:Theme.of(c).textTheme.titleSmall)) :
            _transactionTile(c,s,item as RowData,accountId:account);
        })),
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
    final trend=s.accountBalanceTrend(account,FinancePeriod.preset('Last 6 Months',DateTime.now()));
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
        panel(c,[heading('Balance over time',action:link('Account report',()=>open(c,
          ReportsPage(initialTab:'Accounts',initialAccount:account['id'])))),
          _moneyLine(s,trend,currency)]),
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
