part of '../main.dart';
class LockPage extends StatefulWidget{
  const LockPage({super.key,required this.onUnlock});
  final VoidCallback onUnlock;
  @override State<LockPage> createState()=>_LockState();
}
class _LockState extends State<LockPage>{
  final pin=TextEditingController();
  bool busy=false;
  String error='';
  @override void dispose(){pin.dispose();super.dispose();}
  Future<void> unlock(bool bio) async {
    if(busy)return;
    setState(()=>busy=true);
    try{
      final passed=bio?await Vault.biometric():await Vault.check(pin.text);
      if(!mounted)return;
      if(passed){
        if(!await Vault.patternEnabled() && mounted){
          final next=await pattern(context,'Create your unlock pattern');
          if(next==null||!mounted||await pattern(context,'Confirm pattern')!=next)return;
          await Vault.setPin(next);
        }
        widget.onUnlock();
      }else{pin.clear();setState(()=>error='Authentication failed');}
    }catch(e){if(mounted)setState(()=>error=e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext c)=>PopScope(canPop:false,child:Scaffold(body:SafeArea(child:Center(child:SingleChildScrollView(padding:const EdgeInsets.all(26),child:Column(mainAxisSize:MainAxisSize.min,children:[
    const Icon(Icons.lock_outline,size:42,color:green),const SizedBox(height:18),Text('Unlock XTrack',style:Theme.of(c).textTheme.headlineSmall),const SizedBox(height:18),
    FutureBuilder<bool>(future:Vault.patternEnabled(),builder:(c,state){
      if(!state.hasData)return const CircularProgressIndicator();
      if(state.data!)return PatternPad((value){pin.text=value;unlock(false);});
      return TextField(controller:pin,keyboardType:TextInputType.number,obscureText:true,maxLength:6,decoration:const InputDecoration(labelText:'Existing PIN'),onSubmitted:(_)=>unlock(false));
    }),Text(error),
    Consumer(builder:(c,ref,_)=>ref.watch(storeProvider).bio?TextButton.icon(onPressed:busy?null:()=>unlock(true),icon:const Icon(Icons.fingerprint),label:const Text('Use biometrics')):const SizedBox())]))))));
}
Future<void> remindersEnabled(BuildContext c,Store s,bool value)=>guard(c,()async {
  if(value && !await s.alarms.permission())throw StateError('Notifications are disabled in Android settings.');
  await s.setting('notifications',value?'1':'0');
});
class ReminderPage extends ConsumerWidget{
  const ReminderPage({super.key});
  @override Widget build(BuildContext c,WidgetRef ref){
    final s=ref.watch(storeProvider),items=s.rows('reminders'),custom=s.rows('custom_reminders');
    return Scaffold(appBar:AppBar(title:const Text('Reminder schedule')),body:SafeArea(child:feed([
      panel(c,[heading('Stay on schedule'),note('Manage alerts for tasks, habits, and personal reminders.'),SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Local reminders'),subtitle:const Text('Show notifications on this device'),value:s.pref('notifications','0')=='1',onChanged:(v)=>remindersEnabled(c,s,v)),if(s.reminderError!=null)note(s.reminderError!)]),
      panel(c,[heading('Custom reminders'),if(custom.isEmpty)note('No custom reminders yet.'),for(final r in custom)ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.alarm_outlined,color:green),title:Text(r['name']),subtitle:Text('${r['day']} · ${clock(c,r['minute'])}'),trailing:IconButton(tooltip:'Delete reminder',icon:const Icon(Icons.delete_outline),onPressed:()=>guard(c,()=>s.remove('custom_reminders',r['id'])))),OutlinedButton.icon(onPressed:()=>customReminder(c,s),icon:const Icon(Icons.add),label:const Text('Add custom reminder'))]),
      panel(c,[heading('Task and habit reminders'),if(items.isEmpty)note('Set a reminder time while editing a task or habit.'),
      for(final r in items)Builder(builder:(_){
        final habit=r['habit']!=null,kind=habit?'Habit':'Task';
        final row=s.rows(habit?'habits':'tasks').firstWhere((v)=>v['id']==(r['habit']??r['task']));
        final time=TimeOfDay(hour:(r['minute'] as int)~/60,minute:(r['minute'] as int)%60);
        return ListTile(contentPadding:EdgeInsets.zero,leading:Icon(habit?Icons.repeat:Icons.task_alt,color:green),title:Text(row['name']),subtitle:Text('$kind · ${time.format(c)}${row['archived']==1||row['completed']!=null?' · inactive':''}'),trailing:const Icon(Icons.chevron_right),onTap:()=>edit(c,kind,row));
      })]),
    ])));
  }
}
class SettingsPage extends ConsumerStatefulWidget{
  const SettingsPage({super.key,this.security=false});
  final bool security;
  @override ConsumerState<SettingsPage> createState()=>_SettingsState();
}
class _SettingsState extends ConsumerState<SettingsPage>{
  bool busy=false;
  Future<void> run(Future<void> Function() work)async{
    if(busy)return;setState(()=>busy=true);
    await guard(context,work);if(mounted)setState(()=>busy=false);
  }
  Future<bool> verify(Store s)async{
    if(!s.hasPin)return true;
    final value=await Vault.patternEnabled()?await pattern(context,'Verify pattern'):await prompt(context,'Enter existing PIN',secret:true);
    if(value==null)return false;
    if(!await Vault.check(value))throw StateError('Incorrect PIN');
    return true;
  }
  Future<void> pin(Store s,bool enable)async{
    if(!await verify(s)||!mounted)return;
    if(enable){
      final value=await pattern(context,'Create pattern');
      if(value==null||!mounted)return;
      if(await pattern(context,'Confirm pattern')!=value)throw StateError('Patterns differ');
      await Vault.setPin(value);
    }else{
      await Vault.storage.delete(key:'bio');s.bio=false;
      await Vault.storage.delete(key:'pin');await Vault.storage.delete(key:'attempts');
    }
    s.hasPin=enable;await s.refresh();
  }
  Future<void> backup(Store s,bool restore)async{
    if (restore && !await verify(s)) return;
    if (!mounted) return;
    final bytes = restore ? await Vault.device.invokeMethod<Uint8List>('open') : null;
    if (!mounted || (restore && bytes == null)) return;
    final pass=await prompt(context,restore?'Backup passphrase':'Create backup passphrase (10+ characters)',secret:true);
    if(pass==null||!mounted)return;
    if(pass.length<10)throw StateError('Use a passphrase of at least 10 characters.');
    if(restore){
      final decoded=await Vault.unseal(pass,bytes!);
      if(!mounted||!await confirm(context,'Replace current records?',
        'Restore replaces all records and preferences after validation. Your device pattern is kept.'))return;
      await s.restoreFinanceBackup(decoded, (content) async {
        final path = await Vault.device.invokeMethod<String>('restoreReceipt', content);
        if (path == null) throw StateError('Could not restore a receipt image');
        return path;
      }, (path) async { await _deleteManagedImage(path); });
    }else{
      if(await prompt(context,'Confirm backup passphrase',secret:true)!=pass)throw StateError('Passphrases did not match');
      final result = await s.createFinanceBackup((path) =>
        Vault.device.invokeMethod<Uint8List>('readReceipt', {'path':path}));
      if (!mounted) return;
      if (result.missing > 0 && !await confirm(context,'Some receipt files are unavailable',
          '${result.missing} receipt files could not be found. Save the remaining records and receipts?')) return;
      final encrypted=await Vault.seal(pass,result.backup);
      if(encrypted.length>financeBackupLimit)throw StateError('Backup exceeds 32 MB');
      if(await Vault.device.invokeMethod<bool>('save',encrypted)!=true)return;
    }
    if(mounted)message(context,restore?'Backup restored':'Encrypted backup saved');
  }
  @override Widget build(BuildContext c){
    final s=ref.watch(storeProvider);
    Widget setting(String title,String key,List<String> options,String fallback)=>ListTile(title:Text(title),trailing:DropdownButton<String>(
      value:s.pref(key,fallback),items:[for(final o in options)DropdownMenuItem(value:o,child:Text(o))],onChanged:(v)=>run(()=>s.setting(key,v!))));
    return Scaffold(appBar:AppBar(title:Text(widget.security?'Security & backup':'App preferences')),body:SafeArea(child:AbsorbPointer(absorbing:busy,child:feed([
      if(busy)const LinearProgressIndicator(),
      if(!widget.security)...[
      panel(c,[heading('Appearance'),setting('Theme','theme',['system','light','dark'],'system'),setting('Default and reporting currency','currency',['LKR','USD','EUR','GBP','INR'],'LKR'),note('Existing accounts keep their recorded currency.')]),
      panel(c,[heading('Reminder behavior'),setting('Snooze minutes','snooze',['5','10','15','30','60'],'10'),note('Choose how long a reminder waits before it can alert you again.')]),
      ] else ...[
      panel(c,[heading('App lock'),SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Application pattern'),subtitle:const Text('Require your pattern to open XTrack'),value:s.hasPin,onChanged:(v)=>run(()=>pin(s,v))),
        if(s.hasPin)...[link('Change pattern',()=>run(()=>pin(s,true))),SwitchListTile(title:const Text('Biometric unlock'),value:s.bio,onChanged:(v)=>run(()async {
          if(!await verify(s))return;
          if(v&&!await Vault.biometric())throw StateError('Biometric verification failed');
          await Vault.storage.write(key:'bio',value:v?'1':'0');s.bio=v;await s.refresh();
        }))]]),
      panel(c,[heading('Encrypted backup'),note('Protect a copy of your records with a passphrase.'),ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.file_upload_outlined),title:const Text('Export encrypted backup'),subtitle:const Text('Save a protected copy'),onTap:()=>run(()=>backup(s,false))),
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.file_download_outlined),title:const Text('Restore encrypted backup'),subtitle:const Text('Replace records from a backup'),onTap:()=>run(()=>backup(s,true))),
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.delete_forever_outlined,color:red),title:const Text('Reset application data',style:TextStyle(color:red)),subtitle:const Text('Delete records and preferences on this device'),onTap:()=>run(()async{
          if(!await verify(s)||!c.mounted||!await confirm(c,'Reset XTrack?','Delete all records, preferences, PIN and reminders on this device?'))return;
          await s.reset();for(final k in ['bio','attempts','pin']){await Vault.storage.delete(key:k);}s.hasPin=false;s.bio=false;await s.refresh();
        }))]),
      ],
      panel(c,[heading('XTrack'),note('Version 3.0.0 · Offline personal tracker')])] ))));
  }
}
