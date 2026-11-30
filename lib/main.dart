import 'dart:collection' show IterableExtensions;
import 'dart:async';
import 'dart:convert';
import 'package:csv/csv.dart';
import 'package:pdf/widgets.dart' as pw;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'core/metrics.dart';
import 'core/store.dart';
import 'core/vault.dart';
part 'ui/shared.dart';
part 'features/editor.dart';
part 'features/life.dart';
part 'features/personal.dart';
part 'features/workouts.dart';
part 'features/dashboard.dart';
part 'features/trackers.dart';
part 'features/analytics.dart';
part 'features/settings.dart';

void main(){WidgetsFlutterBinding.ensureInitialized();runApp(const Bootstrap());}
class Bootstrap extends StatefulWidget {
  const Bootstrap({super.key});
  @override State<Bootstrap> createState()=>_BootstrapState();
}
class _BootstrapState extends State<Bootstrap>{
  final store=Store();
  late Future<void> ready=store.init();
  @override Widget build(BuildContext context)=>FutureBuilder(future:ready,builder:(c,s){
    if(s.connectionState==ConnectionState.done && !s.hasError) return ProviderScope(
      overrides:[storeProvider.overrideWith((_)=>store)],child:const XTrack());
    return MaterialApp(debugShowCheckedModeBanner:false,theme:appearance(Brightness.light),home:BootstrapScreen(
      hasError:s.hasError,error:s.hasError?'${s.error}':null,onRetry:()=>setState(()=>ready=store.init())));
  });
}
class BootstrapScreen extends StatelessWidget{
  const BootstrapScreen({super.key,required this.hasError,this.error,required this.onRetry});
  final bool hasError;final String? error;final VoidCallback onRetry;
  @override Widget build(BuildContext c)=>Scaffold(backgroundColor:const Color(0xfff7f8f6),body:SafeArea(child:Column(children:[
    Expanded(child:Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
      SizedBox(width:84,height:84,child:Stack(alignment:Alignment.center,children:[
        const SizedBox.expand(child:CircularProgressIndicator(strokeWidth:2.5,backgroundColor:Color(0xffdcebe1),valueColor:AlwaysStoppedAnimation<Color>(green))),
        const Icon(Icons.explore_outlined,size:34,color:green)
      ])),
      const SizedBox(height:28),
      const Text('XTrack',style:TextStyle(fontSize:30,fontWeight:FontWeight.w800,color:Color(0xff17231b))),
      const SizedBox(height:18),
      Text(hasError?'Could not open XTrack':'Getting your day ready',style:const TextStyle(fontSize:19,fontWeight:FontWeight.w700,color:Color(0xff17231b))),
      const SizedBox(height:8),
      Text(hasError?'Your private workspace could not be opened.':'Opening your private workspace',style:const TextStyle(fontSize:14,color:Color(0xff65736a)),textAlign:TextAlign.center),
      if(hasError&&error!=null)Padding(padding:const EdgeInsets.fromLTRB(28,12,28,0),child:Text(error!,style:const TextStyle(fontSize:11,color:Color(0xff89938d)),textAlign:TextAlign.center,maxLines:3,overflow:TextOverflow.ellipsis)),
      if(hasError)Padding(padding:const EdgeInsets.only(top:20),child:FilledButton.icon(onPressed:onRetry,icon:const Icon(Icons.refresh),label:const Text('Retry')))
      else const Padding(padding:EdgeInsets.only(top:32),child:SizedBox(width:150,child:LinearProgressIndicator(minHeight:4,color:green,backgroundColor:Color(0xffdcebe1))))
    ]))),
    const Padding(padding:EdgeInsets.symmetric(horizontal:20,vertical:18),child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(Icons.shield_outlined,size:19,color:green),SizedBox(width:9),Text('Your data stays on this device',style:TextStyle(fontSize:13,color:Color(0xff53645a))) ]))
  ])));
}
const green=Color(0xff16a34a), accent=Color(0xff22c55e), red=Color(0xffdc4047);
ThemeData appearance(Brightness b){
  final dark=b==Brightness.dark;
  final scheme=ColorScheme.fromSeed(seedColor:green,brightness:b).copyWith(primary:dark?accent:green,surface:dark?const Color(0xff1b1d1c):Colors.white);
  return ThemeData(useMaterial3:true,colorScheme:scheme,scaffoldBackgroundColor:dark?const Color(0xff101010):const Color(0xfff5f7f6),
    appBarTheme:const AppBarTheme(backgroundColor:Colors.transparent,scrolledUnderElevation:0),
    inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:dark?const Color(0xff252826):const Color(0xfff0f3f1),border:const OutlineInputBorder(borderRadius:BorderRadius.all(Radius.circular(14)),borderSide:BorderSide.none),enabledBorder:const OutlineInputBorder(borderRadius:BorderRadius.all(Radius.circular(14)),borderSide:BorderSide.none),focusedBorder:const OutlineInputBorder(borderRadius:BorderRadius.all(Radius.circular(14)),borderSide:BorderSide(color:green,width:1.5))),
    navigationBarTheme:NavigationBarThemeData(height:72,labelBehavior:NavigationDestinationLabelBehavior.alwaysShow,indicatorColor:green.withAlpha(36)),
    filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(minimumSize:const Size(48,48),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)))),
    chipTheme:ChipThemeData(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14))));
}
class XTrack extends ConsumerStatefulWidget{
  const XTrack({super.key});
  @override ConsumerState<XTrack> createState()=>_XTrackState();
}
class _XTrackState extends ConsumerState<XTrack> with WidgetsBindingObserver{
  late bool locked;
  Timer? timer;
  String date=today;
  @override void initState(){super.initState();locked=ref.read(storeProvider).hasPin;WidgetsBinding.instance.addObserver(this);
    timer=Timer.periodic(const Duration(seconds:30),(_){if(date!=today){date=today;ref.read(storeProvider).refresh();}});}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);timer?.cancel();super.dispose();}
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.paused && ref.read(storeProvider).hasPin) setState(()=>locked=true);
    if(state==AppLifecycleState.resumed){ref.read(storeProvider).resumed(); }
  }
  @override Widget build(BuildContext context){
    final s=ref.watch(storeProvider);
    return MaterialApp(title:'XTrack',debugShowCheckedModeBanner:false,theme:appearance(Brightness.light),darkTheme:appearance(Brightness.dark),
      themeMode:ThemeMode.values.byName(s.pref('theme','system')),home:const Shell(),
      builder:(context,child)=>Stack(children:[Offstage(offstage:locked,child:ExcludeFocus(excluding:locked,child:child!)),
        if(locked) Positioned.fill(child:HeroControllerScope.none(child:Navigator(onGenerateRoute:(_)=>MaterialPageRoute(builder:(_)=>LockPage(onUnlock:()=>setState(()=>locked=false))))))]));
  }
}
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override State<Shell> createState()=>_ShellState();
}
class _ShellState extends State<Shell>{
  int index=2;
  // Keep Dashboard in the middle: it is the app's primary landing point.
  static const titles=['Finance','Planner','Dashboard','Personal','More'];
  static const symbols=[Icons.account_balance_wallet_outlined,Icons.calendar_month_outlined,Icons.home_outlined,Icons.person_outline,Icons.more_horiz];
  DateTime selected=DateTime.now();
  @override Widget build(BuildContext c)=>Scaffold(
    appBar:AppBar(title:Text(titles[index],style:const TextStyle(fontWeight:FontWeight.w800)),actions:[
      IconButton(tooltip:'Search',onPressed:()=>open(c,const SearchRecords()),icon:const Icon(Icons.search)),
      IconButton(tooltip:'Reminders',onPressed:()=>open(c,const ReminderPage()),icon:const Icon(Icons.notifications_none))]),
    body:SafeArea(child:IndexedStack(index:index,children:[const Finance(),Planner(selected,(d)=>setState(()=>selected=d)),const Dashboard(),const LifeHub(),const MoreHub()])),
    floatingActionButton:index==4?null:FloatingActionButton.small(tooltip:'Quick Add',onPressed:()=>addMenu(c,index,selected),child:const Icon(Icons.add)),
    bottomNavigationBar:NavigationBar(selectedIndex:index,onDestinationSelected:(i)=>setState(()=>index=i),destinations:[
      for(var i=0;i<titles.length;i++)NavigationDestination(icon:Icon(symbols[i]),label:titles[i])]));
}
