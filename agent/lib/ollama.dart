import 'dart:convert';
import 'dart:io';

class OllamaClient {
  final Uri endpoint;
  OllamaClient(this.endpoint) {
    if (!['http', 'https'].contains(endpoint.scheme) ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        !['', '/'].contains(endpoint.path)) {
      throw ArgumentError(
        'Enter a server origin, for example http://192.168.1.10:11434',
      );
    }
  }
  Future<Map<String, dynamic>> request(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = endpoint.replace(path: path);
      final req =
          await (body == null ? client.getUrl(uri) : client.postUrl(uri))
              .timeout(const Duration(seconds: 15));
      req.followRedirects = false;
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(const Duration(minutes: 3));
      if (res.statusCode != 200)
        throw HttpException('Ollama HTTP ${res.statusCode}');
      final data = await utf8.decoder
          .bind(res)
          .join()
          .timeout(const Duration(minutes: 3));
      return jsonDecode(data) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<String>> models() async {
    final data = await request('/api/tags');
    return (data['models'] as List).map((m) => m['name'] as String).toList();
  }

  Future<List<String>> capabilities(String model) async {
    final data = await request('/api/show', body: {'model': model});
    return (data['capabilities'] as List? ?? []).whereType<String>().toList();
  }

  Future<String> chat(String model, String prompt) async {
    final data = await request(
      '/api/chat',
      body: {
        'model': model,
        'stream': false,
        'messages': [
          {'role': 'user', 'content': prompt},
        ],
      },
    );
    final message = data['message'];
    if (message is! Map || message['content'] is! String)
      throw const FormatException('Invalid Ollama response');
    return message['content'] as String;
  }
}
