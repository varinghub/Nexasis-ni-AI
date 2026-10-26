import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../controllers/chat_controller.dart';

class ModelLibraryScreen extends StatefulWidget {
  const ModelLibraryScreen({super.key, required this.controller});
  final ChatController controller;
  @override
  State<ModelLibraryScreen> createState() => _ModelLibraryScreenState();
}

class _ModelLibraryScreenState extends State<ModelLibraryScreen> {
  String? error;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      await widget.controller.refreshLocalModels();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is PlatformException
              ? e.message ?? e.code
              : e.toString(),
        );
      }
    }
  }

  Future<void> _action(String action, [String? name]) async {
    setState(() => error = null);
    try {
      await widget.controller.localModelAction(action, name);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is PlatformException
              ? e.message ?? e.code
              : e.toString(),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final busy = c.modelOperationBusy || c.isBusy;
      return Scaffold(
        appBar: AppBar(title: const Text('Local Model Library')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Import a GGUF, then tap Load. Text chat runs entirely on this phone. No Ollama, Internet or RAG.',
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 12),
            const Text(
              'Gemma 4 E4B: import gemma-4-E4B_q4_0-it.gguf (Google QAT, about 5.15 GB). Download the text model separately; mmproj and draft/MTP files are not needed for text chat.',
            ),
            const SizedBox(height: 12),
            const Text(
              'Text mode · Thinking off · Context: 2048 tokens · Reply: up to 256 tokens. Models stay in app-private storage. Reload a model after a fresh launch. Offline voice/TTS requires installed device language data.',
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: busy ? null : () => _action('import'),
              icon: const Icon(Icons.file_open),
              label: const Text('Import GGUF'),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  children: [
                    LinearProgressIndicator(),
                    SizedBox(height: 8),
                    Text('Processing model… large files can take time.'),
                  ],
                ),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (c.localModels.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('No models imported.'),
              ),
            for (final m in c.localModels)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m['name'] as String,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${((m['sizeBytes'] as num) / 1073741824).toStringAsFixed(2)} GB · ${m['loaded'] == true ? 'Loaded' : 'Stored'}',
                      ),
                      Wrap(
                        spacing: 12,
                        children: [
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => _action(
                                    m['loaded'] == true ? 'unload' : 'load',
                                    m['name'] as String,
                                  ),
                            child: Text(
                              m['loaded'] == true ? 'Unload' : 'Load',
                            ),
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text('Delete model?'),
                                        content: Text(m['name'] as String),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text('Cancel'),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: const Text('Delete'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (ok == true && mounted) {
                                      await _action(
                                        'delete',
                                        m['name'] as String,
                                      );
                                    }
                                  },
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
