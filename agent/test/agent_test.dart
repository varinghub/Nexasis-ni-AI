import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_agent/main.dart';
import 'package:nexasis_agent/planner.dart';

void main() {
  test('planner preserves order and removes duplicates', () {
    expect(parsePlan('Storage, device,storage'), ['storage', 'device']);
  });
  test('reject the entire proposal if any step is unsupported', () {
    for (final text in ['wifi,delete', 'NONE', '', 'storage,', 'device;wifi']) {
      expect(() => parsePlan(text), throwsFormatException);
    }
  });

  test("offline diagnostics support English and Hinglish", () {
    expect(diagnosticPlan("check battery temperature of my mobile"), [
      "battery",
    ]);
    expect(diagnosticPlan("phone kitna garam hai"), ["thermal"]);
    expect(diagnosticPlan("RAM aur storage check karo"), ["ram", "storage"]);
    expect(diagnosticPlan("phone checkup"), [
      "battery",
      "thermal",
      "ram",
      "storage",
    ]);
    expect(diagnosticPlan("clear storage"), isEmpty);
  });
  test("clock and launcher intents are bounded", () {
    expect(deviceRequest("alarm 12 am")!.value, 0);
    expect(deviceRequest("alarm 7:30 pm")!.value, 1170);
    expect(deviceRequest("subah 6 baje alarm lagao")!.value, 360);
    expect(deviceRequest("5 minute ka timer lagao")!.value, 300);
    expect(deviceRequest("YouTube kholo")!.label, "youtube");
    expect(deviceRequest("mat kholo"), isNull);
    expect(() => deviceRequest("timer 24 hours"), throwsFormatException);
    expect(() => deviceRequest("alarm 23:61"), throwsFormatException);
  });
  testWidgets('approval applies to one action and denial is audited', (
    tester,
  ) async {
    const channel = MethodChannel('nexasis/agent');
    final calls = <String>[];
    String? state;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'listLocalModels') return [];
      if (call.method == 'read') return state;
      if (call.method == 'write') state = call.arguments as String;
      if (call.method == 'device') return 'Android test device';
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const Agent());
    await tester.pumpAndSettle();
    expect(calls, contains('restoreLocalModel'));
    expect(find.byTooltip('Voice input'), findsOneWidget);
    expect(find.byTooltip('Attach file'), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);
    expect(find.text('Ask Ollama'), findsNothing);
    Future<void> press(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await press('Tasks');
    await press(actions['device']!);
    expect(calls, isNot(contains('device')));
    await press('Cancel');
    expect(state, contains('cancelled'));
    expect(calls, isNot(contains('device')));
    await press(actions['device']!);
    await press('Allow once');
    expect(calls.where((m) => m == 'device'), hasLength(1));
    expect(state, contains('Android test device'));
    await press(actions['device']!);
    await press('Cancel');
    expect(calls.where((m) => m == 'device'), hasLength(1));
  });
  testWidgets('saved tuning reaches model restore', (tester) async {
    const channel = MethodChannel('nexasis/agent');
    final messenger = tester.binding.defaultBinaryMessenger;
    Map? config;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'read')
        return '{"threads":[[]],"current":0,"theme":"system","log":[],"memory":"","context":1024,"threadsCount":2}';
      if (call.method == 'restoreLocalModel') config = call.arguments as Map;
      if (call.method == 'listLocalModels') return [];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const Agent());
    await tester.pumpAndSettle();
    expect(config?['context'], 1024);
    expect(config?['threads'], 2);
    await tester.tap(find.text('Models'));
    await tester.pumpAndSettle();
    expect(find.text('Inference settings'), findsOneWidget);
  });
}
