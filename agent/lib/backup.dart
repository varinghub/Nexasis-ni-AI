import 'dart:convert';

Map<String, dynamic> parseBackup(String raw) {
  const invalid = FormatException(
    'Invalid Nexasis backup. Your data was kept.',
  );
  try {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final chats = data['threads'] as List;
    final log = data['log'] as List;
    if (data['format'] != 'nexasis-1' ||
        chats.isEmpty ||
        chats.length > 10000 ||
        data['current'] is! int ||
        data['current'] < 0 ||
        data['current'] >= chats.length ||
        log.length > 200 ||
        !log.every((v) => v is String) ||
        data['memory'] is! String ||
        data['memory'].length > 2000 ||
        !['system', 'light', 'dark'].contains(data['theme']) ||
        data['restore'] is! bool ||
        data['threadsCount'] is! int ||
        data['context'] is! int ||
        data['outputLimit'] is! int ||
        ![0, 1, 2, 3, 4].contains(data['threadsCount']) ||
        ![0, 1024, 2048, 4096].contains(data['context']) ||
        ![128, 256, 384, 512].contains(data['outputLimit']) ||
        data['temperature'] is! num ||
        data['temperature'] < 0 ||
        data['temperature'] > 1)
      throw invalid;
    for (final chat in chats) {
      if (chat is! List ||
          chat.length > 80 ||
          chat.length.isOdd ||
          !chat.every((v) => v is String))
        throw invalid;
    }
    return data;
  } catch (_) {
    throw invalid;
  }
}
