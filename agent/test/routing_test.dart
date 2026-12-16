import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_agent/planner.dart';

void main() {
  test("invalid model output cannot invoke a tool", () {
    expect(diagnosticProposal("String device = Android 12"), isEmpty);
    expect(diagnosticProposal("battery,wifi"), isEmpty);
    expect(diagnosticProposal("NONE"), isEmpty);
    expect(diagnosticProposal("uptime,saver"), ["uptime", "saver"]);
  });
  test('multilingual checks keep order without duplicates', () {
    expect(automaticSteps('Uptime aur RAM phir battery aur RAM batao'), [
      'uptime',
      'ram',
      'battery',
    ]);
    expect(automaticSteps('बैटरी और रैम बताओ'), ['battery', 'ram']);
    expect(automaticSteps('battery saver aur media volume check karo'), [
      'saver',
      'volume',
    ]);
    expect(automaticSteps('storage check karo aur display settings kholo'), [
      'storage',
      'display',
    ]);
    expect(automaticSteps('open Wi-Fi settings'), ['wifi']);
  });
  test('keep educational questions and negations out of device execution', () {
    for (final q in [
      'what is RAM',
      'explain battery temperature',
      'storage mat check karo',
      'volume nahi dikhao',
    ]) {
      expect(automaticSteps(q), isEmpty);
      expect(needsPlanner(q), isFalse);
    }
    expect(needsPlanner('troubleshoot my phone'), isTrue);
    expect(planPrompt('test'), isNot(contains('Open location settings')));
    expect(() => parsePlan('battery,erase'), throwsFormatException);
  });
  test('history is bounded to the latest four exchanges', () {
    final text = recentContext([
      'old',
      'answer',
      'a',
      'b',
      'c',
      'd',
      'e',
      'f',
      'g',
      'h',
    ], 800);
    expect(text, 'a\nb\nc\nd\ne\nf\ng\nh');
    expect(recentContext([], 800), isEmpty);
  });
}
