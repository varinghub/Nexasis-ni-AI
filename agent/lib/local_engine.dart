import 'package:flutter/services.dart';

class LocalEngine {
 static const _channel = MethodChannel('nexasis/local_engine');
 static const int recommendedModelBytes = 2 * 1024 * 1024 * 1024;
 Future<bool> available() async {
  try { return await _channel.invokeMethod<bool>('available') ?? false; }
  on MissingPluginException { return false; }
 }
 Future<String> importModel() async {
  final path = await _channel.invokeMethod<String>('importModel');
  if (path == null) throw StateError('No model selected');
  return path;
 }
 Future<void> load(String path) async {
  if (!await available()) throw StateError('Native inference engine not installed');
  await _channel.invokeMethod<void>('load', {'path':path,'contextSize':2048,'threads':4});
 }
 Future<String> generate(String prompt) async {
  if (!await available()) throw StateError('Native inference engine not installed');
  final result = await _channel.invokeMethod<String>('generate', {'prompt':prompt,'maxTokens':512});
  if (result == null) throw StateError('No inference result');
  return result;
 }
 Future<void> unload() => _channel.invokeMethod<void>('unload');
}
