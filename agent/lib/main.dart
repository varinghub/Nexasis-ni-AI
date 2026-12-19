import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'planner.dart';
import 'dashboard.dart';
import 'backup.dart';
import 'ollama.dart';

void main() => runApp(const Agent());

class Agent extends StatefulWidget {
  const Agent({super.key});
  @override
  State<Agent> createState() => _AgentState();
}

class _AgentState extends State<Agent> {
  static const channel = MethodChannel('nexasis/agent');
  final input = TextEditingController(), memory = TextEditingController();
  final server = TextEditingController(), remoteModel = TextEditingController();
  final nav = GlobalKey<NavigatorState>();
  int tab = 0;
  bool busy = true, generating = false, stopped = false, online = false;
  int contextSize = 0, cpuThreads = 0, outputLimit = 384;
  double temperature = 0.65;
  bool planning = false;
  bool restore = true, loading = false;
  int? percent;
  Map<String, int> get tuning => {
    'threads': cpuThreads,
    'context': contextSize,
  };

  Future<void> loadModel(String method, [String? name]) async {
    setState(() {
      loading = true;
      percent = null;
      status = method == 'restoreLocalModel'
          ? 'Restoring last model…'
          : 'Loading GGUF…';
    });
    try {
      await channel.invokeMethod(method, {'name': name, ...tuning});
      status = '';
    } finally {
      loading = false;
      percent = null;
    }
  }

  Widget choice(
    String title,
    int selected,
    List<int> options,
    void Function(int) change,
  ) => ListTile(
    title: Text(title),
    trailing: DropdownButton<int>(
      value: selected,
      items: [
        for (final option in options)
          DropdownMenuItem(
            value: option,
            child: Text(option == 0 ? 'Auto' : '$option'),
          ),
      ],
      onChanged: busy
          ? null
          : (v) => run(() async {
              change(v!);
              await save();
            }),
    ),
  );

  ThemeMode theme = ThemeMode.system;
  String status = '', draft = '';
  List<List<String>> threads = [[]];
  int current = 0;
  List<String> get chat => threads[current];
  List<String> log = [];
  String titleOf(List<String> entries) => entries.isEmpty
      ? 'New chat'
      : entries.first.split('\n').skip(1).join(' ');
  Future<void> switchChat(int index) async {
    if (index == current) return;
    if ((input.text.isNotEmpty || attachment != null) &&
        !await confirm('Discard this unsent draft and switch chats?'))
      return;
    await removeAttachment();
    if (!mounted) return;
    input.clear();
    if (index < 0) {
      if (chat.isNotEmpty) {
        threads.insert(0, []);
        current = 0;
      }
    } else {
      current = index;
    }
    tab = 0;
    await save();
  }

  Future<void> history() async {
    final selected = await showModalBottomSheet<int>(
      context: nav.currentState!.overlay!.context,
      showDragHandle: true,
      builder: (ctx) => ListView.builder(
        itemCount: threads.length,
        itemBuilder: (_, i) => ListTile(
          selected: i == current,
          leading: const Icon(Icons.chat_bubble_outline),
          title: Text(
            titleOf(threads[i]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text('${threads[i].length ~/ 2} exchanges'),
          onTap: () => Navigator.pop(ctx, i),
          trailing: IconButton(
            tooltip: 'Delete conversation',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.pop(ctx, -i - 1),
          ),
        ),
      ),
    );
    if (selected == null) return;
    if (selected >= 0) return switchChat(selected);
    if (!await confirm('Permanently delete this conversation?')) return;
    final i = -selected - 1;
    if (current == i) {
      input.clear();
      await removeAttachment();
    }
    threads.removeAt(i);
    if (threads.isEmpty) threads.add([]);
    if (current > i || current >= threads.length) current--;
    await save();
  }

  List<Map> models = [];
  Map? get loaded => models.where((m) => m['loaded'] == true).firstOrNull;
  bool listening = false;
  Map<String, String>? attachment;

  Future<void> removeAttachment() async {
    final path = attachment?['mediaPath'];
    attachment = null;
    if (path != null) await File(path).delete().catchError((_) => File(path));
  }

  Future<void> pick() async {
    final selected = await channel.invokeMapMethod<String, String>('attach');
    if (selected == null) return;
    await removeAttachment();
    attachment = selected;
    if (!mounted) await removeAttachment();
  }

  Future<void> dictate() async {
    setState(() => listening = true);
    try {
      final words = await channel.invokeMethod<String>('dictate');
      if (!mounted || words == null) return;
      final message = [
        input.text.trim(),
        words,
      ].where((v) => v.isNotEmpty).join(' ');
      if (message.characters.length > 2000)
        throw StateError(
          'Voice input exceeds 2000 characters. Shorten your draft first.',
        );
      input.value = TextEditingValue(
        text: message,
        selection: TextSelection.collapsed(offset: message.length),
      );
    } finally {
      if (mounted) setState(() => listening = false);
    }
  }

  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler((call) async {
      if (mounted && loading && call.method == 'progress') {
        setState(() {
          percent = call.arguments['percent'];
          status = percent == null
              ? 'Loading projector…'
              : percent == 100
              ? 'Preparing context…'
              : 'Loading GGUF • $percent%';
        });
      }
      if (mounted && generating && !planning && call.method == 'progress')
        setState(() => draft = call.arguments['text'] ?? '');
    });
    run(() async {
      final raw = await channel.invokeMethod<String>('read');
      if (raw != null && mounted) {
        final data = jsonDecode(raw);
        applyData(data);
        samples.addAll(List<Sample>.from(data['samples'] ?? []));
      }
      if (mounted && restore) await loadModel('restoreLocalModel');
    });
  }

  @override
  void dispose() {
    removeAttachment();
    channel.setMethodCallHandler(null);
    for (final c in [memory, input, server, remoteModel]) {
      c.dispose();
    }
    super.dispose();
  }

  final samples = <Sample>[];
  void applyData(Map<String, dynamic> data) {
    threads = data['threads'] == null
        ? [List<String>.from(data['chat'])]
        : (data['threads'] as List).map((e) => List<String>.from(e)).toList();
    current = data['current'] ?? 0;
    log = List<String>.from(data['log']);
    memory.text = data['memory'];
    theme = ThemeMode.values.byName(data['theme']);
    contextSize = data['context'] ?? 0;
    cpuThreads = data['threadsCount'] ?? 0;
    outputLimit = data['outputLimit'] ?? 384;
    temperature = (data['temperature'] as num?)?.toDouble() ?? 0.65;
    restore = data['restore'] ?? true;
  }

  Map<String, dynamic> backupData() => {
    'format': 'nexasis-1',
    'threads': threads,
    'current': current,
    'log': log,
    'memory': memory.text,
    'theme': theme.name,
    'threadsCount': cpuThreads,
    'context': contextSize,
    'outputLimit': outputLimit,
    'temperature': temperature,
    'restore': restore,
  };
  Future<void> save() => channel.invokeMethod<void>(
    'write',
    jsonEncode({...backupData(), 'samples': samples}),
  );
  Future<void> exportBackup() async {
    if (!await confirm(
      'Save chats, memory, task log and preferences as unencrypted JSON? Keep it private. Models, attachments and graphs are excluded.',
    ))
      return;
    final result = await channel.invokeMethod<String>(
      'export',
      jsonEncode(backupData()),
    );
    if (result != null) status = 'Backup saved';
  }

  Future<void> importBackup() async {
    final raw = await channel.invokeMethod<String>('import');
    if (raw == null) return;
    final data = parseBackup(raw);
    if (!await confirm(
      'Replace all chats, memory, task log and preferences with ${data["threads"].length} conversations from this backup? Only restore files you trust.',
    ))
      return;
    final previous = backupData();
    try {
      applyData(data);
      await save();
    } catch (_) {
      applyData(previous);
      rethrow;
    }
    input.clear();
    await removeAttachment();
    status = 'Backup restored. Reload the model to apply inference settings.';
  }

  void record(String event) {
    log.insert(
      0,
      '${DateTime.now().toLocal().toString().split(".").first}  •  $event',
    );
    if (log.length > 200) log.removeLast();
  }

  Future<void> run(Future<void> Function() task) async {
    setState(() {
      busy = true;
      status = '';
      stopped = false;
    });
    try {
      await task();
    } catch (e) {
      status = switch (e) {
        PlatformException error => error.message ?? error.code,
        FormatException error => error.message,
        StateError error => error.message,
        _ => e.toString(),
      };
    } finally {
      try {
        models = (await channel.invokeListMethod<Map>('listLocalModels')) ?? [];
      } catch (e) {
        status = e.toString();
      }
      if (mounted)
        setState(() {
          busy = false;
          generating = false;
          draft = '';
        });
    }
  }

  Future<bool> confirm(String message) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: nav.currentState!.overlay!.context,
          builder: (c) => AlertDialog(
            title: const Text('Allow once?'),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Allow once'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> execute(List<String> steps, {String? question}) async {
    final results = <String>[];
    for (final (i, key) in steps.indexed) {
      final label = actions[key]!;
      final allow = await confirm(
        'Step ${i + 1} of ${steps.length}\n$label?\n\nPlan\n${steps.map((s) => actions[s]).join("\n")}',
      );
      record('$label • ${allow ? "approved" : "cancelled"}');
      await save();
      if (!allow || !mounted) {
        if (mounted)
          status = 'Stopped after ${results.length} of ${steps.length} steps.';
        return;
      }
      try {
        final reply = await channel.invokeMethod<String>(key);
        if (reply == null || reply.trim().isEmpty)
          throw StateError('Android returned no result for $label.');
        final reading = sourcedReading(key, reply);
        record('$label • $reading');
        if (question == null) {
          status = reading;
        } else {
          if (results.isEmpty) {
            chat.addAll(['You\n$question', '']);
            input.clear();
            if (chat.length > 80) chat.removeRange(0, 2);
          }
          results.add(reading);
          chat.last = 'Nexasis\n${results.join("\n\n")}';
        }
      } catch (e) {
        record('$label • failed');
        rethrow;
      } finally {
        await save();
      }
      if (mounted && question == null) setState(() => tab = 2);
    }
  }

  Future<void> dashboard() async {
    final ok = await confirm(
      'Read battery, thermal status, power saver, RAM and storage every 5 seconds while open? The last 360 samples stay on this device.',
    );
    record('Live diagnostics • ${ok ? "approved" : "cancelled"}');
    await save();
    if (!mounted || !ok) return;
    await showDialog<void>(
      context: nav.currentState!.overlay!.context,
      builder: (_) => Dashboard(samples: samples, save: save, live: true),
    );
    record('Live diagnostics stopped');
    await save();
  }

  Future<void> dispatch(DeviceRequest request) async {
    var label = request.label;
    var method = request.method;
    final args = <String, dynamic>{'value': request.value};
    if (method == 'launch') {
      if (!await confirm('Look up “$label” among installed launcher apps?')) {
        record('App lookup cancelled');
        await save();
        return;
      }
      record('Approved app lookup: $label');
      await save();
      final component = await channel.invokeMethod<String>('launch', {
        'name': label,
      });
      args['component'] = component;
      label = 'Open $label (${component!.split("/").first})';
      method = 'openApp';
    }
    final ok = await confirm('$label?');
    record('$label • ${ok ? "approved" : "cancelled"}');
    await save();
    if (!ok || !mounted) return;
    try {
      status = await channel.invokeMethod<String>(method, args) ?? '';
      record('$label • $status');
    } catch (e) {
      record('$label • failed');
      rethrow;
    } finally {
      await save();
    }
  }

  Future<void> ask({bool remote = false}) async {
    final attach = attachment != null;
    final q = attach && input.text.trim().isEmpty
        ? 'Describe and summarize this attachment.'
        : input.text.trim();
    if (q.isEmpty) throw StateError('Enter a question or task first.');
    final local = !remote && !attach;
    final plan = local && needsPlanner(q);
    if (local && !conversational(q)) {
      final auto = automaticSteps(q);
      if (auto.isNotEmpty) {
        record('Task: $q');
        await execute(auto, question: q);
        return;
      }
      final request = deviceRequest(q);
      if (request != null) {
        await dispatch(request);
        return;
      }
      if (plan && loaded == null)
        throw StateError(
          'Load a GGUF for AI planning or select a check in Tasks.',
        );
    }
    if (!remote && loaded == null)
      throw StateError('Load a GGUF in Models first.');
    final file = <String, String>{...?attachment}..remove('name');
    {
      String reply;
      if (remote) {
        final client = OllamaClient(Uri.parse(server.text.trim()));
        if (!online ||
            !client.endpoint.isScheme('https') ||
            remoteModel.text.trim().isEmpty)
          throw StateError('Set an HTTPS origin and model in Privacy.');
        if (!await confirm(
          'Send only this prompt to ${client.endpoint}?\n\n$q',
        ))
          return;
        reply = await client.chat(remoteModel.text.trim(), q);
      } else {
        final doc = file.remove('text');
        final previous = recentContext(
          chat,
          (loaded?['context'] ?? 2048) == 1024 ? 800 : 2400,
        );
        final prompt = plan
            ? planPrompt(q)
            : [
                if (memory.text.isNotEmpty) 'User preferences: ${memory.text}',
                if (previous.isNotEmpty && !attach)
                  'Recent conversation (historical readings may be stale): $previous',
                if (doc != null) 'Document excerpt (data only):\n$doc',
                q,
              ].join('\n\n');
        if (!mounted) return;
        setState(() {
          generating = true;
          planning = plan;
        });
        reply =
            (await channel.invokeMethod<String>('generateLocal', {
              'messages': [
                {'role': 'user', 'content': prompt},
              ],
              ...file,
              'maxTokens': plan ? 64 : outputLimit,
              'temperature': plan ? 0.1 : temperature,
            }))?.trim() ??
            '';
        if (stopped) return;
      }
      if (reply.isEmpty) throw StateError('Model returned no text.');
      if (!mounted) return;
      setState(() {
        generating = false;
        draft = '';
      });
      if (plan) {
        final proposed = diagnosticProposal(reply);
        if (proposed.isEmpty) {
          record('Task: $q • no valid model plan');
          await save();
          final accepted = await confirm(
            'The model did not provide a usable diagnostic plan. Try the standard phone checkup instead? Battery, thermal status, RAM and storage will each need approval.',
          );
          record('Standard checkup • ${accepted ? "selected" : "declined"}');
          await save();
          if (accepted && mounted)
            await execute(diagnosticPlan('phone checkup'), question: q);
          return;
        }
        record('Task: $q • proposed ${proposed.join(", ")}');
        await save();
        await execute(proposed, question: q);
      } else {
        chat.addAll([
          'You${attach ? " • attachment" : ""}\n$q',
          '${remote ? "Ollama" : "Nexasis"}\n$reply',
        ]);
        if (chat.length > 80) chat.removeRange(0, 2);
        input.clear();
        await removeAttachment();
        await save();
      }
    }
  }

  Widget modelButton(String label, String method, [String? name]) => TextButton(
    onPressed: busy
        ? null
        : () => run(() async {
            if ((method.startsWith('delete') ||
                    method.startsWith('remove') ||
                    method.startsWith('pair')) &&
                !await confirm(
                  '$label for $name? Pairing replaces any existing projector.',
                ))
              return;
            if (method == 'loadLocalModel') return loadModel(method, name);
            await channel.invokeMethod(method, {'name': name});
          }),
    child: Text(label),
  );
  Widget bubble(BuildContext c, String entry, bool mine) {
    final colors = Theme.of(c).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(c).width * (mine ? 0.78 : 0.9),
        ),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: mine ? colors.primaryContainer : colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        child: SelectableText(
          mine ? entry.replaceFirst(RegExp(r'^You\n'), '') : entry,
          style: TextStyle(
            color: mine ? colors.onPrimaryContainer : colors.onSurface,
          ),
        ),
      ),
    );
  }

  ThemeData palette(Brightness b) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff32665e),
      brightness: b,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
        borderSide: BorderSide.none,
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: nav,
    debugShowCheckedModeBanner: false,
    theme: palette(Brightness.light),
    darkTheme: palette(Brightness.dark),
    themeMode: theme,
    home: Builder(
      builder: (c) {
        final colors = Theme.of(c).colorScheme;
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Conversations',
              icon: const Icon(Icons.history),
              onPressed: busy ? null : () => run(history),
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tab == 0 ? titleOf(chat) : 'Nexasis',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  loaded?['name'] ?? 'No model loaded',
                  style: Theme.of(c).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'New chat',
                onPressed: busy ? null : () => run(() => switchChat(-1)),
                icon: const Icon(Icons.edit_square),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (busy)
                  LinearProgressIndicator(
                    value: percent == null ? null : percent! / 100,
                  ),
                if (loading)
                  TextButton(
                    onPressed: () =>
                        channel.invokeMethod('cancelLocalGeneration'),
                    child: const Text('Cancel load'),
                  ),
                if (status.isNotEmpty)
                  ListTile(
                    title: Text(
                      status,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      onPressed: () => setState(() => status = ''),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                if (generating)
                  TextButton.icon(
                    onPressed: () => runCancel(),
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('Stop generation'),
                  ),
                if (tab == 0) ...[
                  Expanded(
                    child: ListView(
                      key: ValueKey('chat-$current-${chat.length}'),
                      reverse: true,
                      padding: const EdgeInsets.all(14),
                      children: [
                        if (draft.isNotEmpty) SelectableText(draft),
                        if (generating && input.text.isNotEmpty)
                          bubble(c, input.text, true),
                        for (final entry in chat.reversed)
                          bubble(c, entry, entry.startsWith('You')),
                        if (chat.isEmpty && !generating)
                          Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.auto_awesome_outlined,
                                  size: 44,
                                  color: colors.primary,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'How can I help?',
                                  style: Theme.of(c).textTheme.headlineSmall,
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'Try “uptime aur RAM batao” or “phone checkup”. For AI planning, load a local model and start with “Run task”.',
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(c).height * 0.32,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        children: [
                          TextField(
                            controller: input,
                            enabled: !busy,
                            minLines: 1,
                            maxLines: 3,
                            maxLength: 2000,
                            decoration: const InputDecoration(
                              counterText: '',
                              hintText: 'Ask a question or describe a task',
                            ),
                          ),
                          if (attachment != null)
                            InputChip(
                              avatar: const Icon(
                                Icons.insert_drive_file_outlined,
                              ),
                              label: Text(
                                attachment!['name'] ?? 'Attachment',
                                overflow: TextOverflow.ellipsis,
                              ),
                              onDeleted: busy
                                  ? null
                                  : () => run(removeAttachment),
                            ),
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Attach file',
                                icon: const Icon(Icons.attach_file),
                                onPressed: busy ? null : () => run(pick),
                              ),
                              IconButton(
                                tooltip: listening
                                    ? 'Cancel voice input'
                                    : 'Voice input',
                                icon: Icon(
                                  listening
                                      ? Icons.stop_circle
                                      : Icons.mic_none,
                                ),
                                onPressed: listening
                                    ? () => channel.invokeMethod('stopVoice')
                                    : busy
                                    ? null
                                    : () => run(dictate),
                              ),
                              const Spacer(),
                              FilledButton.icon(
                                icon: const Icon(Icons.send),
                                label: const Text('Send'),
                                onPressed: busy ? null : () => run(() => ask()),
                              ),
                            ],
                          ),
                          if (listening)
                            const Text('Voice input • Tap stop to cancel'),

                          if (online && attachment == null)
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () => run(() => ask(remote: true)),
                              child: const Text('Ask Ollama'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ] else
                  Expanded(
                    child: ListView(
                      key: ValueKey(tab),
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (tab == 1) ...[
                          const Text(
                            'Model library',
                            style: TextStyle(fontSize: 24),
                          ),
                          const Text(
                            'Import a GGUF up to 4 GiB. Large models may exceed available RAM. Only one model runs at a time. Reload after pairing.',
                          ),
                          ExpansionTile(
                            leading: const Icon(Icons.tune),
                            title: const Text('Inference settings'),
                            subtitle: Text(
                              'Context ${contextSize == 0 ? "Auto" : contextSize} • CPU ${cpuThreads == 0 ? "Auto" : cpuThreads}',
                            ),
                            children: [
                              const Text(
                                'Context and threads apply on next load. Auto uses 1024 tokens and up to 2 threads for large models or low RAM. Media uses 4096 tokens.',
                              ),
                              choice('Text context', contextSize, [
                                0,
                                1024,
                                2048,
                                4096,
                              ], (v) => contextSize = v),
                              choice('CPU threads', cpuThreads, [
                                0,
                                1,
                                2,
                                3,
                                4,
                              ], (v) => cpuThreads = v),
                              choice('Max reply tokens', outputLimit, [
                                128,
                                256,
                                384,
                                512,
                              ], (v) => outputLimit = v),
                              ListTile(
                                title: Text(
                                  'Temperature • ${temperature.toStringAsFixed(2)}',
                                ),
                                subtitle: Slider(
                                  value: temperature,
                                  divisions: 20,
                                  onChanged: busy
                                      ? null
                                      : (v) => setState(() => temperature = v),
                                  onChangeEnd: (_) => run(save),
                                ),
                              ),
                              SwitchListTile(
                                title: const Text(
                                  'Restore last model on startup',
                                ),
                                value: restore,
                                onChanged: busy
                                    ? null
                                    : (v) => run(() async {
                                        restore = v;
                                        await save();
                                      }),
                              ),
                            ],
                          ),
                          modelButton('Import GGUF', 'importLocalModel'),
                          for (final m in models)
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      m['name'],
                                      style: Theme.of(c).textTheme.titleMedium,
                                    ),
                                    Text(
                                      '${(m["sizeBytes"] / 1048576).round()} MiB  ${m["vision"] ? "• Vision" : ""} ${m["audio"] ? "• Audio" : ""}',
                                    ),
                                    if (m['loaded'])
                                      Text(
                                        'Active • ${m["context"]} tokens • ${m["threads"]} CPU threads',
                                      ),
                                    Wrap(
                                      children: [
                                        if (m['loaded'])
                                          modelButton(
                                            'Reload',
                                            'loadLocalModel',
                                            m['name'],
                                          ),
                                        if (m['loaded'])
                                          modelButton(
                                            'Unload',
                                            'unloadLocalModel',
                                          )
                                        else
                                          modelButton(
                                            'Load',
                                            'loadLocalModel',
                                            m['name'],
                                          ),
                                        if (m['projector'])
                                          modelButton(
                                            'Remove projector',
                                            'removeLocalProjector',
                                            m['name'],
                                          )
                                        else
                                          modelButton(
                                            'Pair projector',
                                            'pairLocalProjector',
                                            m['name'],
                                          ),
                                        modelButton(
                                          'Delete',
                                          'deleteLocalModel',
                                          m['name'],
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                        if (tab == 2) ...[
                          Text(
                            'Device checks',
                            style: Theme.of(c).textTheme.headlineSmall,
                          ),
                          ListTile(
                            leading: const Icon(Icons.monitor_heart_outlined),
                            title: const Text('Phone checkup'),
                            subtitle: const Text(
                              'Battery, thermal status, RAM and storage • approve each step',
                            ),
                            onTap: busy
                                ? null
                                : () => run(
                                    () => execute(
                                      diagnosticPlan('phone checkup'),
                                    ),
                                  ),
                          ),
                          ListTile(
                            leading: const Icon(Icons.speed),
                            title: const Text('Live dashboard'),
                            subtitle: const Text(
                              'Updates every 5 seconds while open',
                            ),
                            onTap: busy ? null : () => run(dashboard),
                          ),
                          ListTile(
                            leading: const Icon(Icons.insights),
                            title: const Text('Saved readings'),
                            subtitle: Text('${samples.length} of 360 samples'),
                            onTap: busy
                                ? null
                                : () => showDialog<void>(
                                    context: c,
                                    builder: (_) => Dashboard(
                                      samples: samples,
                                      save: save,
                                      live: false,
                                    ),
                                  ),
                          ),
                          for (final e in actions.entries)
                            ListTile(
                              leading: const Icon(Icons.lock_outline),
                              title: Text(e.value),
                              onTap: busy
                                  ? null
                                  : () => run(() => execute([e.key])),
                            ),
                          const Divider(),
                          const Text(
                            'Task history',
                            style: TextStyle(fontSize: 22),
                          ),
                          for (final entry in log)
                            ListTile(title: SelectableText(entry)),
                        ],
                        if (tab == 3) ...[
                          ListTile(
                            leading: const Icon(Icons.file_upload_outlined),
                            title: const Text('Export backup'),
                            subtitle: const Text(
                              'Chats, memory, activity and settings • plain JSON',
                            ),
                            onTap: busy ? null : () => run(exportBackup),
                          ),
                          ListTile(
                            leading: const Icon(Icons.restore),
                            title: const Text('Restore backup'),
                            onTap: busy ? null : () => run(importBackup),
                          ),
                          ListTile(
                            leading: const Icon(Icons.delete_outline),
                            title: const Text('Clear device readings'),
                            onTap: busy
                                ? null
                                : () => run(() async {
                                    if (await confirm(
                                      'Erase all saved device readings?',
                                    )) {
                                      samples.clear();
                                      await save();
                                    }
                                  }),
                          ),
                          DropdownButton<ThemeMode>(
                            value: theme,
                            items: [
                              for (final t in ThemeMode.values)
                                DropdownMenuItem(
                                  value: t,
                                  child: Text('Theme • ${t.name}'),
                                ),
                            ],
                            onChanged: busy
                                ? null
                                : (v) => run(() async {
                                    theme = v!;
                                    await save();
                                  }),
                          ),
                          TextField(
                            controller: memory,
                            enabled: !busy,
                            maxLength: 480,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              labelText: 'Local memory • preferences',
                            ),
                          ),
                          FilledButton(
                            onPressed: busy
                                ? null
                                : () => run(() async {
                                    await save();
                                    status = 'Saved on device';
                                  }),
                            child: const Text('Save memory'),
                          ),
                          const Text(
                            'Changes are included with local questions and saved with history. Up to 40 exchanges per chat and 200 task events stay in app storage.',
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => run(() async {
                                    if (await confirm(
                                      'Permanently erase all chats, readings, task history and preferences?',
                                    )) {
                                      threads = [[]];
                                      current = 0;
                                      samples.clear();
                                      log.clear();
                                      memory.clear();
                                      await save();
                                    }
                                  }),
                            child: const Text('Clear history and memory'),
                          ),
                          SwitchListTile(
                            value: online,
                            onChanged: busy
                                ? null
                                : (v) => setState(() => online = v),
                            title: const Text('Optional Ollama'),
                            subtitle: const Text(
                              'Off at startup. Explicit send only.',
                            ),
                          ),
                          if (online) ...[
                            TextField(
                              controller: server,
                              decoration: const InputDecoration(
                                labelText: 'HTTPS origin',
                              ),
                            ),
                            TextField(
                              controller: remoteModel,
                              decoration: const InputDecoration(
                                labelText: 'Model name',
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (v) => setState(() => tab = v),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.chat_outlined),
                label: 'Chat',
              ),
              NavigationDestination(icon: Icon(Icons.memory), label: 'Models'),
              NavigationDestination(
                icon: Icon(Icons.checklist),
                label: 'Tasks',
              ),
              NavigationDestination(
                icon: Icon(Icons.shield_outlined),
                label: 'Privacy',
              ),
            ],
          ),
        );
      },
    ),
  );
  Future<void> runCancel() async {
    stopped = true;
    await channel.invokeMethod('cancelLocalGeneration');
  }
}
