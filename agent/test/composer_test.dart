import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_agent/main.dart';

void main() {
  testWidgets('voice draft and picked file wait for Send', (tester) async {
    const channel = MethodChannel('nexasis/agent');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'listLocalModels':
          return [
            {'name': 'test', 'loaded': true},
          ];
        case 'attach':
          return {'name': 'notes.txt', 'text': 'hello world'};
        case 'dictate':
          return 'summarize this';
        case 'generateLocal':
          return 'test result';
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const Agent());
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'restoreLocalModel').length, 1);
    await tester.tap(find.byTooltip('Attach file'));
    await tester.pumpAndSettle();
    expect(find.text('notes.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pumpAndSettle();
    expect(find.text('summarize this'), findsOneWidget);
    expect(calls.where((c) => c.method == 'generateLocal'), isEmpty);
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    final prompt = calls
        .singleWhere((c) => c.method == 'generateLocal')
        .arguments['messages'][0]['content'];
    expect(prompt, contains('hello world'));
    expect(prompt, contains('summarize this'));
    expect(find.text('notes.txt'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    await tester.tap(find.byTooltip("New chat"));
    await tester.pumpAndSettle();
    expect(find.textContaining("test result"), findsNothing);
    await tester.enterText(find.byType(TextField), "next question");
    await tester.tap(find.text("Send"));
    await tester.pumpAndSettle();
    expect(
      calls
          .lastWhere((c) => c.method == "generateLocal")
          .arguments["messages"][0]["content"],
      "next question",
    );
    await tester.tap(find.byTooltip("Conversations"));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text("summarize this"), findsOneWidget);
    await tester.tap(find.text("summarize this"));
    await tester.pumpAndSettle();
    expect(find.textContaining("test result"), findsOneWidget);
  });
}
