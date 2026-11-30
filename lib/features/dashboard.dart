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
  const Dashboard({super.key});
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
  String period='Month',kind='All',query='';
  bool archived=false;
  @override Widget build(BuildContext c){
    final s=ref.watch(storeProvider),b=buckets(period=='All'?'Year':period);
    final rows=recent(s).where((r)=>period=='All'||within(r['day'],b.first.start,b.last.end)).toList();
    final found=rows.where((r)=>(kind=='All'||kind==r['kind']) && [r['description'],r['kind'],r['day'],label(s,'categories',r['category']),label(s,'accounts',r['account']),label(s,'accounts',r['destination'])].join(' ').toLowerCase().contains(query.toLowerCase()));
    final accounts=s.rows('accounts').where((r)=>archived||r['archived']==0);
    return feed([panel(c,[heading('Manage money'),Wrap(spacing:6,runSpacing:2,children:[
        ActionChip(avatar:const Icon(Icons.pie_chart_outline),label:const Text('Budgets'),onPressed:()=>open(c,const Records('Budget'))),
        ActionChip(avatar:const Icon(Icons.savings_outlined),label:const Text('Fixed deposits'),onPressed:()=>showModalBottomSheet<void>(context:c,showDragHandle:true,builder:(sheetContext)=>SafeArea(child:feed([heading('Fixed deposits'),for(final a in accounts.where((a)=>a['type']=='Fixed deposit'))ListTile(title:Text(a['name']),subtitle:Text('${s.money(s.balance(a))} · Matures ${a['maturity']}'),onTap:(){Navigator.pop(sheetContext);open(c,AccountDetail(a));}),if(!accounts.any((a)=>a['type']=='Fixed deposit'))note('No fixed deposits yet.'),FilledButton.icon(onPressed:(){Navigator.pop(sheetContext);open(c,Editor(kind:'Account',initialAccountType:'Fixed deposit'));},icon:const Icon(Icons.add),label:const Text('Add fixed deposit'))])))),
        ActionChip(avatar:const Icon(Icons.trending_up),label:const Text('Investments'),onPressed:()=>open(c,const Records('Asset'))),
        ActionChip(avatar:const Icon(Icons.receipt_long_outlined),label:const Text('Loans & recurring'),onPressed:()=>open(c,const FinanceTools()))])]),filters(['Week','Month','Year','All'],period,(v)=>setState(()=>period=v)),const SizedBox(height:10),overview(c,s,rows),
      panel(c,[heading('Accounts',action:link('Add account',()=>edit(c,'Account'))),if(accounts.isEmpty)note('Create your first account.'),
        for(final a in accounts.where((a)=>a['type']!='Fixed deposit')) ListTile(contentPadding:EdgeInsets.zero,leading:badge(a),title:Text(a['name']),subtitle:Text(a['archived']==1?'Archived':a['type']),trailing:Text(s.money(s.balance(a))),onTap:()=>open(c,AccountDetail(a))),
        if(accounts.any((a)=>a['type']=='Fixed deposit'))heading('Fixed deposits'),
        for(final a in accounts.where((a)=>a['type']=='Fixed deposit'))ListTile(title:Text(a['name']),subtitle:Text('${s.money(s.balance(a))} · ${a['maturity']}'),onTap:()=>open(c,AccountDetail(a)),trailing:a['archived']==0?link('Payout',()=>payout(c,s,a)):null),
        if(s.rows('accounts').any((r)=>r['archived']==1))link(archived?'Hide archived':'Show archived',()=>setState(()=>archived=!archived))]),
      panel(c,[heading('Expenses by category'),donut(s,rows)]),
      panel(c,[heading('Transactions',action:link('Add',()=>quick(c))),TextField(decoration:const InputDecoration(hintText:'Search transactions',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>query=v)),const SizedBox(height:8),
        filters(['All','Income','Expense','Transfer'],kind,(v)=>setState(()=>kind=v)),if(found.isEmpty)note('No matching transactions.'),for(final r in found)txTile(c,s,r)])]);
  }
}
class AccountDetail extends ConsumerWidget{
  const AccountDetail(this.account,{super.key});
  final RowData account;
  @override Widget build(BuildContext c,WidgetRef ref){
    final s=ref.watch(storeProvider),rows=recent(s).where((r)=>r['account']==account['id']||r['destination']==account['id']).take(30).toList();
    return Scaffold(appBar:AppBar(title:Text(account['name']),actions:[IconButton(tooltip:'Edit account',onPressed:()=>edit(c,'Account',account),icon:const Icon(Icons.edit_outlined))]),body:SafeArea(child:feed([
      panel(c,[Text(account['type'],style:Theme.of(c).textTheme.titleMedium),const SizedBox(height:8),Text(s.money(s.balance(account)),style:Theme.of(c).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.bold)),if(account['type']=='Fixed deposit')... [note('Maturity date · ${account['maturity']}'),if(account['archived']==0)FilledButton.tonal(onPressed:()=>payout(c,s,account),child:const Text('Record payout'))]]),
      panel(c,[heading('Transactions'),if(rows.isEmpty)note('No transactions for this account yet.'),for(final r in rows)txTile(c,s,r)])
    ])));
  }
}
