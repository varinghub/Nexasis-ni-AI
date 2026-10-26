import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_ni_ai/controllers/chat_controller.dart';
import 'package:nexasis_ni_ai/models/app_models.dart';
import 'package:nexasis_ni_ai/services/attachment_service.dart';
import 'package:nexasis_ni_ai/services/model_service.dart';
import 'package:nexasis_ni_ai/services/ollama_service.dart';
import 'package:nexasis_ni_ai/services/platform_service.dart';
import 'package:nexasis_ni_ai/services/repositories.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'com.localaiassistant.local_ai_assistant/platform',
  );
  const codec = StandardMethodCodec();
  test('Native streaming survives pending request; notification Cancel ignores stale IDs', () async {
    final directory = Directory.systemTemp.createTempSync('nexasis-stream-');
    final result = Completer<String>();
    final reachedGeneration = Completer<String>();
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'getStoragePath') return directory.path;
      if (call.method == 'generateLocal') {
        reachedGeneration.complete(
          (call.arguments as Map)['requestId'] as String,
        );
        return result.future;
      }
      return null;
    });
    final platform = PlatformService();
    final ollama = OllamaService();
    final controller = ChatController(
      platform: platform,
      settingsRepository: SettingsRepository(platform),
      historyRepository: HistoryRepository(platform),
      attachmentService: AttachmentService(platform),
      ollamaService: ollama,
      modelService: ModelService(ollama),
    );
    addTearDown(() {
      controller.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      directory.deleteSync(recursive: true);
    });
    Future<void> emit(String method, dynamic data) async {
      // Simulate the Android-to-Dart channel, with real async I/O for recovery journals.
      // ignore: deprecated_member_use
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(MethodCall(method, data)),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);
    }

    final pending = controller.send('Hello');
    final id = await reachedGeneration.future;
    await emit('localGenerationProgress', {
      'requestId': 'old',
      'text': 'Wrong answer',
      'tokens': 3,
      'phase': 'generating',
    });
    expect(controller.answer, isEmpty);
    await emit('localGenerationProgress', {
      'requestId': id,
      'text': 'Partial reply',
      'tokens': 3,
      'phase': 'generating',
    });
    expect(controller.isBusy, isTrue);
    expect(controller.answer, 'Partial reply');
    expect(controller.generationTokens, 3);
    expect(controller.responseRevision, 0);
    await emit('backgroundCancel', 'old');
    expect(controller.isBusy, isTrue);
    await emit('backgroundCancel', id);
    expect(controller.state, AssistantState.cancelled);
    await emit('localGenerationProgress', {
      'requestId': id,
      'text': 'Late reply',
      'tokens': 4,
    });
    expect(controller.answer, 'Partial reply');
    result.complete('Late final reply');
    await pending;
    expect(controller.sessions, isEmpty);
    expect(calls.any((c) => c.method == 'cancelLocalGeneration'), isTrue);
    expect(calls.any((c) => c.method == 'endBackgroundTask'), isTrue);
  });
}
