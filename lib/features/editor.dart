part of '../main.dart';
class Editor extends ConsumerStatefulWidget{
  const Editor({super.key,required this.kind,this.row,this.initialDay,this.initialProject,this.initialAccountType});
  final String? initialDay;
  final int? initialProject;
  final String? initialAccountType;
  final String kind;
  final RowData? row;
  @override ConsumerState<Editor> createState()=>_EditorState();
}
class _EditorState extends ConsumerState<Editor>{
  final form=GlobalKey<FormState>();
  final fields=<String,TextEditingController>{};
  late final RowData v;
  int? minute;
  bool busy=false;
  String get kind=>widget.kind;
  String get table=>{'Account':'accounts','Task':'tasks','Habit':'habits','Goal':'goals'}[kind]!;
  @override void initState(){
    super.initState();
    final s=ref.read(storeProvider);
    v={ 'day':widget.initialDay??today,'type':widget.initialAccountType??'Cash','start':today,'days':127,'priority':'Medium','icon':'Leaf','color':'Green',
      'category':kind=='Goal'?'Personal':kind=='Task'?'Personal':null,'project':widget.initialProject,...?widget.row};
    for(final key in ['name','description','opening','unit','current','target','expected','bank','notes','creditLimit','statementDay','taskCategory']){
      final raw=key=='taskCategory'?v['category']:v[key];
      final initial=['opening','current','target','expected','creditLimit'].contains(key)?
        raw!=null?decimal(raw as int):['opening','current'].contains(key)?'0':'':raw?.toString()??'';
      fields[key]=TextEditingController(text:initial);
    }
    v['stage']??='To Do';
    if(kind=='Account'&&widget.row==null)v['icon']='Wallet';
    if(kind=='Goal'&&widget.row==null)v['icon']='Flag';
    if(widget.row!=null && (kind=='Habit'||kind=='Task')){
      minute=s.rows('reminders').where((r)=>r[kind.toLowerCase()]==widget.row!['id']).firstOrNull?['minute'];
    }
  }
  @override void dispose(){for(final f in fields.values){f.dispose();}super.dispose();}
  Widget field(String key,String title,{bool required=true,bool numeric=false,bool negative=false}){
    return TextFormField(controller:fields[key],maxLength:numeric?17: key=='description'?500:80,
      keyboardType:numeric?TextInputType.numberWithOptions(decimal:true,signed:negative):TextInputType.text,
      decoration:InputDecoration(labelText:title,counterText:''),
      validator:(raw){final text=raw?.trim()??'';if(required&&text.isEmpty)return 'Enter $title';
        if(numeric&&(required||text.isNotEmpty)){final n=minor(text);if(n==null)return 'Use up to 12 digits and two decimal places';
          if(!negative && (n<0 || (key=='target'&&n==0)))return 'Enter a valid positive value';}return null;});
  }
  Widget pick(String key,String title,List<String> values)=>DropdownButtonFormField<String>(
    value:v[key],isExpanded:true,decoration:InputDecoration(labelText:title),items:[for(final x in values) DropdownMenuItem(value:x,child:Text(x))],onChanged:(x){
      if(kind=='Account'&&key=='type'&&x=='Fixed deposit'&&widget.row==null){
        _editDeposit(context,ref.read(storeProvider));
      }else{
        setState(()=>v[key]=x);
      }
    });
  Future<void> date() async {
    final d=await showDatePicker(context:context,initialDate:DateTime.parse(v['day']),firstDate:DateTime(1900),lastDate:DateTime(2200));
    if(d!=null&&mounted)setState(()=>v['day']=dayKey(d));
  }
  Future<void> save() async {
    if(busy||!form.currentState!.validate())return;
    if(kind=='Habit'&&v['days']==0){message(context,'Choose at least one scheduled day');return;}
    setState(()=>busy=true);
    await guard(context,() async {
      final s=ref.read(storeProvider);
      String f(String k)=>fields[k]!.text.trim();
      final look={'icon':v['icon'],'color':v['color']};
      final RowData record;
      if(kind=='Account'){
        final statement=f('statementDay').isEmpty?null:int.tryParse(f('statementDay'));
        if(v['type']=='Credit card'&&f('statementDay').isNotEmpty&&
            (statement==null||statement<1||statement>31)) throw StateError('Statement day must be 1 through 31');
        record={'name':f('name'),'type':v['type'],'bank':f('bank'),'expected':minor(f('expected')),'started':v['started']??today,'maturityMinute':v['maturityMinute']??540,'maturity':v['type']=='Fixed deposit'?(v['maturity']??today):null,'opening':minor(f('opening')),'notes':f('notes'),'currency':v['currency'],'available':v['available'],
          'creditLimit':v['type']=='Credit card'?minor(f('creditLimit')):null,
          'statementDay':v['type']=='Credit card'?statement:null,
          'cardDue':v['type']=='Credit card'?v['cardDue']:null,'created':v['created']??(widget.row==null?today:null),...look};
      }else if(kind=='Habit'){
        record={'name':f('name'),'start':v['start'],'days':v['days'],...look};
      }else if(kind=='Task'){
        record={'name':f('name'),'day':v['day'],'startMinute':v['startMinute'],'endMinute':v['endMinute'],'project':v['project'],'stage':v['stage']??'To Do','priority':v['priority'],'category':f('taskCategory'),'description':f('description')};
      }else{
        record={'name':f('name'),'category':v['category'],'baseline':v['category']=='Weight loss'?(widget.row?['baseline']==null||widget.row?['baseline']==0?minor(f('current')):widget.row!['baseline']):0,'unit':v['category']=='Weight loss'?'kg':f('unit'),'day':v['day'],'target':minor(f('target')),'current':minor(f('current')),...look};
      }
      if(record['category']=='Weight loss' && record['baseline']<=record['target'])throw StateError('Target must be below starting weight');
      if(kind=='Task'&&v['endMinute']!=null&&(v['startMinute']==null||v['endMinute']<=v['startMinute']))throw StateError('End time must follow start time');
      if(kind=='Account'){
        await s.saveFinanceAccount(record,id:widget.row?['id']);
      }else{
        await s.save(table,record,id:widget.row?['id'],minute:minute);
      }
      if(mounted) Navigator.pop(context);
    });
    if(mounted)setState(()=>busy=false);
  }
  Future<void> action(bool archive) async {
    final row=widget.row!;
    final verb=archive?(row['archived']==1?'Unarchive':'Archive'):'Delete';
    if(!await confirm(context,'$verb $kind?',archive?'Existing history is kept.':'This record will be permanently deleted.'))return;
    if(!mounted)return;
    await guard(context,() async {
      final s=ref.read(storeProvider);
      if(archive){await s.change(table,row['id'],{'archived':row['archived']==1?0:1});}else{await s.remove(table,row['id']);}
      if(mounted)Navigator.pop(context);
    });
  }
  @override Widget build(BuildContext c){
    final s=ref.watch(storeProvider);
    if(s.privacyMode&&widget.row!=null&&(kind=='Account'||(kind=='Goal'&&v['category']=='Financial'))){
      return Scaffold(appBar:AppBar(title:Text(kind),actions:[_reportPrivacyButton(c,s)]),
        body:SafeArea(child:feed([note('Reveal financial amounts to edit this record.')])));
    }
    final widgets=<Widget>[
      field('name',kind=='Task'?'Title':'Name'),
      if(kind=='Account')...[
        pick('type','Account type',financeAccountTypes),
        field('opening','Opening balance',numeric:true,negative:true),
        if(v['type']!='Fixed deposit') field('bank','Institution (optional)',required:false),
        DropdownButtonFormField<String>(
          value:v['currency']??s.pref('currency','LKR'), decoration:const InputDecoration(labelText:'Account currency'),
          items:[for(final currency in ['LKR','USD','EUR','GBP','INR'])
              DropdownMenuItem(value:currency,child:Text(currency))],
          onChanged:(currency)=>setState(()=>v['currency']=currency)),
        field('notes','Notes (optional)',required:false),
        if(v['type']=='Credit card')...[
          field('creditLimit','Credit limit (optional)',required:false,numeric:true),
          field('statementDay','Statement day of month (optional)',required:false,numeric:true),
          ListTile(title:const Text('Payment due date'),subtitle:Text(v['cardDue']??'Choose date'),
            trailing:v['cardDue']==null?null:IconButton(tooltip:'Clear due date',icon:const Icon(Icons.clear),
              onPressed:()=>setState(()=>v['cardDue']=null)),
            onTap:()async{
              final d=await showDatePicker(context:c,initialDate:DateTime.tryParse(v['cardDue']??'')??DateTime.now(),
                firstDate:DateTime(1900),lastDate:DateTime(2200));
              if(mounted&&d!=null)setState(()=>v['cardDue']=dayKey(d));
            }),
        ],
        if(!['Credit card','Fixed deposit'].contains(v['type'])) SwitchListTile(
          contentPadding:EdgeInsets.zero,
          title:const Text('Include in available balance'),
          value:(v['available']??(v['type']=='Investment account'?0:1))==1,
          onChanged:(value)=>setState(()=>v['available']=value?1:0)),
      ],
      if(kind=='Account'&&v['type']=='Fixed deposit')...[
        field('bank','Institution (optional)',required:false),field('expected','Expected payout',numeric:true),
        ListTile(title:Text('Start date · ${v['started']??today}'),onTap:()async{final d=await showDatePicker(context:c,initialDate:DateTime.parse(v['started']??today),firstDate:DateTime(1900),lastDate:DateTime.now());if(d!=null)setState(()=>v['started']=dayKey(d));}),
        ListTile(title:Text('Reminder · ${clock(c,v['maturityMinute']??540)}'),onTap:()async{final t=await showTimePicker(context:c,initialTime:const TimeOfDay(hour:9,minute:0));if(t!=null)setState(()=>v['maturityMinute']=t.hour*60+t.minute);}),
      ],if(kind=='Account'&&v['type']=='Fixed deposit')ListTile(title:const Text('Maturity date'),subtitle:Text(v['maturity']??today),onTap:()async{final d=await showDatePicker(context:c,initialDate:DateTime.parse(v['maturity']??today),firstDate:DateTime(1900),lastDate:DateTime(2200));if(d!=null)setState(()=>v['maturity']=dayKey(d));}),
      if(kind=='Task')...[field('description','Description (optional)',required:false),field('taskCategory','Category'),pick('priority','Priority',['Low','Medium','High'])],
      if(kind=='Task')...[
        pick('stage','Status',['To Do','In Progress']),
        DropdownButtonFormField<int>(value:v['project'],decoration:const InputDecoration(labelText:'Project'),items:[const DropdownMenuItem<int>(value:null,child:Text('No project')),for(final p in s.rows('projects'))DropdownMenuItem<int>(value:p['id'],child:Text(p['name']))],onChanged:(id)=>setState(()=>v['project']=id)),
        for(final key in ['startMinute','endMinute'])ListTile(title:Text(key=='startMinute'?'Start time':'End time'),subtitle:Text(clock(c,v[key])),onTap:()async{final t=await showTimePicker(context:c,initialTime:TimeOfDay.now());if(t!=null)setState(()=>v[key]=t.hour*60+t.minute);})
      ],if(kind=='Goal')...[pick('category','Category',['Financial','Personal','Learning','Fitness','Weight loss','Custom']),if(v['category']!='Weight loss')field('unit','Unit (e.g. LKR, hours)'),note('A unit describes what you measure: kg, hours, books or LKR.'),field('target','Target',numeric:true),field('current','Current progress',numeric:true)],
      if(kind=='Goal'||kind=='Task')ListTile(title:Text(kind=='Goal'?'Deadline':'Due date'),subtitle:Text(v['day']),trailing:const Icon(Icons.calendar_today_outlined),onTap:date),
      if(kind=='Habit')...[heading('Scheduled days'),Wrap(spacing:6,children:[for(var i=0;i<7;i++)FilterChip(label:Text(weekdays[i]),selected:((v['days'] as int)&(1<<i))!=0,onSelected:(_)=>setState(()=>v['days']=(v['days'] as int)^(1<<i)))])],
      if(kind=='Habit'||kind=='Task') ListTile(title:const Text('Reminder'),subtitle:Text(minute==null?'Off':TimeOfDay(hour:minute!~/60,minute:minute!%60).format(c)),trailing:minute==null?const Icon(Icons.alarm_add):IconButton(tooltip:'Remove reminder',icon:const Icon(Icons.clear),onPressed:()=>setState(()=>minute=null)),
        onTap:() async {final t=await showTimePicker(context:c,initialTime:minute==null?const TimeOfDay(hour:9,minute:0):TimeOfDay(hour:minute!~/60,minute:minute!%60));if(t!=null&&mounted)setState(()=>minute=t.hour*60+t.minute);}),
      if(kind!='Task')...[pick('icon','Icon',icons.keys.toList()),pick('color','Color',colors.keys.toList())],
      if(widget.row!=null && (kind=='Task'||kind=='Goal'))CheckItems(kind,widget.row!['id']),
      if(widget.row!=null && ['Account','Habit'].contains(kind))OutlinedButton(onPressed:busy?null:()=>action(true),child:Text(widget.row!['archived']==1?'Unarchive':'Archive')),
      if(widget.row!=null && kind!='Account')TextButton(onPressed:busy?null:()=>action(false),child:const Text('Delete record',style:TextStyle(color:red)))];
    return Scaffold(appBar:AppBar(title:Text('${widget.row==null?'New':'Edit'} $kind')),body:SafeArea(child:Form(key:form,child:feed([for(final w in widgets)Padding(padding:const EdgeInsets.only(bottom:14),child:w)]))),bottomNavigationBar:SafeArea(top:false,child:Padding(padding:const EdgeInsets.fromLTRB(16,8,16,12),child:FilledButton(onPressed:busy?null:save,child:Text(busy?'Saving…':widget.row==null?'Create $kind':'Save changes')))));
  }
}
