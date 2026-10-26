import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_ni_ai/services/platform_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'com.localaiassistant.local_ai_assistant/platform',
  );
  late PlatformService platform;
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    platform = PlatformService();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'listLocalModels' => [
              {'name': 'qwen.gguf', 'sizeBytes': 1234, 'loaded': true},
            ],
            'generateLocal' => 'Offline reply',
            'importLocalModel' || 'loadLocalModel' => {'name': 'qwen.gguf'},
            _ => null,
          };
        });
  });
  tearDown(() {
    platform.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  test('Model inventory and import accept native metadata', () async {
    await platform.importLocalModel();
    await platform.loadLocalModel('qwen.gguf');
    expect((await platform.listLocalModels()).single['loaded'], true);
  });
  test('Local generation forwards conversation and cancellation', () async {
    final messages = [
      {'role': 'user', 'content': 'Hello'},
    ];
    expect(await platform.generateLocal(messages, 0.7), 'Offline reply');
    expect((calls.last.arguments as Map)['messages'], messages);
    expect((calls.last.arguments as Map)['maxTokens'], 256);
    await platform.cancelLocalGeneration();
    expect(calls.last.method, 'cancelLocalGeneration');
  });
  test('Native memory error remains visible', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(
            code: 'LOCAL_MODEL_ERROR',
            message: 'Low memory',
          );
        });
    await expectLater(
      platform.loadLocalModel('large.gguf'),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.message,
          'message',
          'Low memory',
        ),
      ),
    );
  });
}
