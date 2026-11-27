import 'dart:async';

import 'package:http/http.dart' as http;

import '../models/settings.dart';
import 'backend_adapter.dart';
import 'claude_adapter.dart';
import 'gemini_adapter.dart';
import 'ollama_adapter.dart';
import 'openai_adapter.dart';

/// 后端适配器工厂 + 统一客户端。
class LlmClient {
  LlmClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// 当前正在进行的请求，用于中断。
  http.Client? _activeClient;

  static BackendAdapter adapterFor(ApiBackend backend) {
    switch (backend) {
      case ApiBackend.openai:
      case ApiBackend.textgen:
      case ApiBackend.custom:
        return const OpenAiAdapter();
      case ApiBackend.claude:
        return const ClaudeAdapter();
      case ApiBackend.gemini:
        return const GeminiAdapter();
      case ApiBackend.ollama:
        return const OllamaAdapter();
      case ApiBackend.kobold:
        return const KoboldAdapter();
    }
  }

  /// 生成（流式）。
  Stream<GenerationChunk> stream(GenerationRequest request) {
    final adapter = adapterFor(request.connection.backend);
    return adapter.generate(request, _client).handleError((Object e) {
      if (e is BackendException) throw e;
      throw BackendException(e.toString());
    });
  }

  Future<String> complete(GenerationRequest request) {
    final adapter = adapterFor(request.connection.backend);
    return adapter.generateOnce(request, _client);
  }

  Future<List<String>> listModels(ConnectionProfile connection) {
    final adapter = adapterFor(connection.backend);
    return adapter.listModels(connection, _client);
  }

  Future<String> testConnection(ConnectionProfile connection) {
    final adapter = adapterFor(connection.backend);
    return adapter.testConnection(connection, _client);
  }

  void dispose() {
    _activeClient?.close();
    _client.close();
  }
}
