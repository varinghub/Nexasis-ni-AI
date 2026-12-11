import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_ni_ai/controllers/chat_controller.dart';
import 'package:nexasis_ni_ai/services/attachment_service.dart';
import 'package:nexasis_ni_ai/services/model_service.dart';
import 'package:nexasis_ni_ai/services/ollama_service.dart';
import 'package:nexasis_ni_ai/services/platform_service.dart';
import 'package:nexasis_ni_ai/services/repositories.dart';
import 'package:nexasis_ni_ai/ui/widgets/input_panel.dart';
import 'package:nexasis_ni_ai/ui/widgets/output_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'com.localaiassistant.local_ai_assistant/platform',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;
  late ChatController controller;
  late List<MethodCall> calls;
  late Map<String, Object> picked;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('nexasis-fixes-');
    calls = [];
    picked = {
      'path': '${directory.path}/server.conf',
      'name': 'server.conf',
      'mimeType': 'application/octet-stream',
      'sizeBytes': 20,
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getStoragePath' => directory.path,
        'pickDocument' || 'pickGalleryImage' => picked,
        'extractAttachmentText' => {
          'text': 'AH00526: Syntax error',
          'pagesProcessed': 1,
        },
        'extractDocumentText' => 'Quarterly budget: 40',
        'generateLocal' => 'Check apachectl configtest.',
        _ => null,
      };
    });
    final platform = PlatformService();
    final ollama = OllamaService();
    controller = ChatController(
      platform: platform,
      settingsRepository: SettingsRepository(platform),
      historyRepository: HistoryRepository(platform),
      attachmentService: AttachmentService(platform),
      ollamaService: ollama,
      modelService: ModelService(ollama),
    );
  });
  tearDown(() {
    controller.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    directory.deleteSync(recursive: true);
  });
  testWidgets('Enter adds a newline instead of sending', (tester) async {
    final editor = TextEditingController();
    addTearDown(editor.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InputPanel(
            controller: controller,
            textController: editor,
            onChooseAttachment: () {},
          ),
        ),
      ),
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.keyboardType, TextInputType.multiline);
    expect(field.textInputAction, TextInputAction.newline);
    expect(field.onSubmitted, isNull);
    await tester.enterText(find.byType(TextField), 'line one\nline two');
    expect(editor.text, 'line one\nline two');
    expect(calls.where((c) => c.method == 'generateLocal'), isEmpty);
  });
  testWidgets('Top copy includes every question and response', (tester) async {
    String? clipboard;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await tester.runAsync(() async {
      await controller.send('First question');
      await controller.send('Second question');
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OutputPanel(controller: controller)),
      ),
    );
    await tester.tap(find.byTooltip('Copy full conversation'));
    await tester.pump();
    expect(clipboard, contains('You:\nFirst question'));
    expect(clipboard, contains('You:\nSecond question'));
    expect('Assistant:'.allMatches(clipboard!), hasLength(2));
    expect(find.text('Full conversation copied'), findsOneWidget);
  });
  test(
    'Code file reaches local prompt and retains attachment metadata',
    () async {
      File(
        picked['path']! as String,
      ).writeAsStringSync('Header always set X-Content-Type-Options nosniff');
      await controller.chooseAttachment('document');
      await controller.send('Review this Apache config');
      final request =
          calls.lastWhere((c) => c.method == 'generateLocal').arguments as Map;
      expect(
        (request['messages'] as List).last['content'],
        contains('Header always set'),
      );
      expect(
        controller.sessions.single.messages.first.attachmentName,
        'server.conf',
      );
      expect(controller.attachment, isNull);
      await controller.send('What should I change?');
      final followup =
          calls.lastWhere((c) => c.method == 'generateLocal').arguments as Map;
      expect(
        (followup['messages'] as List).map((m) => m['content']).join(' '),
        contains('Header always set'),
      );
      expect(
        controller.currentSession!.messages.first.toJson()['contextContent'],
        contains('Header always set'),
      );
    },
  );
  test('Image OCR text reaches model and identifies OCR limitations', () async {
    picked = {...picked, 'name': 'error.png', 'mimeType': 'image/png'};
    await controller.chooseAttachment('gallery');
    await controller.send('Explain this error');
    final request =
        calls.lastWhere((c) => c.method == 'generateLocal').arguments as Map;
    final content = (request['messages'] as List).last['content'] as String;
    expect(content, contains('AH00526'));
    expect(content, contains('only extracted text is available'));
    expect(
      controller.sessions.single.messages.first.attachmentName,
      'error.png',
    );
  });
  test(
    'Photo description and restored Retry send the image rather than OCR',
    () async {
      picked = {...picked, 'name': 'photo.jpg', 'mimeType': 'image/jpeg'};
      await controller.chooseAttachment('gallery');
      await controller.send('Is photo ko describe karo');
      await controller.initialize();
      controller.selectSession(controller.sessions.single);
      await controller.retry();
      final requests = calls.where((call) => call.method == 'generateLocal');
      expect(requests, hasLength(2));
      for (final call in requests) {
        final arguments = call.arguments as Map;
        expect(arguments['mediaPath'], picked['path']);
        expect(arguments['mediaKind'], 'image');
        expect(
          (arguments['messages'] as List).last['content'],
          'Is photo ko describe karo',
        );
      }
      expect(
        calls.where((call) => call.method == 'extractAttachmentText'),
        isEmpty,
      );
      expect(
        controller.sessions.single.messages.where((m) => m.role == 'user'),
        hasLength(1),
      );
    },
  );

  test(
    'Audio and video use the native media path with an empty composer',
    () async {
      for (final entry in {'clip.m4a': 'audio', 'clip.mp4': 'video'}.entries) {
        picked = {
          ...picked,
          'name': entry.key,
          'mimeType': 'application/octet-stream',
        };
        await controller.chooseAttachment('document');
        await controller.send('');
        final arguments =
            calls.lastWhere((c) => c.method == 'generateLocal').arguments
                as Map;
        expect(arguments['mediaKind'], entry.value);
        expect(arguments['mediaPath'], picked['path']);
        expect(
          (arguments['messages'] as List).last['content'],
          contains(entry.value),
        );
      }
    },
  );

  test('Office files use offline document extraction', () async {
    picked = {...picked, 'name': 'budget.xlsx'};
    await controller.chooseAttachment('document');
    await controller.send('Summarize this spreadsheet');
    final extract = calls.singleWhere((c) => c.method == 'extractDocumentText');
    expect((extract.arguments as Map)['format'], 'xlsx');
    final arguments =
        calls.lastWhere((c) => c.method == 'generateLocal').arguments as Map;
    expect(arguments['mediaKind'], isNull);
    expect(
      (arguments['messages'] as List).last['content'],
      contains('Quarterly budget: 40'),
    );
  });
  test(
    'Pending image request is durable before OCR or generation completes',
    () async {
      picked = {...picked, 'name': 'error.png', 'mimeType': 'image/png'};
      await controller.chooseAttachment('gallery');
      final extraction = Completer<Map<String, dynamic>>();
      final reachedOcr = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getStoragePath') return directory.path;
        if (call.method == 'extractAttachmentText') {
          reachedOcr.complete();
          return extraction.future;
        }
        if (call.method == 'generateLocal') return 'An answer';
        return null;
      });
      final pending = controller.send('Review image error');
      await reachedOcr.future;
      final journal = jsonDecode(
        await File('${directory.path}/pending_request.json').readAsString(),
      ) as Map;
      expect(journal['question'], 'Review image error');
      expect(journal['attachmentName'], 'error.png');
      expect(journal['attachmentKind'], 'image');
      expect(journal['attachmentPath'], picked['path']);
      extraction.complete({'text': 'AH00526', 'pagesProcessed': 1});
      await pending;
      expect(
        jsonDecode(
          await File('${directory.path}/pending_request.json').readAsString(),
        ),
        isEmpty,
      );
    },
  );

  test('Interrupted image request is recovered once and last model state is queried', () async {
    final platform = PlatformService();
    addTearDown(platform.dispose);
    await HistoryRepository(platform).savePending({
      'requestId': 'interrupted-image-1',
      'question': 'Review the error',
      'response': 'Partial explanation',
      'attachmentName': 'screen.png',
      'contextContent': 'Review the error: AH00526',
    });
    await controller.initialize();
    expect(
      controller.sessions.single.messages.first.content,
      'Review the error',
    );
    expect(
      controller.sessions.single.messages.first.attachmentName,
      'screen.png',
    );
    expect(controller.currentSession, isNull);
    expect(controller.answer, isEmpty);
    expect(
      controller.sessions.single.messages.last.content,
      allOf(contains('Partial explanation'), contains('incomplete')),
    );
    expect(calls.any((call) => call.method == 'restoreLocalModel'), isTrue);
    await controller.initialize();
    expect(controller.sessions.single.messages, hasLength(2));
  });

  test('Corrupt primary history recovers the last valid backup', () async {
    await controller.send('First persisted question');
    await controller.send('Second persisted question');
    await File('${directory.path}/chat_history.json')
        .writeAsString('{broken', flush: true);
    final platform = PlatformService();
    addTearDown(platform.dispose);
    final recovered = await HistoryRepository(platform).load();
    expect(recovered.single.messages.first.content, 'First persisted question');
    expect(recovered.single.messages, hasLength(2));
  });
  test('Startup opens blank chat while History remains available', () async {
    await controller.send('Saved question');
    await controller.initialize();
    expect(controller.currentSession, isNull);
    expect(controller.answer, isEmpty);
    expect(controller.sessions, hasLength(1));
    controller.selectSession(controller.sessions.single);
    expect(controller.answer, isNotEmpty);
  });
  test(
    'Schema-invalid history recovers without replacing valid backup',
    () async {
      await controller.send('Saved question');
      await controller.send('Second question');
      final primary = File('${directory.path}/chat_history.json');
      final backup = File('${primary.path}.bak');
      final good = await backup.readAsString();
      await primary.writeAsString('[42]');
      final platform = PlatformService();
      addTearDown(platform.dispose);
      final repository = HistoryRepository(platform);
      final recovered = await repository.load();
      expect(recovered.single.messages.first.content, 'Saved question');
      await repository.save(recovered);
      expect(await backup.readAsString(), good);
      expect(
        directory.listSync().where((f) => f.path.contains('.unreadable-')),
        hasLength(1),
      );
    },
  );
  test('Unreadable history blocks overwrites and generation', () async {
    final primary = File('${directory.path}/chat_history.json');
    await primary.writeAsString('[42]');
    await controller.initialize();
    await controller.send('New question');
    expect(calls.where((c) => c.method == 'generateLocal'), isEmpty);
    expect(await primary.readAsString(), '[42]');
    final platform = PlatformService();
    addTearDown(platform.dispose);
    await expectLater(
      HistoryRepository(platform).save([]),
      throwsA(isA<FileSystemException>()),
    );
    expect(await primary.readAsString(), '[42]');
  });
  test('Clear stops dictation and rejects delayed voice results', () async {
    await controller.toggleListening('Old prompt');
    await controller.clearInput();
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('speechPartial', 'old words'),
      ),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.speechText, isEmpty);
    expect(controller.draftText, isEmpty);
    expect(controller.isListening, isFalse);
    expect(calls.any((c) => c.method == 'stopListening'), isTrue);
  });
  test('Closing idle host preserves saved sessions and clears view', () async {
    await controller.send('Keep this chat');
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('hostClosed'),
      ),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.currentSession, isNull);
    expect(controller.sessions.single.messages.first.content, 'Keep this chat');
  });
  test(
    'Host close during generation keeps request; Send clears input immediately',
    () async {
      final pending = Completer<String>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getStoragePath') return directory.path;
        if (call.method == 'generateLocal') return pending.future;
        return null;
      });
      final revision = controller.draftRevision;
      final sending = controller.send('Continue in background');
      expect(controller.draftRevision, greaterThan(revision));
      expect(controller.draftText, isEmpty);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('hostClosed'),
        ),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.isBusy, isTrue);
      expect(controller.pendingQuestion, 'Continue in background');
      pending.complete('Finished');
      await sending;
      expect(controller.answer, 'Finished');
    },
  );

  test('Image Retry reuses extracted text and original context without the bad answer', () async {
    picked = {...picked, 'name': 'error.png', 'mimeType': 'image/png'};
    await controller.chooseAttachment('gallery');
    await controller.send('Review image error');
    final first =
        calls.lastWhere((call) => call.method == 'generateLocal').arguments
            as Map;
    final before = calls
        .where((call) => call.method == 'extractAttachmentText')
        .length;
    await controller.retry();
    final second =
        calls.lastWhere((call) => call.method == 'generateLocal').arguments
            as Map;
    expect(second['messages'], first['messages']);
    expect(
      calls.where((call) => call.method == 'extractAttachmentText').length,
      before,
    );
    expect((second['messages'] as List).last['content'], contains('AH00526'));
    expect(controller.currentSession!.messages.map((message) => message.role), [
      'user',
      'assistant',
      'assistant',
    ]);
    expect(
      controller.currentSession!.messages
          .lastWhere((m) => m.role == 'user')
          .attachmentName,
      'error.png',
    );
  });
  test(
    'Retry after history restore retains image text without the image file',
    () async {
      picked = {...picked, 'name': 'error.png', 'mimeType': 'image/png'};
      await controller.chooseAttachment('gallery');
      await controller.send('Review image error');
      final first =
          calls.lastWhere((call) => call.method == 'generateLocal').arguments
              as Map;
      await controller.initialize();
      controller.selectSession(controller.sessions.first);
      final before = calls
          .where((call) => call.method == 'extractAttachmentText')
          .length;
      await controller.retry();
      final second =
          calls.lastWhere((call) => call.method == 'generateLocal').arguments
              as Map;
      expect(second['messages'], first['messages']);
      expect(
        controller.currentSession!.messages.where((m) => m.role == 'user'),
        hasLength(1),
      );
      expect(
        calls.where((call) => call.method == 'extractAttachmentText').length,
        before,
      );
    },
  );

  test('Local prompt distinguishes Hindi, Hinglish and English', () async {
    const prompts = {
      'Answer in Hindi': 'Hindi using Devanagari script',
      'Answer in Hinglish': 'Hinglish/Roman Hindi using Roman script',
      'Answer in English': 'Reply only in English',
    };
    for (final entry in prompts.entries) {
      await controller.send(entry.key);
      final call = calls.lastWhere((call) => call.method == 'generateLocal');
      final messages = (call.arguments as Map)['messages'] as List;
      expect(messages.first['content'], contains(entry.value));
    }
  });

  test('Response metadata survives reopening History', () async {
    final generation = Completer<String>();
    final requestId = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getStoragePath') return directory.path;
      if (call.method == 'generateLocal') {
        requestId.complete((call.arguments as Map)['requestId'] as String);
        return generation.future;
      }
      return null;
    });
    final sending = controller.send('Show the response metadata');
    final id = await requestId.future;
    // ignore: deprecated_member_use
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('localGenerationProgress', {
          'requestId': id,
          'model': 'test-model.gguf',
          'tokens': 7,
          'phase': 'complete',
        }),
      ),
      (_) {},
    );
    generation.complete('Local answer');
    await sending;
    await controller.initialize();
    final response = controller.sessions.single.messages.last;
    expect(response.responseModel, 'test-model.gguf');
    expect(response.responseTokens, 7);
    expect(response.responseMilliseconds, greaterThanOrEqualTo(0));
    expect(response.responseMetadata, contains('test-model.gguf'));
  });
  test(
    'Background lease covers OCR and ends after response is saved',
    () async {
      picked = {...picked, 'name': 'error.png', 'mimeType': 'image/png'};
      await controller.chooseAttachment('gallery');
      await controller.send('Review image error');
      final names = calls.map((call) => call.method).toList();
      expect(
        names.indexOf('beginBackgroundTask'),
        lessThan(names.indexOf('extractAttachmentText')),
      );
      expect(
        names.indexOf('endBackgroundTask'),
        greaterThan(names.indexOf('generateLocal')),
      );
      expect(controller.sessions, isNotEmpty);
    },
  );
  test('Foreground start failure avoids OCR/inference and cleans up', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'beginBackgroundTask') {
        throw PlatformException(
          code: 'BACKGROUND_START_FAILED',
          message: 'Open the app',
        );
      }
      if (call.method == 'getStoragePath') return directory.path;
      return null;
    });
    await controller.send('A question');
    expect(controller.failure!.message, contains('Open the app'));
    expect(calls.any((call) => call.method == 'generateLocal'), isFalse);
    expect(calls.any((call) => call.method == 'endBackgroundTask'), isTrue);
    expect(controller.isBusy, isFalse);
  });
}
