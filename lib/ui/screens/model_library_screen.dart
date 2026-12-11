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
              'Import a GGUF, then tap Load. Text and supported media are processed on this phone.',
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 12),
            const Text(
              'For photos, audio or video, import a compatible multimodal GGUF. Tap Pair projector to select its matching mmproj GGUF, then load the model. The loaded card shows Vision and/or Audio capability.',
            ),
            const SizedBox(height: 12),
            const Text(
              'Vision supports photos and sampled video frames. Audio uses up to the first 20 seconds of a clip. Text chat works with a text-only GGUF.',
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
                      Text(
                        [
                          if (m['projector'] == true) 'Projector paired',
                          if (m['vision'] == true) 'Vision',
                          if (m['audio'] == true) 'Audio',
                          if (m['projector'] != true) 'Text chat',
                        ].join(' · '),
                      ),
                      Wrap(
                        spacing: 12,
                        children: [
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => _action('pair', m['name'] as String),
                            child: Text(
                              m['projector'] == true
                                  ? 'Replace projector'
                                  : 'Pair projector',
                            ),
                          ),
                          if (m['projector'] == true)
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () =>
                                        _action('unpair', m['name'] as String),
                              child: const Text('Remove projector'),
                            ),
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
