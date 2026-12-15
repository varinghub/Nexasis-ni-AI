import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
void main()=>runApp(const MaterialApp(debugShowCheckedModeBanner:false,home:Agent()));
class Agent extends StatefulWidget {
 const Agent({super.key});
 @override State<Agent> createState()=>_AgentState();
}
class _AgentState extends State<Agent>{
 static const channel=MethodChannel('nexasis/agent');
 int tab=0; bool enabled=false,busy=false,dark=true;
 String output=''; final history=<String>[];
 Future<void> execute(String action) async {
 if(!enabled||busy)return;
 setState(()=>busy=true);
 try{
 final allow=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Permission required'),content:Text('Read $action from this device?'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Deny')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Allow once'))]));
 if(!mounted||allow!=true||!enabled)return;
 final value=await channel.invokeMethod<String>(action);
 if(mounted)setState((){output=value??'No result';history.add(output);});
 }catch(e){if(mounted)setState(()=>output='Action failed: $e');}
 finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>Theme(data:ThemeData(colorScheme:ColorScheme.fromSeed(seedColor:Colors.deepPurpleAccent,brightness:dark?Brightness.dark:Brightness.light),useMaterial3:true),child:Scaffold(appBar:AppBar(title:const Text('Nexasis AI Agent')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(20),children:[
 if(tab==0)...[const Icon(Icons.auto_awesome,size:96,color:Colors.deepPurpleAccent),const SizedBox(height:24),const Text('How can I help you today?',style:TextStyle(fontSize:26)),const Text('Private • Permission-first'),FilledButton(onPressed:()=>setState(()=>tab=1),child:const Text('Open Agent Workspace')),const ListTile(leading:Icon(Icons.memory),title:Text('Offline AI'),subtitle:Text('Local model engine not installed yet'))],
 if(tab==1)...[SwitchListTile(title:const Text('Agent Mode'),value:enabled,onChanged:busy?null:(v)=>setState(()=>enabled=v)),ListTile(leading:const Icon(Icons.phone_android),title:const Text('Device information'),onTap:enabled&&!busy?()=>execute('deviceInfo'):null),ListTile(leading:const Icon(Icons.storage),title:const Text('Storage information'),onTap:enabled&&!busy?()=>execute('storageInfo'):null),if(busy)const LinearProgressIndicator(),SelectableText(output)],
 if(tab==2)...[const Text('Session history'),if(history.isEmpty)const Text('No actions yet'),...history.map((h)=>Card(child:Padding(padding:const EdgeInsets.all(12),child:SelectableText(h))))],
 if(tab==3)...[SwitchListTile(title:const Text('Dark theme'),value:dark,onChanged:(v)=>setState(()=>dark=v)),const ListTile(title:Text('Permissions'),subtitle:Text('Ask before every action')),const ListTile(title:Text('AI engines'),subtitle:Text('Offline engine pending; Ollama disabled'))]
 ])),bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:const [NavigationDestination(icon:Icon(Icons.home_outlined),label:'Home'),NavigationDestination(icon:Icon(Icons.smart_toy_outlined),label:'Agent'),NavigationDestination(icon:Icon(Icons.folder_outlined),label:'Library'),NavigationDestination(icon:Icon(Icons.shield_outlined),label:'Control')])));
}
