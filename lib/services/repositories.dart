import 'dart:convert';
import 'dart:io';

import '../config/app_config.dart';
import '../models/app_models.dart';
import 'platform_service.dart';

class SettingsRepository {
  SettingsRepository(this._platform);

  final PlatformService _platform;

  AppSettings get defaults => AppSettings(
    displayName: AppConfig.displayName,
    baseUrl: AppConfig.defaultBaseUrl,
  );

  Future<File> _file() async =>
      File('${await _platform.getStoragePath()}/settings.json');

  Future<AppSettings> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return defaults;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map<String, dynamic>) return defaults;
      final loaded = AppSettings.fromJson(json, defaults);
      return loaded.copyWith(
        baseUrl: AppConfig.normalizeOllamaAddress(loaded.baseUrl),
      );
    } catch (_) {
      return defaults;
    }
  }

  Future<void> save(AppSettings settings) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(settings.toJson()), flush: true);
  }
}

class HistoryRepository {
  HistoryRepository(this._platform);

  final PlatformService _platform;

  Future<File> _file() async =>
      File('${await _platform.getStoragePath()}/chat_history.json');

  Future<void> _queue = Future.value();
  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<dynamic> _readJson(
    File file, {
    void Function(dynamic)? validate,
  }) async {
    Object? failure;
    var found = false;
    for (final candidate in [file, File('${file.path}.bak')]) {
      if (!await candidate.exists()) continue;
      found = true;
      try {
        final value = jsonDecode(await candidate.readAsString());
        validate?.call(value);
        return value;
      } catch (error) {
        failure = error;
      }
    }
    if (found) {
      throw FileSystemException(
        'Saved chat could not be read; files preserved for recovery: $failure',
        file.path,
      );
    }
    return null;
  }

  Future<void> _atomic(
    File file,
    Object value, {
    void Function(dynamic)? validate,
  }) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(value), flush: true);
    if (await file.exists()) {
      var valid = false;
      try {
        final previous = jsonDecode(await file.readAsString());
        validate?.call(previous);
        valid = true;
      } catch (_) {
        // Preserve the last valid backup when the primary cannot be decoded.
      }
      if (valid) {
        final backup = File('${file.path}.bak.tmp');
        await file.copy(backup.path);
        await backup.rename('${file.path}.bak');
      } else {
        await file.copy(
          '${file.path}.unreadable-${DateTime.now().microsecondsSinceEpoch}',
        );
      }
    }
    await temporary.rename(file.path);
  }

  bool _historyReadFailed = false;

  List<ChatSession> _decodeHistory(dynamic decoded) {
    if (decoded is! List) {
      throw const FormatException('Saved history is not a conversation list.');
    }
    for (final item in decoded) {
      if (item is! Map ||
          item['messages'] is! List ||
          (item['messages'] as List).any(
            (message) => message is! Map<String, dynamic>,
          )) {
        throw const FormatException('Saved conversation has invalid messages.');
      }
    }
    final sessions = decoded
        .map(
          (item) =>
              ChatSession.fromJson(Map<String, dynamic>.from(item as Map)),
        )
        .where((session) => session.messages.isNotEmpty)
        .toList();
    sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return sessions;
  }

  Future<List<ChatSession>> _loadHistory() async {
    try {
      final decoded = await _readJson(await _file(), validate: _decodeHistory);
      _historyReadFailed = false;
      return decoded == null ? <ChatSession>[] : _decodeHistory(decoded);
    } catch (_) {
      _historyReadFailed = true;
      rethrow;
    }
  }

  Future<List<ChatSession>> load() => _serial(_loadHistory);

  Future<void> save(List<ChatSession> sessions) {
    final snapshot = sessions.map((session) => session.toJson()).toList();
    return _serial(() async {
      await _loadHistory();
      await _atomic(await _file(), snapshot, validate: _decodeHistory);
    });
  }

  Future<File> _pendingFile() async =>
      File('${await _platform.getStoragePath()}/pending_request.json');
  Future<void> savePending(Map<String, dynamic> request) {
    final snapshot = Map<String, dynamic>.from(request);
    return _serial(() async {
      if (_historyReadFailed) {
        throw const FileSystemException(
          'History recovery required. Existing files are protected.',
        );
      }
      await _atomic(await _pendingFile(), snapshot);
    });
  }

  Future<Map<String, dynamic>?> loadPending() => _serial(() async {
    final value = await _readJson(await _pendingFile());
    return value is Map ? Map<String, dynamic>.from(value) : null;
  });
  Future<void> clearPending() => _serial(() async {
    // A durable tombstone prevents recovery of an already completed request.
    await _atomic(await _pendingFile(), <String, dynamic>{});
  });
}
