import "package:flutter/widgets.dart";
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:nexasis_agent/main.dart';
import 'package:nexasis_agent/planner.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android device read requires approval and persists', (
    tester,
  ) async {
    const channel = MethodChannel('nexasis/agent');
    await tester.pumpWidget(const Agent());
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    await tester.enterText(
      find.byType(EditableText),
      "uptime aur battery temperature batao",
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await press("Send");
    await press("Allow once");
    await tester.pump(const Duration(milliseconds: 600));
    await press("Allow once");
    await tester.pumpAndSettle();
    expect(
      await channel.invokeMethod<String>("read"),
      contains("Battery temperature:"),
    );
    expect(
      await channel.invokeMethod<String>("read"),
      contains("Time since boot:"),
    );
    await press('Tasks');
    await press("Live dashboard");
    await press("Allow once");
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining("Last sample"), findsOneWidget);
    await press("Stop");
    await tester.pumpAndSettle();
    expect(await channel.invokeMethod<String>("read"), contains("ramTotal"));
    await press(actions['device']!);
    await press('Cancel');
    await tester.pumpAndSettle();
    final denied = await channel.invokeMethod<String>('read');
    expect(denied, contains('cancelled'));
    expect(denied, isNot(contains('API 33')));
    await press(actions['device']!);
    await press('Allow once');
    await tester.pumpAndSettle();
    expect(await channel.invokeMethod<String>('read'), contains('API 33'));
  });
}
