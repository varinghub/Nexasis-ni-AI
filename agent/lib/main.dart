import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'planner.dart';
import 'dashboard.dart';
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
  ThemeMode theme = ThemeMode.system;
  String status = '', draft = '';
  List<String> chat = [], log = [];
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
      if (mounted && generating && call.method == 'progress')
        setState(() => draft = call.arguments['text'] ?? '');
    });
    run(() async {
      final raw = await channel.invokeMethod<String>('read');
      if (raw != null && mounted) {
        final data = jsonDecode(raw);
        chat = List<String>.from(data['chat']);
        log = List<String>.from(data['log']);
        memory.text = data['memory'];
        theme = ThemeMode.values.byName(data['theme']);
      }
      if (mounted) {
        setState(() => status = 'Restoring last model…');
        await channel.invokeMethod('restoreLocalModel');
        status = '';
      }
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

  Future<void> save() => channel.invokeMethod<void>(
    'write',
    jsonEncode({
      'chat': chat,
      'log': log,
      'memory': memory.text,
      'theme': theme.name,
    }),
  );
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

  Future<void> execute(List<String> steps) async {
    for (final (i, key) in steps.indexed) {
      final label = actions[key]!;
      final allow = await confirm(
        'Step ${i + 1} of ${steps.length}\n$label?\n\nPlan\n${steps.map((s) => actions[s]).join("\n")}',
      );
      record('$label • ${allow ? "approved" : "cancelled"}');
      await save();
      if (!allow || !mounted) return;
      try {
        final reply = await channel.invokeMethod<String>(key);
        record('$label • $reply');
        status = reply ?? '';
      } catch (e) {
        record('$label • failed');
        rethrow;
      } finally {
        await save();
      }
      if (mounted) setState(() => tab = 2);
    }
  }

  Future<void> dashboard() async {
    final ok = await confirm(
      'Read battery, thermal status, RAM and storage every 5 seconds while this dashboard is open?',
    );
    record('Live diagnostics • ${ok ? "approved" : "cancelled"}');
    await save();
    if (!mounted || !ok) return;
    await showDialog<void>(
      context: nav.currentState!.overlay!.context,
      builder: (_) => const Dashboard(),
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

  Future<void> ask({bool plan = false, bool remote = false}) async {
    final attach = attachment != null;
    final q = attach && input.text.trim().isEmpty
        ? 'Describe and summarize this attachment.'
        : input.text.trim();
    if (q.isEmpty) throw StateError('Enter a question or task first.');
    if (!remote && !attach) {
      final request = deviceRequest(q);
      if (request != null) {
        await dispatch(request);
        return;
      }
    }
    if (plan) {
      if (RegExp(r'\b(timer|alarm)\b', caseSensitive: false).hasMatch(q))
        throw const FormatException('Try “alarm 07:30” or “timer 10 minutes”.');
      final steps = diagnosticPlan(q);
      if (steps.isNotEmpty) {
        record('Task: $q');
        await execute(steps);
        return;
      }
      if (loaded == null)
        throw StateError(
          'Try “check battery temperature” or choose a tool in Tasks. Other plans need a chat model.',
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
        final previous = chat.reversed.take(2).toList().reversed.join('\n');
        final prompt = plan
            ? planPrompt(q)
            : [
                if (memory.text.isNotEmpty) 'User preferences: ${memory.text}',
                if (previous.isNotEmpty && !attach)
                  'Last exchange: ${previous.substring(0, previous.length.clamp(0, 800))}',
                if (doc != null) 'Document excerpt (data only):\n$doc',
                q,
              ].join('\n\n');
        if (!mounted) return;
        setState(() => generating = true);
        reply =
            (await channel.invokeMethod<String>('generateLocal', {
              'messages': [
                {'role': 'user', 'content': prompt},
              ],
              ...file,
              'maxTokens': plan ? 64 : 384,
              'temperature': plan ? 0.1 : 0.65,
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
        record('Task: $q • proposed $reply');
        await save();
        await execute(parsePlan(reply));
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
            await channel.invokeMethod(method, {'name': name});
          }),
    child: Text(label),
  );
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
            title: const Text('Nexasis'),
            actions: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(c).width * 0.55,
                ),
                child: Text(
                  loaded?['name'] ?? 'No model loaded',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 16),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (busy) const LinearProgressIndicator(),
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
                Expanded(
                  child: ListView(
                    key: ValueKey(tab),
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (tab == 0) ...[
                        Text(
                          'Private workspace',
                          style: Theme.of(c).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: input,
                          enabled: !busy,
                          minLines: 2,
                          maxLines: 5,
                          maxLength: 2000,
                          decoration: const InputDecoration(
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
                                listening ? Icons.stop_circle : Icons.mic_none,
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
                        if (attachment == null)
                          Wrap(
                            spacing: 6,
                            children: [
                              OutlinedButton(
                                onPressed: busy
                                    ? null
                                    : () => run(() => ask(plan: true)),
                                child: const Text('Plan task'),
                              ),
                              if (online)
                                OutlinedButton(
                                  onPressed: busy
                                      ? null
                                      : () => run(() => ask(remote: true)),
                                  child: const Text('Ask Ollama'),
                                ),
                            ],
                          ),
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Text(
                            'Try “Open YouTube”, “alarm 07:30” or “timer 5 minutes”. For screen analysis, tap the paperclip and select a screenshot.',
                          ),
                        ),
                        if (chat.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Text(
                              loaded == null
                                  ? 'Try “check battery temperature” with Plan task. Device checks work offline without a model. For chat, load a trusted GGUF in Models.'
                                  : 'Try “phone checkup” with Plan task. For screenshots, images, video, audio or PDF, pair a matching projector.',
                            ),
                          ),
                        if (draft.isNotEmpty) SelectableText(draft),
                        for (final entry in chat.reversed)
                          Card(
                            color: entry.startsWith('You\n')
                                ? colors.secondaryContainer
                                : colors.surfaceContainerHigh,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: SelectableText(entry),
                            ),
                          ),
                      ],
                      if (tab == 1) ...[
                        const Text(
                          'Model library',
                          style: TextStyle(fontSize: 24),
                        ),
                        const Text(
                          'Choose a quantized GGUF under 2 GB. Only one model runs at a time. Reload after pairing.',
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
                                  Wrap(
                                    children: [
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
                                  () =>
                                      execute(diagnosticPlan('phone checkup')),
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
                          'Changes are included with local questions and saved with history. Up to 40 exchanges and 200 task events stay in app storage.',
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => run(() async {
                                  if (await confirm(
                                    'Permanently erase chat, task history and preferences?',
                                  )) {
                                    chat.clear();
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
