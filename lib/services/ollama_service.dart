import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/app_config.dart';
import '../models/app_models.dart';
import 'diagnostic_logger.dart';

class OllamaFailureClassifier {
  static bool isContextOverflow(String message) =>
      message.contains('context length') ||
      message.contains('context window') ||
      message.contains('maximum context') ||
      message.contains('prompt is too long') ||
      message.contains('input length') ||
      message.contains('exceeds the model context');

  static bool isImageUnsupported(String message) =>
      message.contains('does not support images') ||
      message.contains('does not support image') ||
      (message.contains('vision') && message.contains('not supported')) ||
      message.contains('images are not supported');
}

class OllamaService {
  HttpClient? _client;
  HttpClientRequest? _activeRequest;
  bool _cancelled = false;

  HttpClient get _httpClient {
    return _client ??= HttpClient()
      ..connectionTimeout = AppConfig.connectTimeout
      ..userAgent = 'Nexasis-AI/${AppConfig.versionName}';
  }

  Future<String> testConnection(String baseUrl) async {
    final json = await _requestJson(
      method: 'GET',
      uri: _uri(baseUrl, '/api/version'),
    );
    final version = json['version']?.toString();
    if (version == null || version.trim().isEmpty) {
      throw const AssistantFailure(
        FailureType.malformedOllamaResponse,
        'Ollama responded, but /api/version did not contain a valid version.',
      );
    }
    return version;
  }

  Future<List<OllamaModel>> fetchModels(String baseUrl) async {
    final json = await _requestJson(
      method: 'GET',
      uri: _uri(baseUrl, '/api/tags'),
    );
    final rawModels = json['models'];
    if (rawModels is! List<dynamic>) {
      throw const AssistantFailure(
        FailureType.malformedOllamaResponse,
        'Ollama /api/tags returned an invalid models list.',
      );
    }
    return rawModels
        .whereType<Map<String, dynamic>>()
        .map((item) {
          final details = item['details'];
          final detailMap = details is Map<String, dynamic>
              ? details
              : <String, dynamic>{};
          final info = item['model_info'];
          final contextLength = _readContextLength(
            info is Map<String, dynamic> ? info : null,
          );
          return OllamaModel(
            name: item['name']?.toString() ?? item['model']?.toString() ?? '',
            family: detailMap['family']?.toString(),
            parameterSize: detailMap['parameter_size']?.toString(),
            contextLength: contextLength,
          );
        })
        .where((model) => model.name.isNotEmpty)
        .toList();
  }

  Future<OllamaModel> inspectModel(String baseUrl, OllamaModel model) async {
    try {
      final json = await _requestJson(
        method: 'POST',
        uri: _uri(baseUrl, '/api/show'),
        body: {'model': model.name},
        modelName: model.name,
      );
      final details = json['details'];
      final detailMap = details is Map<String, dynamic>
          ? details
          : <String, dynamic>{};
      final modelInfo = json['model_info'];
      final infoMap = modelInfo is Map<String, dynamic> ? modelInfo : null;
      var capability = ModelVisionCapability.unknown;
      final capabilities = json['capabilities'];
      if (capabilities is List<dynamic>) {
        if (capabilities.any(
          (item) => item.toString().trim().toLowerCase() == 'vision',
        )) {
          capability = ModelVisionCapability.yes;
        } else {
          capability = ModelVisionCapability.no;
        }
      }

      final projector = json['projector_info'];
      if (projector is Map && projector.isNotEmpty) {
        capability = ModelVisionCapability.yes;
      }

      if (infoMap != null) {
        final metadata = infoMap.entries
            .map((entry) => '${entry.key}:${entry.value}')
            .join(' ')
            .toLowerCase();
        if (metadata.contains('vision') ||
            metadata.contains('projector') ||
            metadata.contains('clip')) {
          capability = ModelVisionCapability.yes;
        }
      }

      if (capability == ModelVisionCapability.unknown) {
        // Safe fallback only when metadata cannot establish capability.
        final lower = model.name.toLowerCase();
        if (lower.contains('minicpm-v') ||
            lower.contains('llava') ||
            lower.contains('bakllava') ||
            lower.contains('moondream') ||
            lower.contains('gemma3')) {
          capability = ModelVisionCapability.yes;
        }
      }
      return model.copyWith(
        visionCapability: capability,
        family: detailMap['family']?.toString() ?? model.family,
        parameterSize:
            detailMap['parameter_size']?.toString() ?? model.parameterSize,
        contextLength: _readContextLength(infoMap) ?? model.contextLength,
      );
    } on AssistantFailure {
      rethrow;
    }
  }

  Future<String> chat({
    required String baseUrl,
    required String model,
    required List<Map<String, dynamic>> messages,
    required String requestId,
    required double temperature,
    required int numPredict,
    required int numCtx,
    required String requestType,
  }) async {
    DiagnosticLogger.info(
      'OLLAMA_REQUEST_START',
      fields: {
        'request_id': requestId,
        'request_type': requestType,
        'model': model,
        'requested_num_ctx': numCtx,
        'num_predict': numPredict,
      },
    );
    final json = await _requestJson(
      method: 'POST',
      uri: _uri(baseUrl, '/api/chat'),
      body: {
        'model': model,
        'messages': messages,
        'stream': false,
        'think': false,
        'keep_alive': '5m',
        'options': {
          'temperature': temperature,
          'num_ctx': numCtx,
          'num_predict': numPredict,
        },
      },
      modelName: model,
    );
    final message = json['message'];
    if (message is! Map<String, dynamic>) {
      throw const AssistantFailure(
        FailureType.malformedOllamaResponse,
        'Ollama returned HTTP 200, but the response message was invalid.',
      );
    }
    final content = message['content'];
    if (content is! String) {
      throw const AssistantFailure(
        FailureType.malformedOllamaResponse,
        'Ollama returned HTTP 200, but message.content was missing or invalid.',
      );
    }
    if (content.trim().isEmpty) {
      throw const AssistantFailure(
        FailureType.emptyModelResponse,
        'The selected model returned an empty final answer.',
      );
    }
    DiagnosticLogger.info(
      'OLLAMA_REQUEST_SUCCESS',
      fields: {
        'request_id': requestId,
        'request_type': requestType,
        'model': model,
        'response_chars': content.length,
      },
    );
    return content.trim();
  }

  void cancel(String requestId) {
    _cancelled = true;
    _activeRequest?.abort(
      const AssistantFailure(
        FailureType.requestCancelled,
        'Request cancelled by the user.',
      ),
    );
    _client?.close(force: true);
    _client = null;
    _activeRequest = null;
    DiagnosticLogger.warning(
      'OLLAMA_REQUEST_CANCELLED',
      fields: {'request_id': requestId},
    );
  }

  Future<Map<String, dynamic>> _requestJson({
    required String method,
    required Uri uri,
    Map<String, dynamic>? body,
    String? modelName,
  }) async {
    _cancelled = false;
    try {
      final request = await _httpClient
          .openUrl(method, uri)
          .timeout(AppConfig.connectTimeout);
      _activeRequest = request;
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) request.write(jsonEncode(body));

      final response = await request.close().timeout(
        AppConfig.responseTimeout,
        onTimeout: () {
          request.abort();
          throw const AssistantFailure(
            FailureType.connectionTimeout,
            'The Ollama request timed out before a complete response was received.',
          );
        },
      );
      final raw = await utf8.decoder
          .bind(response)
          .join()
          .timeout(AppConfig.responseTimeout);
      _activeRequest = null;

      Map<String, dynamic>? decoded;
      if (raw.trim().isNotEmpty) {
        try {
          final value = jsonDecode(raw);
          if (value is Map<String, dynamic>) decoded = value;
        } catch (_) {
          decoded = null;
        }
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final apiError = _safeApiError(decoded);
        final normalized = apiError.toLowerCase();
        if (response.statusCode == HttpStatus.notFound ||
            (normalized.contains('model') &&
                normalized.contains('not found'))) {
          throw AssistantFailure(
            FailureType.modelNotInstalled,
            modelName == null
                ? 'The requested model is not installed in Ollama.'
                : 'Model “$modelName” is not installed in Ollama.',
            httpStatus: response.statusCode,
          );
        }
        if (OllamaFailureClassifier.isContextOverflow(normalized)) {
          throw AssistantFailure(
            FailureType.contextWindowExceeded,
            'Ollama rejected the request because the conversation exceeds the selected context window.',
            httpStatus: response.statusCode,
          );
        }
        if (OllamaFailureClassifier.isImageUnsupported(normalized)) {
          throw AssistantFailure(
            FailureType.modelDoesNotSupportImages,
            'The selected Ollama model does not support image input.',
            httpStatus: response.statusCode,
          );
        }
        throw AssistantFailure(
          FailureType.ollamaServerError,
          'Ollama returned HTTP ${response.statusCode}.',
          cause: apiError.isEmpty ? null : apiError,
          httpStatus: response.statusCode,
        );
      }

      if (decoded == null) {
        throw AssistantFailure(
          FailureType.malformedOllamaResponse,
          'Ollama returned HTTP ${response.statusCode}, but the response was not valid JSON.',
          httpStatus: response.statusCode,
        );
      }
      return decoded;
    } on AssistantFailure {
      rethrow;
    } on TimeoutException {
      throw const AssistantFailure(
        FailureType.connectionTimeout,
        'Connection to the Ollama server timed out.',
      );
    } on SocketException catch (error) {
      if (_cancelled) {
        throw const AssistantFailure(
          FailureType.requestCancelled,
          'Request cancelled by the user.',
        );
      }
      final details = '${error.message} ${error.osError}'.toLowerCase();
      final networkPathFailure =
          details.contains('network is unreachable') ||
          details.contains('no route to host') ||
          details.contains('host is unreachable') ||
          error.osError?.errorCode == 101 ||
          error.osError?.errorCode == 113;
      throw AssistantFailure(
        networkPathFailure
            ? FailureType.firewallOrNetwork
            : FailureType.serverUnreachable,
        networkPathFailure
            ? 'The phone cannot reach the Ollama host. Check that both devices are on the same network, the IP address is correct, and the laptop firewall allows TCP port 11434.'
            : 'Ollama server is unreachable. Confirm that Ollama is running and listening on the LAN address and port.',
        cause: error,
      );
    } on HttpException catch (error) {
      if (_cancelled) {
        throw const AssistantFailure(
          FailureType.requestCancelled,
          'Request cancelled by the user.',
        );
      }
      throw AssistantFailure(
        FailureType.serverUnreachable,
        'The connection to Ollama failed.',
        cause: error,
      );
    } catch (error) {
      if (_cancelled) {
        throw const AssistantFailure(
          FailureType.requestCancelled,
          'Request cancelled by the user.',
        );
      }
      throw AssistantFailure(
        FailureType.unknown,
        'Unexpected Ollama communication error.',
        cause: error,
      );
    } finally {
      _activeRequest = null;
    }
  }

  String _safeApiError(Map<String, dynamic>? decoded) {
    final error = decoded?['error'];
    return error is String ? error : '';
  }

  int? _readContextLength(Map<String, dynamic>? modelInfo) {
    if (modelInfo == null) return null;
    for (final entry in modelInfo.entries) {
      final key = entry.key.toLowerCase();
      if (key.contains('context_length') || key.endsWith('.context_length')) {
        final value = entry.value;
        if (value is num) return value.toInt();
      }
    }
    return null;
  }

  Uri _uri(String baseUrl, String path) =>
      Uri.parse(AppConfig.normalizeOllamaAddress(baseUrl)).replace(path: path);

  void dispose() {
    _client?.close(force: true);
    _client = null;
  }
}
