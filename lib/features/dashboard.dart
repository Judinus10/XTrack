part of '../main.dart';
Widget overview(BuildContext c,Store s,List<RowData> records,{bool excludeDemo=false}){
  final balance=s.rows('accounts').where((a)=>a['type']!='Fixed deposit'&&(!excludeDemo||a['demo']!=1)).fold<int>(0,(sum,a)=>sum+s.balance(a));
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
      overview(c,s,monthly,excludeDemo:true),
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
  final routine = store.rows('workout_templates')
      .where((row) => row['id'] == assignment?['template']).firstOrNull;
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
    if (active != null || routine != null)
      FilledButton.icon(
        onPressed: () => guard(c, () async {
          if (onGym != null) onGym();
          if (active != null) {
            await open<void>(c, WorkoutSessionPage(active['id']));
          } else if (routine != null) {
            await startWorkout(c, store, routine);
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
    total(s.rows('transactions').where((r)=>r['demo']!=1&&r['kind']==kind&&within(r['day'],day.start,day.end)),kind)/100];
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
    final s=ref.watch(storeProvider),now=DateTime.now(),week=buckets('Week');
    final transactions=recent(s).where((r)=>r['demo']!=1).toList();
    final accounts=s.rows('accounts').where((a)=>a['demo']!=1&&a['archived']==0&&a['type']!='Fixed deposit').toList();
    final deposits=s.rows('accounts').where((a)=>a['demo']!=1&&a['archived']==0&&a['type']=='Fixed deposit').toList();
    final range=period=='Week'?week:period=='Year'?buckets('Year'):buckets('Month');
    final totals=transactions.where((r)=>within(r['day'],range.first.start,range.last.end)).toList();
    return feed([
      Align(alignment:Alignment.centerRight,child:DropdownButton<String>(value:period,underline:const SizedBox.shrink(),items:const [
        DropdownMenuItem(value:'Week',child:Text('This week')),DropdownMenuItem(value:'Month',child:Text('This month')),DropdownMenuItem(value:'Year',child:Text('This year')),
      ],onChanged:(v){if(v!=null)setState(()=>period=v);})),
      overview(c,s,totals,excludeDemo:true),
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
        ActionChip(avatar:const Icon(Icons.pie_chart_outline),label:const Text('Budgets'),onPressed:()=>open(c,const Records('Budget'))),
        ActionChip(avatar:const Icon(Icons.trending_up),label:const Text('Assets'),onPressed:()=>open(c,const Records('Asset'))),
        ActionChip(avatar:const Icon(Icons.receipt_long_outlined),label:const Text('Loans & recurring'),onPressed:()=>open(c,const FinanceTools())),
      ])]),
    ]);
  }
}

Widget _accountTile(BuildContext c,Store s,RowData a){
  final fixed=a['type']=='Fixed deposit';
  return ListTile(contentPadding:EdgeInsets.zero,
    leading:CircleAvatar(backgroundColor:green.withAlpha(22),foregroundColor:green,child:Icon(fixed?Icons.lock_outline:icons[a['icon']]??Icons.account_balance_wallet_outlined)),
    title:Text(a['name'],maxLines:1,overflow:TextOverflow.ellipsis),
    subtitle:Text(fixed?'Matures ${a['maturity']??'Date not set'}':a['type']),
    trailing:Row(mainAxisSize:MainAxisSize.min,children:[Text(s.money(s.balance(a)),style:const TextStyle(fontWeight:FontWeight.w600),maxLines:1),const Icon(Icons.chevron_right)]),
    onTap:()=>open(c,AccountDetail(a)));
}

void _addFixedDeposit(BuildContext c){open(c,const Editor(kind:'Account',initialAccountType:'Fixed deposit'));}

Widget _transactionTile(BuildContext c,Store s,RowData r,{int? accountId}){
  final kind=r['kind'],income=kind=='Income',transfer=kind=='Transfer';
  final color=income?green:transfer?Colors.blueGrey:red;
  final description=(r['description'] as String).trim();
  final title=transfer?'Transfer':description.isNotEmpty?description:label(s,'categories',r['category']);
  final account=label(s,'accounts',r['account']),destination=label(s,'accounts',r['destination']);
  final time=r['minute']==null?'':clock(c,r['minute']);
  return ListTile(contentPadding:EdgeInsets.zero,
    leading:CircleAvatar(backgroundColor:color.withAlpha(22),foregroundColor:color,child:Icon(income?Icons.south_west:transfer?Icons.swap_horiz:Icons.shopping_bag_outlined)),
    title:Text(title,maxLines:1,overflow:TextOverflow.ellipsis),
    subtitle:Text('${account}${transfer?' → $destination':''} · ${r['day']}${time.isEmpty?'':' · $time'}',maxLines:2,overflow:TextOverflow.ellipsis),
    trailing:Text('${income||transfer&&accountId!=null&&r['destination']==accountId?'+':'−'}${s.money(r['amount'])}',style:TextStyle(color:color,fontWeight:FontWeight.w700),maxLines:1),
    onTap:()=>edit(c,kind,r));
}

class AccountsPage extends ConsumerStatefulWidget{
  const AccountsPage({super.key});
  @override ConsumerState<AccountsPage> createState()=>_AccountsPageState();
}
class _AccountsPageState extends ConsumerState<AccountsPage>{
  bool archived=false;
  @override Widget build(BuildContext c){
    final s=ref.watch(storeProvider);
    final rows=s.rows('accounts').where((a)=>a['demo']!=1&&(archived?a['archived']==1:a['archived']==0)).toList();
    final regular=rows.where((a)=>a['type']!='Fixed deposit').toList();
    final deposits=rows.where((a)=>a['type']=='Fixed deposit').toList();
    final now=DateTime.now();
    final monthly=recent(s).where((r)=>r['demo']!=1&&within(r['day'],DateTime(now.year,now.month,1),DateTime(now.year,now.month+1,1))).toList();
    return Scaffold(appBar:AppBar(title:const Text('Accounts'),actions:[
      IconButton(tooltip:'Add account',onPressed:()=>edit(c,'Account'),icon:const Icon(Icons.add)),
      PopupMenuButton<String>(onSelected:(v)=>setState(()=>archived=v=='archived'),itemBuilder:(_)=>[PopupMenuItem(value:archived?'active':'archived',child:Text(archived?'Show active':'Show archived'))]),
    ]),body:SafeArea(child:feed([
      overview(c,s,monthly,excludeDemo:true),
      panel(c,[heading(archived?'Archived accounts':'Your accounts',action:link('Add account',()=>edit(c,'Account'))),
        if(regular.isEmpty)note(archived?'No archived accounts.':'No accounts yet. Add one to get started.'),
        for(final a in regular)_accountTile(c,s,a)]),
      panel(c,[heading('Fixed deposits',action:link('View deposits',()=>open(c,const FixedDepositsPage()))),
        note('These are excluded from your available balance.'),
        if(deposits.isEmpty)TextButton.icon(onPressed:()=>_addFixedDeposit(c),icon:const Icon(Icons.add),label:const Text('Add fixed deposit')),
        if(deposits.isNotEmpty)TextButton.icon(onPressed:()=>open(c,const FixedDepositsPage()),icon:const Icon(Icons.chevron_right),label:Text('${deposits.length} deposit${deposits.length==1?'':'s'}'))]),
    ])));
  }
}

class FixedDepositsPage extends ConsumerWidget{
  const FixedDepositsPage({super.key});
  @override Widget build(BuildContext c,WidgetRef ref){
    final s=ref.watch(storeProvider);
    final deposits=s.rows('accounts').where((a)=>a['demo']!=1&&a['type']=='Fixed deposit'&&a['archived']==0).toList()
      ..sort((a,b)=>(a['maturity']??'9999').compareTo(b['maturity']??'9999'));
    return Scaffold(appBar:AppBar(title:const Text('Fixed deposits'),actions:[IconButton(tooltip:'Add fixed deposit',onPressed:()=>_addFixedDeposit(c),icon:const Icon(Icons.add))]),
      body:SafeArea(child:feed([
        Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:green.withAlpha(18),borderRadius:BorderRadius.circular(18)),child:const Row(children:[Icon(Icons.lock_outline,color:green),SizedBox(width:12),Expanded(child:Text('Fixed deposits are kept separate from your available balance.'))])),
        if(deposits.isEmpty)panel(c,[note('No fixed deposits yet.'),FilledButton.icon(onPressed:()=>_addFixedDeposit(c),icon:const Icon(Icons.add),label:const Text('Add fixed deposit'))]),
        for(final a in deposits)_fixedDepositCard(c,s,a),
        if(deposits.isNotEmpty)panel(c,[const Icon(Icons.calendar_month_outlined,color:green),note('When a deposit matures, record its payout here.')]),
      ])));
  }
}

Widget _fixedDepositCard(BuildContext c,Store s,RowData a){
  final start=DateTime.tryParse(a['started']??'')??DateTime.now(),maturity=DateTime.tryParse(a['maturity']??'')??DateTime.now();
  final span=maturity.difference(start).inDays,elapsed=DateTime.now().difference(start).inDays;
  final progress=span<=0?0.0:(elapsed/span).clamp(0.0,1.0).toDouble(),remaining=maturity.difference(DateTime.now()).inDays;
  final expected=a['expected'] as int? ?? s.balance(a),bank=a['bank']?.toString()??'';
  return panel(c,[
    Row(children:[badge(a),const SizedBox(width:10),Expanded(child:Text(bank.isNotEmpty?bank:a['name'],style:Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700))),
      IconButton(tooltip:'Edit fixed deposit',onPressed:()=>edit(c,'Account',a),icon:const Icon(Icons.edit_outlined)),
      PopupMenuButton<String>(onSelected:(v){if(v=='payout')payout(c,s,a);else if(v=='edit')edit(c,'Account',a);},itemBuilder:(_)=>const [PopupMenuItem(value:'edit',child:Text('Edit')),PopupMenuItem(value:'payout',child:Text('Record payout'))])]),
    const SizedBox(height:12),
    Row(children:[
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Deposit amount'),const SizedBox(height:4),Text(s.money(s.balance(a)),style:const TextStyle(fontWeight:FontWeight.w700,color:green))])),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Matures on'),const SizedBox(height:4),Text(a['maturity']??'Not set',style:const TextStyle(fontWeight:FontWeight.w600))])),
    ]),
    const SizedBox(height:10),Row(children:[const Expanded(child:Text('Expected payout')),Text(s.money(expected),style:const TextStyle(fontWeight:FontWeight.w700,color:green))]),
    const SizedBox(height:12),Row(children:[const Expanded(child:Text('Maturity progress')),Text('${(progress*100).round()}%',style:const TextStyle(fontWeight:FontWeight.w700,color:green))]),
    const SizedBox(height:6),LinearProgressIndicator(value:progress,minHeight:7,borderRadius:BorderRadius.circular(8)),
    const SizedBox(height:6),Text(remaining<0?'Matured · record payout':remaining==0?'Matures today':'${remaining} days remaining',style:Theme.of(c).textTheme.bodySmall),
    if(remaining<=0)Align(alignment:Alignment.centerRight,child:FilledButton.tonal(onPressed:()=>payout(c,s,a),child:const Text('Record payout'))),
  ]);
}

class TransactionsPage extends ConsumerStatefulWidget{
  const TransactionsPage({super.key});
  @override ConsumerState<TransactionsPage> createState()=>_TransactionsPageState();
}
class _TransactionsPageState extends ConsumerState<TransactionsPage>{
  String kind='All',query='',period='This month';
  @override Widget build(BuildContext c){
    final s=ref.watch(storeProvider),now=DateTime.now();
    final thisMonth='${now.year}-${now.month.toString().padLeft(2,'0')}';
    final previous=DateTime(now.year,now.month-1),lastMonth='${previous.year}-${previous.month.toString().padLeft(2,'0')}';
    final rows=recent(s).where((r){
      if(r['demo']==1||(kind!='All'&&r['kind']!=kind))return false;
      if(period=='This month'&&!(r['day'] as String).startsWith(thisMonth))return false;
      if(period=='Last month'&&!(r['day'] as String).startsWith(lastMonth))return false;
      final text=[r['description'],r['kind'],r['day'],label(s,'categories',r['category']),label(s,'accounts',r['account']),label(s,'accounts',r['destination'])].join(' ').toLowerCase();
      return text.contains(query.toLowerCase());
    }).toList();
    final grouped=<String,List<RowData>>{};
    for(final r in rows){grouped.putIfAbsent(r['day'],()=>[]).add(r);}
    return Scaffold(appBar:AppBar(title:const Text('Transactions'),actions:[
      PopupMenuButton<String>(tooltip:'Filter date',initialValue:period,onSelected:(v)=>setState(()=>period=v),itemBuilder:(_)=>const [PopupMenuItem(value:'This month',child:Text('This month')),PopupMenuItem(value:'Last month',child:Text('Last month')),PopupMenuItem(value:'All',child:Text('All dates'))]),
    ]),body:SafeArea(child:feed([
      TextField(decoration:const InputDecoration(hintText:'Search transactions',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>query=v)),
      const SizedBox(height:8),filters(['All','Income','Expense','Transfer'],kind,(v)=>setState(()=>kind=v)),
      Align(alignment:Alignment.centerLeft,child:TextButton.icon(onPressed:()=>setState(()=>period=period=='This month'?'Last month':period=='Last month'?'All':'This month'),icon:const Icon(Icons.calendar_month_outlined),label:Text(period))),
      if(rows.isEmpty)panel(c,[note('No transactions match these filters.'),TextButton.icon(onPressed:()=>quick(c),icon:const Icon(Icons.add),label:const Text('Add transaction'))]),
      for(final entry in grouped.entries)...[
        Padding(padding:const EdgeInsets.fromLTRB(4,8,4,4),child:Text(_transactionDayLabel(entry.key),style:Theme.of(c).textTheme.titleSmall?.copyWith(fontWeight:FontWeight.w700))),
        panel(c,[for(var i=0;i<entry.value.length;i++)...[if(i>0)const Divider(height:1),_transactionTile(c,s,entry.value[i])]]),
      ],
    ])),floatingActionButton:FloatingActionButton(onPressed:()=>quick(c),child:const Icon(Icons.add)));
  }
}

String _transactionDayLabel(String day){
  if(day==today)return 'Today · ${day.substring(8)} ${months[int.parse(day.substring(5,7))-1]}';
  if(day==dayKey(shift(DateTime.now(),-1)))return 'Yesterday · ${day.substring(8)} ${months[int.parse(day.substring(5,7))-1]}';
  return '${day.substring(8)} ${months[int.parse(day.substring(5,7))-1]} ${day.substring(0,4)}';
}

class AccountDetail extends ConsumerWidget{
  const AccountDetail(this.account,{super.key});
  final RowData account;
  @override Widget build(BuildContext c,WidgetRef ref){
    final s=ref.watch(storeProvider),rows=recent(s).where((r)=>r['demo']!=1&&(r['account']==account['id']||r['destination']==account['id'])).take(30).toList();
    final periods=[for(var i=5;i>=0;i--)DateTime(DateTime.now().year,DateTime.now().month-i,1)],labels=periods.map((d)=>months[d.month-1]).toList();
    final spots=<FlSpot>[for(var i=0;i<periods.length;i++)FlSpot(i.toDouble(),s.balance(account,until:dayKey(DateTime(periods[i].year,periods[i].month+1,0)))/100)];
    final fixed=account['type']=='Fixed deposit';
    return Scaffold(appBar:AppBar(title:Text(account['name']),actions:[IconButton(tooltip:'Edit account',onPressed:()=>edit(c,'Account',account),icon:const Icon(Icons.edit_outlined))]),
      body:SafeArea(child:feed([
        panel(c,[Row(children:[badge(account),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(account['type']),const SizedBox(height:6),Text(s.money(s.balance(account)),style:Theme.of(c).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800))])),IconButton(tooltip:'Show or hide amounts',onPressed:()=>guard(c,()=>s.setting('hidden',s.pref('hidden','0')=='1'?'0':'1')),icon:Icon(s.pref('hidden','0')=='1'?Icons.visibility_off_outlined:Icons.visibility_outlined))]),
          if(fixed)...[const SizedBox(height:12),Text('Matures on ${account['maturity']??'Date not set'}'),Text('Expected payout · ${s.money(account['expected'] as int? ?? s.balance(account))}'),if(account['archived']==0)Align(alignment:Alignment.centerRight,child:FilledButton.tonal(onPressed:()=>payout(c,s,account),child:const Text('Record payout')))] ]),
        if(!fixed)panel(c,[heading('Monthly balance trend'),SizedBox(height:155,child:LineChart(LineChartData(minX:0,maxX:(spots.length-1).toDouble(),titlesData:axis(labels),gridData:const FlGridData(show:false),borderData:FlBorderData(show:false),lineBarsData:[LineChartBarData(spots:spots,color:green,barWidth:3,dotData:const FlDotData(show:true),belowBarData:BarAreaData(show:true,color:green.withAlpha(24)))])))]),
        panel(c,[heading('Recent activity'),if(rows.isEmpty)note('No transactions for this account yet.'),for(final r in rows)_transactionTile(c,s,r,accountId:account['id'])]),
        if(!fixed)panel(c,[Row(children:[Expanded(child:OutlinedButton.icon(onPressed:()=>edit(c,'Transfer'),icon:const Icon(Icons.swap_horiz),label:const Text('Transfer'))),const SizedBox(width:10),Expanded(child:FilledButton.icon(onPressed:()=>quick(c),icon:const Icon(Icons.add),label:const Text('Add transaction')))])]),
      ])));
  }
}
