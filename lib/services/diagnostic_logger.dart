import 'package:flutter/foundation.dart';

abstract final class DiagnosticLogger {
  static void info(String event, {Map<String, Object?> fields = const {}}) {
    _write('INFO', event, fields);
  }

  static void warning(String event, {Map<String, Object?> fields = const {}}) {
    _write('WARN', event, fields);
  }

  static void error(String event, {Map<String, Object?> fields = const {}}) {
    _write('ERROR', event, fields);
  }

  static void _write(String level, String event, Map<String, Object?> fields) {
    final safeFields = fields.entries
        .map((entry) {
          final key = entry.key.toLowerCase();
          const sensitive = {
            'prompt',
            'content',
            'base64',
            'image_data',
            'raw_response',
            'response_body',
            'password',
            'token',
            'secret',
            'api_key',
            'authorization',
          };
          final isSensitive = sensitive.any(
            (name) => key == name || key.contains(name),
          );
          final value = isSensitive ? '[REDACTED]' : entry.value;
          return '${entry.key}=$value';
        })
        .join(' ');
    debugPrint('[LocalAI] level=$level event=$event $safeFields'.trimRight());
  }
}
