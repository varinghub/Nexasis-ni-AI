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

typedef DeviceRequest = ({String method, String label, int value});

DeviceRequest? deviceRequest(String input) {
  final q = input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (RegExp(r"\b(dont|don't|not|mat|nahi|never|cancel|delete)\b").hasMatch(q))
    return null;
  final app = RegExp(r'^(?:open |launch )(.+)$|^(.+) (?:kholo|open karo)$')
      .firstMatch(q);
  if (app != null) {
    final name = (app[1] ?? app[2]!).trim();
    if (name.contains('settings')) return null;
    return (method: 'launch', label: name, value: 0);
  }
  final alarm = RegExp(
    r'^(?:(?:set (?:an )?)?alarm (?:for |at )?|(?:subah |shaam )?)(\d{1,2})(?::(\d{2}))?\s*(am|pm)?(?: baje)?(?: ka)?(?: alarm(?: lagao| set karo)?)?$',
  ).firstMatch(q);
  if (alarm != null && q.contains('alarm')) {
    var hour = int.parse(alarm[1]!);
    final minute = int.parse(alarm[2] ?? '0');
    final period =
        alarm[3] ??
        (q.startsWith('subah ')
            ? 'am'
            : q.startsWith('shaam ')
            ? 'pm'
            : null);
    if (minute > 59 || hour > 23 || (period != null && (hour < 1 || hour > 12)))
      throw const FormatException(
        'Use a valid time, e.g. alarm 07:30 or alarm 7 pm.',
      );
    if (period != null) hour = hour % 12 + (period == 'pm' ? 12 : 0);
    return (
      method: 'alarm',
      label:
          'Set next alarm for ${hour.toString().padLeft(2, "0")}:${minute.toString().padLeft(2, "0")}',
      value: hour * 60 + minute,
    );
  }
  final timer = RegExp(
    r'^(?:(?:set (?:a )?)?timer (?:for )?)?(\d{1,5})\s*(seconds?|secs?|minutes?|mins?|hours?|hrs?)(?: ka)?(?: timer(?: lagao| set karo)?)?$',
  ).firstMatch(q);
  if (timer != null && q.contains('timer')) {
    final seconds =
        int.parse(timer[1]!) *
        (timer[2]!.startsWith('h')
            ? 3600
            : timer[2]!.startsWith('m')
            ? 60
            : 1);
    if (seconds < 1 || seconds >= 86400)
      throw const FormatException(
        'Timer must be between 1 second and 24 hours exclusive of 24 hours.',
      );
    return (
      method: 'timer',
      label: 'Start timer for ${timer[1]} ${timer[2]}',
      value: seconds,
    );
  }
  return null;
}

List<String> automaticSteps(String input) {
  final q = input.trim().toLowerCase();
  if (RegExp(
    r"\b(no|not|don't|never|mat|nahi|explain|define|tutorial|example|how to|what is a|what is ram|code|write|compare)\b",
  ).hasMatch(q))
    return [];
  if (RegExp(r'^(open )?(wi-?fi|bluetooth) settings( kholo)?$').hasMatch(q))
    return [q.contains('bluetooth') ? 'bluetooth' : 'wifi'];
  if (RegExp(
    r'\b(phone slow|phone is slow|mobile slow|phone lagging|phone checkup|device checkup)\b',
  ).hasMatch(q))
    return diagnosticPlan('phone checkup');
  if (RegExp(
    r'\b(device info|device information|android version|phone model)\b',
  ).hasMatch(q))
    return ['device'];
  if (RegExp(
    r'\b(check|show|read|my|mera|meri|kitni|kitna|batao|dikhao|phone|mobile|device|available|report|battery temperature|battery level|ram usage|storage space|thermal status)\b',
  ).hasMatch(q))
    return diagnosticPlan(q);
  return [];
}

String sourcedReading(String key, String value) {
  const sources = {
    'battery': 'Android BatteryManager • battery sensor, not CPU',
    'thermal': 'PowerManager • severity, no temperature',
    'ram': 'ActivityManager • available memory estimate',
    'storage': 'StatFs • app data partition',
    'device': 'Android Build',
  };
  final source = sources[key];
  if (source == null) return value;
  return '$value\n$source • Read ${DateTime.now().toString().split(".").first}';
}
