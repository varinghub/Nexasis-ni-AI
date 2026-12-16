import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_agent/main.dart';

void main() {
  testWidgets('local plan requires per-step approval and stops on denial', (
    tester,
  ) async {
    const channel = MethodChannel('nexasis/agent');
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'listLocalModels':
          return [
            {'name': 'test', 'loaded': true},
          ];
        case 'generateLocal':
          return 'uptime,saver,volume';
        case 'uptime':
          return 'Time since boot: 3h';
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const Agent());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Troubleshoot my phone');
    Future<void> press(String text) async {
      await tester.tap(find.text(text).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await press('Send');
    expect(calls, contains('generateLocal'));
    expect(calls, isNot(contains('uptime')));
    await press('Allow once');
    expect(calls, contains('uptime'));
    await press('Cancel');
    expect(calls, isNot(contains('saver')));
    expect(calls, isNot(contains('volume')));
    expect(find.textContaining('Time since boot: 3h'), findsOneWidget);
  });
}
