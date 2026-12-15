const actions = {
  'device': 'Read device model and Android version',
  'storage': 'Read available and total storage',
  'wifi': 'Open Wi-Fi settings',
  'bluetooth': 'Open Bluetooth settings',
};

List<String> parsePlan(String output) {
  final steps = output
      .trim()
      .toLowerCase()
      .split(',')
      .map((s) => s.trim())
      .toList();
  if (steps.length > actions.length || !steps.every(actions.containsKey)) {
    throw const FormatException(
      'No supported plan. Choose an action manually.',
    );
  }
  return steps.toSet().toList();
}

String planPrompt(String request) =>
    'Select only actions explicitly requested. Reply with comma-separated IDs alone, '
    'or NONE for unsupported requests. Available IDs: '
    '${actions.entries.map((e) => "${e.key} = ${e.value}").join(". ")}. Request: $request';
