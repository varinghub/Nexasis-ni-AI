import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../controllers/chat_controller.dart';
import '../../models/app_models.dart';
import '../../services/visual_answer_parser.dart';
import 'markdown_renderer.dart';
import 'visual_answer_renderer.dart';

String formatConversation(List<ChatMessage> messages) => messages
    .map((message) {
      final label = message.role == 'user'
          ? 'You'
          : message.role == 'assistant'
          ? 'Assistant'
          : message.role;
      final attachment = message.attachmentName == null
          ? ''
          : '\n[Attachment: ${message.attachmentName}]';
      return '$label:\n${message.content}$attachment';
    })
    .join('\n\n');

class OutputPanel extends StatefulWidget {
  const OutputPanel({super.key, required this.controller});

  final ChatController controller;

  @override
  State<OutputPanel> createState() => _OutputPanelState();
}

class _OutputPanelState extends State<OutputPanel> {
  final ScrollController _scrollController = ScrollController();
  static const double _minimumTextScale = 0.85;
  static const double _maximumTextScale = 2.0;
  int _seenResponseRevision = 0;
  int _seenGenerationRevision = 0;
  String _seenPendingQuestion = '';
  String? _seenSessionId;
  double _textScale = 1.0;
  double _scaleAtGestureStart = 1.0;
  double? _pinchStartDistance;
  final Map<int, Offset> _pointerPositions = <int, Offset>{};

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final hasAnswer = controller.answer.isNotEmpty;
    final messages = <ChatMessage>[
      ...?controller.currentSession?.messages,
      if (controller.pendingQuestion.isNotEmpty)
        ChatMessage(
          role: 'user',
          content: controller.pendingQuestion,
          createdAt: DateTime.now(),
        ),
      if (controller.isBusy && controller.answer.isNotEmpty)
        ChatMessage(
          role: 'assistant',
          content: controller.answer,
          createdAt: DateTime.now(),
          responseModel: controller.generationModel,
          responseMilliseconds: controller.generationSeconds * 1000,
          responseTokens: controller.generationTokens,
        ),
    ];
    final hasConversation = messages.isNotEmpty;

    _scheduleScroll(controller);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: Row(
              children: [
                const Icon(Icons.article_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        hasConversation
                            ? 'Conversation · ${messages.where((message) => message.role == 'assistant').length}'
                            : 'Answer',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                if (hasConversation)
                  Semantics(
                    button: true,
                    label:
                        'Answer text size ${(_textScale * 100).round()} percent. Tap to reset.',
                    child: Tooltip(
                      message: 'Pinch conversation to zoom · Tap to reset',
                      child: TextButton(
                        onPressed: _textScale == 1.0
                            ? null
                            : () => setState(() => _textScale = 1.0),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(46, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text('${(_textScale * 100).round()}%'),
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'Retry last question with its attachment text',
                  onPressed: controller.canRetry ? controller.retry : null,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: 'Copy full conversation',
                  onPressed: hasConversation
                      ? () async {
                          await Clipboard.setData(
                            ClipboardData(text: formatConversation(messages)),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Full conversation copied'),
                              ),
                            );
                          }
                        }
                      : null,
                  icon: const Icon(Icons.copy_all_outlined),
                ),
                IconButton(
                  tooltip: 'Share answer',
                  onPressed: hasAnswer ? controller.shareAnswer : null,
                  icon: const Icon(Icons.share_outlined),
                ),
                IconButton(
                  tooltip: controller.isSpeaking
                      ? 'Stop speaking'
                      : 'Read answer aloud',
                  onPressed: hasAnswer ? controller.toggleSpeaking : null,
                  color: controller.isSpeaking
                      ? Theme.of(context).colorScheme.primary
                      : null,
                  icon: Icon(
                    controller.isSpeaking
                        ? Icons.stop_circle_outlined
                        : Icons.volume_up_outlined,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: hasConversation
                ? Scrollbar(
                    controller: _scrollController,
                    thumbVisibility: true,
                    trackVisibility: true,
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: _handlePointerDown,
                      onPointerMove: _handlePointerMove,
                      onPointerUp: _handlePointerEnd,
                      onPointerCancel: _handlePointerEnd,
                      child: SelectionArea(
                        child: MediaQuery.withClampedTextScaling(
                          minScaleFactor:
                              MediaQuery.textScalerOf(context).scale(1) *
                              _textScale,
                          maxScaleFactor:
                              MediaQuery.textScalerOf(context).scale(1) *
                              _textScale,
                          child: ConversationTranscript(
                            controller: _scrollController,
                            physics: _pointerPositions.length >= 2
                                ? const NeverScrollableScrollPhysics()
                                : null,
                            padding: const EdgeInsets.fromLTRB(16, 16, 22, 24),
                            messages: messages,
                          ),
                        ),
                      ),
                    ),
                  )
                : _EmptyOutput(state: controller.state),
          ),
        ],
      ),
    );
  }

  void _scheduleScroll(ChatController controller) {
    final sessionId = controller.currentSession?.id;
    final sessionChanged = sessionId != _seenSessionId;
    final questionChanged =
        controller.pendingQuestion.isNotEmpty &&
        controller.pendingQuestion != _seenPendingQuestion;
    final responseAdded =
        controller.responseRevision != _seenResponseRevision ||
        controller.generationRevision != _seenGenerationRevision;
    _seenSessionId = sessionId;
    _seenResponseRevision = controller.responseRevision;
    _seenGenerationRevision = controller.generationRevision;
    _seenPendingQuestion = controller.pendingQuestion;
    if (!sessionChanged && !responseAdded && !questionChanged) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      if (sessionChanged && !responseAdded && !questionChanged) {
        _scrollController.jumpTo(0);
      } else {
        final distanceFromBottom =
            _scrollController.position.maxScrollExtent -
            _scrollController.offset;
        if (!questionChanged && distanceFromBottom > 96) return;
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _handlePointerDown(PointerDownEvent event) {
    _pointerPositions[event.pointer] = event.localPosition;
    if (_pointerPositions.length != 2) return;
    _scaleAtGestureStart = _textScale;
    _pinchStartDistance = _currentPointerDistance();
    setState(() {});
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_pointerPositions.containsKey(event.pointer)) return;
    _pointerPositions[event.pointer] = event.localPosition;
    final startDistance = _pinchStartDistance;
    if (_pointerPositions.length != 2 ||
        startDistance == null ||
        startDistance == 0) {
      return;
    }
    final nextScale =
        (_scaleAtGestureStart * (_currentPointerDistance() / startDistance))
            .clamp(_minimumTextScale, _maximumTextScale);
    if ((nextScale - _textScale).abs() < 0.01) return;
    setState(() => _textScale = nextScale);
  }

  void _handlePointerEnd(PointerEvent event) {
    final wasPinching = _pointerPositions.length >= 2;
    _pointerPositions.remove(event.pointer);
    if (_pointerPositions.length < 2) _pinchStartDistance = null;
    if (wasPinching) setState(() {});
  }

  double _currentPointerDistance() {
    final points = _pointerPositions.values.take(2).toList(growable: false);
    return (points[0] - points[1]).distance;
  }
}

class ConversationTranscript extends StatelessWidget {
  const ConversationTranscript({
    super.key,
    required this.messages,
    this.controller,
    this.physics,
    this.padding = EdgeInsets.zero,
  });

  final List<ChatMessage> messages;
  final ScrollController? controller;
  final ScrollPhysics? physics;
  final EdgeInsetsGeometry padding;
  static const VisualAnswerParser _visualParser = VisualAnswerParser();

  @override
  Widget build(BuildContext context) {
    var latestQuestion = '';
    var responseNumber = 0;
    final questions = <int, String>{};
    final responseNumbers = <int, int>{};
    for (var index = 0; index < messages.length; index++) {
      final message = messages[index];
      if (message.role == 'user') {
        latestQuestion = message.content;
      } else if (message.role == 'assistant') {
        responseNumber++;
        questions[index] = latestQuestion;
        responseNumbers[index] = responseNumber;
      }
    }
    return ListView.separated(
      controller: controller,
      physics: physics,
      padding: padding,
      itemCount: messages.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final message = messages[index];
        if (message.role == 'user') return _UserMessageCard(message: message);
        final document = _visualParser.parse(
          message.content,
          question: questions[index] ?? '',
        );
        return _AssistantMessageCard(
          exchangeNumber: responseNumbers[index] ?? 1,
          markdown: document.markdown,
          visuals: document.visuals,
          metadata: message.responseMetadata,
        );
      },
    );
  }
}

class _UserMessageCard extends StatelessWidget {
  const _UserMessageCard({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 680),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomLeft: Radius.circular(18),
            bottomRight: Radius.circular(5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.person_outline_rounded,
                  size: 17,
                  color: colors.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  'You',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            SelectableText(message.content),
            if (message.attachmentName != null) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.attach_file_rounded, size: 16),
                  const SizedBox(width: 4),
                  Flexible(child: Text(message.attachmentName!)),
                  if (message.pagesProcessed != null)
                    Text(' · ${message.pagesProcessed} pages'),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AssistantMessageCard extends StatelessWidget {
  const _AssistantMessageCard({
    required this.exchangeNumber,
    required this.markdown,
    required this.visuals,
    this.metadata,
  });

  final int exchangeNumber;
  final String markdown;
  final List<VisualSpec> visuals;
  final String? metadata;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          topRight: Radius.circular(18),
          bottomLeft: Radius.circular(5),
          bottomRight: Radius.circular(18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 17,
                color: colors.tertiary,
              ),
              const SizedBox(width: 6),
              Text(
                'Assistant · Response $exchangeNumber',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: colors.tertiary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Copy this response',
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: markdown));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Response copied')),
                    );
                  }
                },
                icon: const Icon(Icons.copy_rounded, size: 19),
              ),
            ],
          ),
          if (metadata != null && metadata!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                metadata!,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
          MarkdownRenderer(markdown: markdown),
          VisualAnswerRenderer(visuals: visuals),
        ],
      ),
    );
  }
}

class _EmptyOutput extends StatelessWidget {
  const _EmptyOutput({required this.state});

  final AssistantState state;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            state == AssistantState.thinking
                ? Icons.hourglass_top_rounded
                : Icons.chat_bubble_outline_rounded,
            size: 42,
            color: Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(height: 12),
          Text(
            state == AssistantState.thinking
                ? 'Waiting for the local model…'
                : 'The response will appear here.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}
