import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexasis_agent/backup.dart';
import 'package:nexasis_agent/dashboard.dart';

void main() {
  final state = {
    'format': 'nexasis-1',
    'threads': [
      ['You\nHi', 'Nexasis\nHello'],
    ],
    'current': 0,
    'memory': 'test',
    'log': [],
    'theme': 'dark',
    'restore': false,
    'threadsCount': 2,
    'context': 2048,
    'temperature': 0.6,
    'outputLimit': 384,
  };
  test('backup round trip preserves chat and preferences', () {
    expect(parseBackup(jsonEncode(state)), state);
  });
  test('reject incomplete or malformed backups', () {
    for (final change in [
      {'current': 1},
      {'temperature': 2},
      {
        'threads': [
          ['incomplete'],
        ],
      },
      {'context': 3},
    ]) {
      expect(
        () => parseBackup(jsonEncode({...state, ...change})),
        throwsFormatException,
      );
    }
  });
  test('report flags measured limits and unavailable sensors', () {
    final summary = report({
      'thermal': 4,
      'low': true,
      'diskTotal': 100,
      'disk': 2,
      'battery': 10,
      'temperature': null,
    });
    for (final word in [
      'thermal stress',
      'low RAM',
      '10%',
      'below 15%',
      'unavailable',
    ]) {
      expect(summary, contains(word));
    }
  });
}
