const actions = {
  'device': 'Read device model and Android version',
  'storage': 'Read available and total storage',
  'battery': 'Read battery temperature, level, charging and health',
  'ram': 'Read available and total RAM',
  'thermal': 'Read Android thermal severity',
  'uptime': 'Read time since boot',
  'saver': 'Check battery saver mode',
  'volume': 'Read media volume',
  'display': 'Open display settings',
  'sound': 'Open sound settings',
  'location': 'Open location settings',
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

const settingsActions = {'wifi', 'bluetooth', 'display', 'sound', 'location'};

String planPrompt(String request) =>
    'Plan Android diagnostics in the order requested. For an ambiguous problem choose the minimum relevant checks. Reply with comma-separated IDs alone, '
    'or NONE for unsupported requests. Available IDs: '
    '${actions.entries.where((e) => !settingsActions.contains(e.key)).map((e) => "${e.key} = ${e.value}").join(". ")}. Request: $request';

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

bool conversational(String text) => RegExp(
  r"\b(no|not|don't|dont|never|mat|nahi|nahin|explain|define|tutorial|example|how to|what is a|what is ram|code|write|compare|meaning|kya hota|delete|clear)\b|मत |नहीं",
  caseSensitive: false,
).hasMatch(text);

bool needsPlanner(String text) =>
    !conversational(text) &&
    RegExp(
      r'^(plan (?:task|device|my phone)|run task|perform task|diagnose my|troubleshoot my|why is my phone|why is my mobile|mere phone mein|mera phone kyun|check my (?:phone|device)|phone ka status|mobile ki jaanch|inspect my|plan (?:check|read|open))\b',
      caseSensitive: false,
    ).hasMatch(text);

List<String> automaticSteps(String input) {
  final q = input.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
  if (conversational(q)) return [];
  if (RegExp(
    r'\b(phone slow|phone is slow|phone bahut slow|phone bohot slow|mobile slow|phone lagging|phone checkup|device checkup|phone health|phone hang|mobile hang|full diagnostics?)\b',
  ).hasMatch(q))
    return diagnosticPlan('phone checkup');
  final matches = <int, String>{};
  void match(String key, String pattern) {
    final found = RegExp(pattern).firstMatch(q);
    if (found != null) matches[found.start] = key;
  }

  if (RegExp(r'\b(open|kholo|khol|kholna)\b|खोल').hasMatch(q) ||
      RegExp(r'^(wi-?fi|bluetooth|display|location|sound) settings$')
          .hasMatch(q)) {
    match('wifi', r'\bwi[ -]?fi\b');
    match('bluetooth', r'\bbluetooth\b');
    match('display', r'\b(display|brightness)\b');
    match('sound', r'\bsound\b');
    match('location', r'\b(location|gps)\b');
  }
  if (RegExp(
    r'\b(check|show|read|my|mera|meri|mere|kitni|kitna|bata|batao|dikhao|phone|mobile|device|available|report|battery temperature|battery level|ram usage|storage space|thermal status|uptime|battery saver|media volume|android version|charging|btao|bta)\b|बताओ|दिखाओ|कितनी',
  ).hasMatch(q)) {
    match(
      'device',
      r'\b(device info(?:rmation)?|android version|phone model)\b',
    );
    match(
      'uptime',
      r'\b(uptime|since boot|kab se (?:on|chalu)|last restart)\b',
    );
    match('saver', r'\b(battery saver|power sav(?:er|ing))\b');
    match('volume', r'\b(?:media )?volume\b|वॉल्यूम');
    match('battery', r'\b(battery(?! saver)|charging|charge|battary)\b|बैटरी');
    match('thermal', r'\b(thermal|overheating|garam|garm|hot|heating)\b|गरम');
    if (!matches.containsValue('battery') &&
        !matches.containsValue('thermal') &&
        !RegExp(r'cpu|gpu|weather').hasMatch(q))
      match('thermal', r'\b(?:phone|mobile|device) (?:temperature|temp)\b');
    match('ram', r'\bram\b|रैम');
    match(
      'storage',
      r'\b(storage|disk space|free space|khali space)\b|स्टोरेज',
    );
  }
  final order = matches.keys.toList()..sort();
  return order.map((i) => matches[i]!).toList();
}

String recentContext(List<String> messages, int budget) {
  final parts = <String>[];
  for (int i = messages.length - 2; i >= 0 && parts.length < 4; i -= 2) {
    final pair = '${messages[i]}\n${messages[i + 1]}';
    if (pair.length > budget) {
      if (parts.isEmpty) parts.add(pair.substring(0, budget));
      break;
    }
    parts.insert(0, pair);
    budget -= pair.length;
  }
  return parts.join('\n');
}

String sourcedReading(String key, String value) {
  const sources = {
    'uptime': 'SystemClock • includes sleep',
    'saver': 'PowerManager • system power saving',
    'volume': 'AudioManager • media stream',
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

// Reject the entire proposal if any item is unsupported or opens an app.
List<String> diagnosticProposal(String reply) {
  try {
    final steps = parsePlan(reply);
    return steps.any(settingsActions.contains) ? [] : steps;
  } on FormatException {
    return [];
  }
}
