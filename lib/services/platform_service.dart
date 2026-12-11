import 'dart:async';

import 'package:flutter/services.dart';

import '../models/app_models.dart';

class PlatformPickedFile {
  const PlatformPickedFile({
    required this.path,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
  });

  final String path;
  final String name;
  final String mimeType;
  final int sizeBytes;

  factory PlatformPickedFile.fromMap(Map<Object?, Object?> map) =>
      PlatformPickedFile(
        path: map['path'] as String,
        name: map['name'] as String,
        mimeType: map['mimeType'] as String? ?? 'application/octet-stream',
        sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      );
}

class OptimizedImage {
  const OptimizedImage({
    required this.base64,
    required this.width,
    required this.height,
    required this.sizeBytes,
  });

  final String base64;
  final int width;
  final int height;
  final int sizeBytes;
}

class RenderedPdf {
  const RenderedPdf({
    required this.totalPages,
    required this.processedPages,
    required this.images,
  });

  final int totalPages;
  final int processedPages;
  final List<String> images;
}

class SpeechUpdate {
  const SpeechUpdate(this.text, {required this.isFinal});

  final String text;
  final bool isFinal;
}

class PlatformService {
  PlatformService() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static const MethodChannel _channel = MethodChannel(
    'com.localaiassistant.local_ai_assistant/platform',
  );

  final StreamController<String> _backgroundCancelController =
      StreamController<String>.broadcast();
  final StreamController<void> _hostClosedController =
      StreamController<void>.broadcast();
  Stream<void> get hostClosures => _hostClosedController.stream;
  Stream<String> get backgroundCancellations =>
      _backgroundCancelController.stream;

  final StreamController<SpeechUpdate> _speechController =
      StreamController<SpeechUpdate>.broadcast();
  final StreamController<bool> _ttsController =
      StreamController<bool>.broadcast();
  final StreamController<Map<String, dynamic>> _generationController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<SpeechUpdate> get speechUpdates => _speechController.stream;
  Stream<bool> get ttsUpdates => _ttsController.stream;
  Stream<Map<String, dynamic>> get localGenerationUpdates =>
      _generationController.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'hostClosed':
        if (!_hostClosedController.isClosed) _hostClosedController.add(null);
        return null;
      case 'backgroundCancel':
        if (!_backgroundCancelController.isClosed) {
          _backgroundCancelController.add(call.arguments as String);
        }
        return null;
      case 'localGenerationProgress':
        if (!_generationController.isClosed) {
          _generationController.add(
            Map<String, dynamic>.from(call.arguments as Map),
          );
        }
        return null;
      case 'speechPartial':
        _speechController.add(
          SpeechUpdate(call.arguments as String, isFinal: false),
        );
        return null;
      case 'speechFinal':
        _speechController.add(
          SpeechUpdate(call.arguments as String, isFinal: true),
        );
        return null;
      case 'speechError':
        _speechController.addError(
          call.arguments?.toString() ?? 'Speech recognition failed.',
        );
        return null;
      case 'ttsState':
        _ttsController.add(call.arguments == true);
        return null;
      default:
        return null;
    }
  }

  Future<void> beginBackgroundTask(String requestId) => _channel
      .invokeMethod<void>('beginBackgroundTask', {'requestId': requestId});
  Future<void> endBackgroundTask(String requestId) => _channel
      .invokeMethod<void>('endBackgroundTask', {'requestId': requestId});

  Future<String> getStoragePath() async =>
      (await _channel.invokeMethod<String>('getStoragePath'))!;

  Future<PlatformPickedFile?> pickDocument() async {
    final result = await _channel.invokeMapMethod<dynamic, dynamic>(
      'pickDocument',
    );
    return result == null ? null : PlatformPickedFile.fromMap(result);
  }

  Future<PlatformPickedFile?> pickGalleryImage() async {
    final result = await _channel.invokeMapMethod<dynamic, dynamic>(
      'pickGalleryImage',
    );
    return result == null ? null : PlatformPickedFile.fromMap(result);
  }

  Future<PlatformPickedFile?> captureImage() async {
    final result = await _channel.invokeMapMethod<dynamic, dynamic>(
      'captureImage',
    );
    return result == null ? null : PlatformPickedFile.fromMap(result);
  }

  Future<OptimizedImage> optimizeImage(String path) async {
    final result = await _channel.invokeMapMethod<dynamic, dynamic>(
      'optimizeImage',
      {'path': path, 'maxDimension': 1600, 'quality': 82},
    );
    if (result == null) {
      throw PlatformException(code: 'IMAGE_OPTIMIZATION_FAILED');
    }
    return OptimizedImage(
      base64: result['base64'] as String,
      width: (result['width'] as num).toInt(),
      height: (result['height'] as num).toInt(),
      sizeBytes: (result['sizeBytes'] as num).toInt(),
    );
  }

  Future<RenderedPdf> renderPdf(String path, int maxPages) async {
    final result = await _channel.invokeMapMethod<dynamic, dynamic>(
      'renderPdf',
      {'path': path, 'maxPages': maxPages},
    );
    if (result == null) throw PlatformException(code: 'PDF_RENDER_FAILED');
    return RenderedPdf(
      totalPages: (result['totalPages'] as num).toInt(),
      processedPages: (result['processedPages'] as num).toInt(),
      images: (result['images'] as List<dynamic>).cast<String>(),
    );
  }

  Future<Map<String, dynamic>> extractAttachmentText(
    String path,
    bool pdf,
  ) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'extractAttachmentText',
      {'path': path, 'pdf': pdf},
    );
    if (result == null) throw PlatformException(code: 'EXTRACTION_FAILED');
    return result;
  }

  Future<void> startListening({String? locale}) =>
      _channel.invokeMethod<void>('startListening', {'locale': locale});

  Future<void> stopListening() => _channel.invokeMethod<void>('stopListening');

  Future<void> speak(String text) =>
      _channel.invokeMethod<void>('speak', {'text': text});

  Future<void> stopSpeaking() => _channel.invokeMethod<void>('stopSpeaking');

  Future<void> shareText(String text) =>
      _channel.invokeMethod<void>('shareText', {'text': text});

  Future<List<Map<String, dynamic>>> listLocalModels() async {
    final items =
        await _channel.invokeListMethod<dynamic>('listLocalModels') ?? [];
    return items.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> restoreLocalModel() =>
      _channel.invokeMethod<void>('restoreLocalModel');
  Future<void> importLocalModel() async {
    await _channel.invokeMethod<dynamic>('importLocalModel');
  }

  Future<void> pairLocalProjector(String name) =>
      _channel.invokeMethod<void>('pairLocalProjector', {'name': name});

  Future<void> removeLocalProjector(String name) =>
      _channel.invokeMethod<void>('removeLocalProjector', {'name': name});

  Future<String> extractDocumentText(String path, String format) async =>
      await _channel.invokeMethod<String>('extractDocumentText', {
        'path': path,
        'format': format,
      }) ??
      '';

  Future<void> loadLocalModel(String name) async {
    await _channel.invokeMethod<dynamic>('loadLocalModel', {'name': name});
  }

  Future<void> deleteLocalModel(String name) =>
      _channel.invokeMethod<void>('deleteLocalModel', {'name': name});
  Future<void> unloadLocalModel() =>
      _channel.invokeMethod<void>('unloadLocalModel');
  Future<void> cancelLocalGeneration() =>
      _channel.invokeMethod<void>('cancelLocalGeneration');
  Future<String> generateLocal(
    List<Map<String, dynamic>> messages,
    double temperature, {
    String? requestId,
    SelectedAttachment? media,
  }) async =>
      await _channel.invokeMethod<String>('generateLocal', {
        'messages': messages,
        'maxTokens': 256,
        'temperature': temperature,
        'requestId': requestId,
        if (media != null) 'mediaPath': media.path,
        if (media != null) 'mediaKind': media.kind.name,
      }) ??
      '';

  void dispose() {
    _hostClosedController.close();
    _backgroundCancelController.close();
    _speechController.close();
    _ttsController.close();
    _generationController.close();
  }
}
