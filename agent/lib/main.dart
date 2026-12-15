import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'ollama.dart';
void main()=>runApp(const MaterialApp(debugShowCheckedModeBanner:false,home:Agent()));
class Agent extends StatefulWidget {
 const Agent({super.key});
 @override State<Agent> createState()=>_AgentState();
}
class _AgentState extends State<Agent>{
 static const channel=MethodChannel('nexasis/agent');
 int tab=0; bool enabled=false,busy=false,dark=true;
 final server=TextEditingController(); final prompt=TextEditingController(); List<String> models=[]; String? selected; OllamaClient? client; String reply=''; bool connecting=false;
 @override void dispose(){server.dispose();prompt.dispose();super.dispose();}
 Future<void> connect() async {setState((){connecting=true;client=null;models=[];selected=null;reply='';});try{final c=OllamaClient(Uri.parse(server.text.trim()));final list=await c.models();if(mounted)setState((){client=c;models=list;selected=list.isEmpty?null:list.first;reply=list.isEmpty?'No models installed':'Connected';});}catch(e){if(mounted)setState(()=>reply='Connection failed: $e');}finally{if(mounted)setState(()=>connecting=false);}}
 Future<void> ask() async {final c=client;final m=selected;final p=prompt.text.trim();if(c==null||m==null||p.isEmpty||connecting)return;setState(()=>connecting=true);try{final answer=await c.chat(m,p);if(mounted)setState(()=>reply=answer);}catch(e){if(mounted)setState(()=>reply='Request failed: $e');}finally{if(mounted)setState(()=>connecting=false);}}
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
 if(tab==0)...[const Icon(Icons.auto_awesome,size:96,color:Colors.deepPurpleAccent),const SizedBox(height:24),const Text('How can I help you today?',style:TextStyle(fontSize:26)),const Text('Private • Permission-first'),FilledButton(onPressed:()=>setState(()=>tab=1),child:const Text('Open Agent Workspace')),TextField(controller:server,enabled:!connecting,decoration:const InputDecoration(labelText:'Ollama server URL',hintText:'http://192.168.1.10:11434')),OutlinedButton(onPressed:connecting?null:connect,child:const Text('Connect to server')),if(models.isNotEmpty)DropdownButton<String>(value:selected,items:models.map((m)=>DropdownMenuItem(value:m,child:Text(m))).toList(),onChanged:connecting?null:(v)=>setState(()=>selected=v)),TextField(controller:prompt,decoration:const InputDecoration(labelText:'Ask AI'),maxLines:3),FilledButton(onPressed:connecting||selected==null?null:ask,child:const Text('Send to selected server')),if(connecting)const LinearProgressIndicator(),SelectableText(reply)],
 if(tab==1)...[SwitchListTile(title:const Text('Agent Mode'),value:enabled,onChanged:busy?null:(v)=>setState(()=>enabled=v)),ListTile(leading:const Icon(Icons.phone_android),title:const Text('Device information'),onTap:enabled&&!busy?()=>execute('deviceInfo'):null),ListTile(leading:const Icon(Icons.storage),title:const Text('Storage information'),onTap:enabled&&!busy?()=>execute('storageInfo'):null),if(busy)const LinearProgressIndicator(),SelectableText(output)],
 if(tab==2)...[const Text('Session history'),if(history.isEmpty)const Text('No actions yet'),...history.map((h)=>Card(child:Padding(padding:const EdgeInsets.all(12),child:SelectableText(h))))],
 if(tab==3)...[SwitchListTile(title:const Text('Dark theme'),value:dark,onChanged:(v)=>setState(()=>dark=v)),const ListTile(title:Text('Permissions'),subtitle:Text('Ask before every action')),const ListTile(title:Text('AI engines'),subtitle:Text('Integration pending'))]
 ])),bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:const [NavigationDestination(icon:Icon(Icons.home_outlined),label:'Home'),NavigationDestination(icon:Icon(Icons.smart_toy_outlined),label:'Agent'),NavigationDestination(icon:Icon(Icons.folder_outlined),label:'Library'),NavigationDestination(icon:Icon(Icons.shield_outlined),label:'Control')])));
}
