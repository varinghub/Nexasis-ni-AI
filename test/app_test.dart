import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_ni_ai/config/app_config.dart';
import 'package:nexasis_ni_ai/controllers/chat_controller.dart';
import 'package:nexasis_ni_ai/models/app_models.dart';
import 'package:nexasis_ni_ai/services/visual_answer_parser.dart';
import 'package:nexasis_ni_ai/services/model_service.dart';
import 'package:nexasis_ni_ai/services/ollama_service.dart';
import 'package:nexasis_ni_ai/ui/widgets/markdown_renderer.dart';
import 'package:nexasis_ni_ai/ui/widgets/output_panel.dart';

void main() {
  group('Ollama address validation', () {
    test('normalizes the default chat endpoint to a base URL', () {
      expect(
        AppConfig.normalizeOllamaAddress('http://192.168.137.1:11434/api/chat'),
        'http://192.168.137.1:11434',
      );
    });

    test('rejects public cleartext hosts', () {
      expect(
        () => AppConfig.normalizeOllamaAddress('http://8.8.8.8:11434'),
        throwsFormatException,
      );
    });
  });

  group('Visual answer parsing', () {
    const parser = VisualAnswerParser();

    test('keeps written answer and parses structured visual JSON', () {
      final result = parser.parse('''
# Explanation
Written answer.
```visual
{"type":"flowchart","title":"Request flow","items":[{"label":"Phone","detail":"Send"},{"label":"Ollama","detail":"Answer"}]}
```
''');
      expect(result.markdown, contains('Written answer'));
      expect(result.markdown, isNot(contains('```visual')));
      expect(result.visuals.single.kind, VisualKind.flowchart);
    });

    test('infers cards from numbered steps when requested', () {
      final result = parser.parse(
        '1. Prepare: Install tools\n2. Run: Execute command\n3. Verify: Check result',
        question: 'Explain this process visually step by step',
      );
      expect(result.visuals.single.kind, VisualKind.steps);
      expect(result.visuals.single.items, hasLength(3));
    });

    test('removes unsolicited visual-schema JSON from an email answer', () {
      final result = parser.parse('''
Dear Manager,

Please approve my work-from-home request.

```json
{"type":"flowchart","title":"WFH workflow","items":[{"label":"Request","detail":"Send email"},{"label":"Approval","detail":"Await manager"}]}
```
''', question: 'Write a professional WFH email');
      expect(result.markdown, contains('Dear Manager'));
      expect(result.markdown, isNot(contains('WFH workflow')));
      expect(result.visuals, isEmpty);
    });

    test('accepts visual-schema JSON fence after an explicit request', () {
      final result = parser.parse('''
Explanation.
```json
{"type":"flowchart","title":"Request flow","items":[{"label":"Phone","detail":"Send"},{"label":"Ollama","detail":"Answer"}]}
```
''', question: 'Show this as a flowchart');
      expect(result.markdown, 'Explanation.');
      expect(result.visuals.single.kind, VisualKind.flowchart);
    });

    test('preserves ordinary JSON code blocks', () {
      final result = parser.parse('''
```json
{"name":"Nexasis AI","temperature":0.3}
```
''', question: 'Provide this configuration as JSON');
      expect(result.markdown, contains('temperature'));
      expect(result.visuals, isEmpty);
    });
  });

  group('Chat titles', () {
    test('does not keep a generic greeting as the title', () {
      expect(ChatController.titleFromQuestion('Hello'), 'New Chat');
    });

    test('uses a meaningful technical question', () {
      expect(
        ChatController.titleFromQuestion('Install NGINX using Ansible'),
        'Install NGINX using Ansible',
      );
    });
  });

  group('Conversation performance settings', () {
    test('loads older sessions with a backward-compatible context marker', () {
      final session = ChatSession.fromJson({
        'id': 'legacy-chat',
        'title': 'Legacy chat',
        'updatedAt': '2026-09-12T10:00:00.000',
        'messages': <Map<String, dynamic>>[],
      });
      expect(session.contextStartIndex, 0);
      expect(session.healthWarningDismissed, isFalse);
    });

    test('persists the selected context mode', () {
      final defaults = AppSettings(
        displayName: 'Local AI Assistant',
        baseUrl: 'http://192.168.137.1:11434',
      );
      final restored = AppSettings.fromJson({
        ...defaults.toJson(),
        'contextMode': 'detailed',
        'customContextExchanges': 17,
      }, defaults);
      expect(restored.contextMode, ContextMode.detailed);
      expect(restored.customContextExchanges, 17);
    });
  });

  group('Intelligent model selection', () {
    test(
      'ranks successful smaller vision model above a larger failed model',
      () {
        final models = [
          const OllamaModel(
            name: 'qwen3.8:27b',
            visionCapability: ModelVisionCapability.yes,
            parameterSize: '27B',
          ),
          const OllamaModel(
            name: 'minicpm-v',
            visionCapability: ModelVisionCapability.yes,
            parameterSize: '8B',
          ),
        ];
        final ranked = ModelService.rankVisionModels(
          models,
          failed: {'qwen3.8:27b'},
          successful: {'minicpm-v'},
        );
        expect(ranked.first.name, 'minicpm-v');
      },
    );

    test('does not rank text-only models as vision candidates', () {
      final ranked = ModelService.rankVisionModels([
        const OllamaModel(
          name: 'qwen3.5:4b',
          visionCapability: ModelVisionCapability.no,
          parameterSize: '4B',
        ),
        const OllamaModel(
          name: 'minicpm-v',
          visionCapability: ModelVisionCapability.yes,
          parameterSize: '8B',
        ),
      ]);
      expect(ranked.map((model) => model.name), ['minicpm-v']);
    });

    test('preferred Auto candidate is deterministic', () {
      final ranked = ModelService.rankVisionModels([
        const OllamaModel(
          name: 'minicpm-v',
          visionCapability: ModelVisionCapability.yes,
          parameterSize: '8B',
        ),
        const OllamaModel(
          name: 'llava',
          visionCapability: ModelVisionCapability.yes,
          parameterSize: '7B',
        ),
      ], preferred: 'minicpm-v');
      expect(ranked.first.name, 'minicpm-v');
    });
  });

  group('Ollama failure handling', () {
    test('recognises context-window overflow', () {
      expect(
        OllamaFailureClassifier.isContextOverflow(
          'prompt exceeds the model context window',
        ),
        isTrue,
      );
    });

    test('recognises unsupported image input', () {
      expect(
        OllamaFailureClassifier.isImageUnsupported(
          'model does not support images',
        ),
        isTrue,
      );
    });
  });

  group('Settings migration', () {
    test('serializes context values using Ollama wire values', () {
      const settings = AppSettings(
        displayName: 'Nexasis AI',
        baseUrl: 'http://192.168.137.1:11434',
        ollamaContextWindow: OllamaContextWindow.ctx8192,
      );
      expect(settings.toJson()['ollamaContextWindow'], '8192');
    });
    test('migrates v1.1.1 settings to Auto while preserving manual models', () {
      const defaults = AppSettings(
        displayName: 'Nexasis AI',
        baseUrl: 'http://192.168.137.1:11434',
      );
      final restored = AppSettings.fromJson({
        'displayName': 'Nexasis AI',
        'baseUrl': 'http://192.168.137.1:11434',
        'selectedTextModel': 'qwen3.5:4b',
        'selectedVisionModel': 'minicpm-v',
        'numPredict': 2000,
        'contextMode': 'balanced',
      }, defaults);
      expect(restored.modelSelectionMode, ModelSelectionMode.auto);
      expect(restored.selectedTextModel, 'qwen3.5:4b');
      expect(restored.selectedVisionModel, 'minicpm-v');
      expect(restored.ollamaContextWindow, OllamaContextWindow.auto);
    });
  });

  testWidgets('Markdown renderer exposes code language and copy action', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownRenderer(
            markdown: '# Example\n\n```yaml\n- hosts: all\n```',
          ),
        ),
      ),
    );
    expect(find.text('Example'), findsOneWidget);
    expect(find.text('yaml'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
  });

  testWidgets('Conversation transcript renders every restored exchange', (
    tester,
  ) async {
    final now = DateTime(2026, 9, 12);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 700,
            child: ConversationTranscript(
              messages: [
                ChatMessage(
                  role: 'user',
                  content: 'First AWS question',
                  createdAt: now,
                ),
                ChatMessage(
                  role: 'assistant',
                  content: 'First AWS answer',
                  createdAt: now,
                ),
                ChatMessage(
                  role: 'user',
                  content: 'Second AWS question',
                  createdAt: now,
                ),
                ChatMessage(
                  role: 'assistant',
                  content: 'Second AWS answer',
                  createdAt: now,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('First AWS question'), findsOneWidget);
    expect(find.text('First AWS answer'), findsOneWidget);
    expect(find.text('Second AWS question'), findsOneWidget);
    expect(find.text('Second AWS answer'), findsOneWidget);
    expect(find.text('Assistant · Response 1'), findsOneWidget);
    expect(find.text('Assistant · Response 2'), findsOneWidget);
  });
}
