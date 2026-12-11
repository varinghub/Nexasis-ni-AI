import 'package:flutter/material.dart';

import '../../controllers/chat_controller.dart';
import '../../models/app_models.dart';
import '../widgets/input_panel.dart';
import '../widgets/output_panel.dart';
import '../widgets/status_banner.dart';
import 'history_screen.dart';
import 'model_library_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.controller});

  final ChatController controller;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _inputController = TextEditingController();
  int _seenSpeechRevision = 0;
  int _seenResponseRevision = 0;
  int _seenDraftRevision = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncControllerInput);
  }

  void _syncControllerInput() {
    if (widget.controller.responseRevision != _seenResponseRevision) {
      _seenResponseRevision = widget.controller.responseRevision;
      _inputController.clear();
    }
    if (widget.controller.speechRevision != _seenSpeechRevision) {
      _seenSpeechRevision = widget.controller.speechRevision;
      _inputController.value = TextEditingValue(
        text: widget.controller.speechText,
        selection: TextSelection.collapsed(
          offset: widget.controller.speechText.length,
        ),
      );
    }
    if (widget.controller.draftRevision != _seenDraftRevision) {
      _seenDraftRevision = widget.controller.draftRevision;
      _inputController.value = TextEditingValue(
        text: widget.controller.draftText,
        selection: TextSelection.collapsed(
          offset: widget.controller.draftText.length,
        ),
      );
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncControllerInput);
    _inputController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      return Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          titleSpacing: 16,
          title: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.smart_toy_rounded,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  controller.settings.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'New Chat',
              onPressed: controller.isBusy
                  ? null
                  : () {
                      controller.newChat();
                      _inputController.clear();
                    },
              icon: const Icon(Icons.add_comment_outlined),
            ),
            IconButton(
              tooltip: 'Chat History',
              onPressed: controller.isBusy
                  ? null
                  : () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => HistoryScreen(controller: controller),
                        ),
                      );
                      _inputController.clear();
                    },
              icon: const Icon(Icons.history_rounded),
            ),
            IconButton(
              tooltip: 'Local Model Library',
              onPressed: controller.isBusy
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            ModelLibraryScreen(controller: controller),
                      ),
                    ),
              icon: const Icon(Icons.tune_rounded),
            ),
          ],
        ),
        body: SafeArea(
          child: !controller.initialized
              ? const Center(child: CircularProgressIndicator())
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Column(
                    children: [
                      if (controller.isBusy ||
                          controller.modelOperationBusy ||
                          controller.failure != null)
                        StatusBanner(
                          state: controller.modelOperationBusy
                              ? AssistantState.thinking
                              : controller.state,
                          failure: controller.failure,
                          progress: controller.modelOperationBusy
                              ? 'Preparing local model…'
                              : controller.isBusy
                              ? controller.generationStatus
                              : null,
                        ),
                      if (controller.failure != null) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            spacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: controller.isBusy
                                    ? null
                                    : controller.retry,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('Retry current model'),
                              ),
                              if (controller.failure!.type ==
                                      FailureType.contextWindowExceeded ||
                                  controller.failure!.type ==
                                      FailureType.modelDoesNotSupportImages ||
                                  controller.failure!.type ==
                                      FailureType.ollamaServerError ||
                                  controller.failure!.type ==
                                      FailureType.malformedOllamaResponse)
                                OutlinedButton.icon(
                                  onPressed: controller.isBusy
                                      ? null
                                      : controller.retryWithAlternative,
                                  icon: const Icon(Icons.swap_horiz_rounded),
                                  label: const Text(
                                    'Try another compatible model',
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Expanded(child: OutputPanel(controller: controller)),
                      const SizedBox(height: 8),
                      InputPanel(
                        controller: controller,
                        textController: _inputController,
                        onChooseAttachment: () =>
                            _showAttachmentOptions(context),
                      ),
                    ],
                  ),
                ),
        ),
      );
    },
  );

  Future<void> _showAttachmentOptions(BuildContext context) async {
    final source = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Attach for offline analysis'),
              subtitle: Text(
                'Photos and video need a vision model. Audio needs a model with audio support.',
              ),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Browse documents, audio or video'),
              onTap: () => Navigator.pop(context, 'document'),
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('Screenshot or image'),
              onTap: () => Navigator.pop(context, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Camera'),
              onTap: () => Navigator.pop(context, 'camera'),
            ),
          ],
        ),
      ),
    );
    if (source != null) await widget.controller.chooseAttachment(source);
  }

  // Kept for the future contextual-handoff setting; not shown in the compact UI.
  // ignore: unused_element
  Future<void> _showHandoffDialog(BuildContext context) async {
    final editor = TextEditingController(
      text: widget.controller.buildHandoffPrompt(),
    );
    final prompt = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Continue in a new chat'),
        content: SizedBox(
          width: 720,
          child: TextField(
            controller: editor,
            minLines: 12,
            maxLines: 18,
            decoration: const InputDecoration(
              helperText: 'Review and edit the handoff before continuing. It will not be sent automatically.',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, editor.text),
            icon: const Icon(Icons.add_comment_outlined),
            label: const Text('Create New Chat'),
          ),
        ],
      ),
    );
    editor.dispose();
    if (prompt != null && prompt.trim().isNotEmpty) {
      widget.controller.continueInNewChat(prompt);
    }
  }

  // ignore: unused_element
  Future<void> _confirmClearAiContext(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear AI context?'),
        content: const Text(
          'Saved messages will remain visible in history, but the local model will not receive them with the next request.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear Context'),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.controller.clearCurrentAiContext();
  }
}
