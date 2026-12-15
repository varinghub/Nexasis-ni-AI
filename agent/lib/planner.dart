const actions = {
  'device': 'Read device model and Android version',
  'storage': 'Read available and total storage',
  'battery': 'Read battery temperature, level, charging and health',
  'ram': 'Read available and total RAM',
  'thermal': 'Read Android thermal severity',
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

// Only propose read-only checks. The UI asks separately for each one.
List<String> diagnosticPlan(String request) {
  final text = request.toLowerCase();
  bool has(String pattern) =>
      RegExp(r'\b(?:' + pattern + r')\b').hasMatch(text);
  if (has(
    "no|not|don't|dont|mat|nahi|never|delete|clear|clean|disable|enable|open|kholo",
  ))
    return [];
  if (has(
    'phone checkup|device checkup|phone health|phone ka health|full diagnostic[s]?',
  )) {
    return ['battery', 'thermal', 'ram', 'storage'];
  }
  return [
    if (has('battery|batterie|charging|charge|बैटरी') || text.contains('बैटरी'))
      'battery',
    if (has('thermal|overheating|garam|garm|hot|heating') ||
        text.contains('गरम') ||
        (!has('battery|cpu|gpu|weather') &&
            has('phone|mobile|device') &&
            has('temperature|temp')))
      'thermal',
    if (has('ram')) 'ram',
    if (has('storage|disk space')) 'storage',
  ];
}
