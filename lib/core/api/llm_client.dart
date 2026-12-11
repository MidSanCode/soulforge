import 'dart:async';

import 'package:http/http.dart' as http;

import '../models/settings.dart';
import 'backend_adapter.dart';
import 'channel_http.dart';
import 'claude_adapter.dart';
import 'gemini_adapter.dart';
import 'ollama_adapter.dart';
import 'openai_adapter.dart';
import 'responses_adapter.dart';

/// 后端适配器工厂 + 统一客户端。
///
/// 渠道的「高级设置」（HTTP 代理 / 跳过证书校验）是 `HttpClient` 级别的，
/// 没法按请求改，所以这里按「代理 + 证书」的组合缓存客户端：同一个渠道
/// 反复对话不会每次都新建连接池，改配置后自然落到另一个 key 上。
class LlmClient {
  LlmClient({http.Client? client}) : _injected = client;

  /// 外部注入的客户端（测试、或调用方想自己管连接池）。
  /// 注入之后所有渠道共用它，代理设置不生效。
  final http.Client? _injected;

  /// key = `代理|是否跳过证书`。
  final Map<String, http.Client> _pool = <String, http.Client>{};

  /// 同一时刻最多留几个客户端。用户来回改配置时不至于一直涨。
  static const int _maxPooledClients = 4;

  static BackendAdapter adapterFor(ApiBackend backend) {
    switch (backend) {
      case ApiBackend.openai:
      case ApiBackend.textgen:
      case ApiBackend.custom:
        return const OpenAiAdapter();
      case ApiBackend.openaiResponses:
        return const ResponsesAdapter();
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

  http.Client _clientFor(ConnectionProfile connection) {
    final injected = _injected;
    if (injected != null) return injected;

    final key = '${connection.httpProxy.trim()}|${connection.skipSslVerify}';
    final cached = _pool[key];
    if (cached != null) return cached;

    // 淘汰最老的：Map 保持插入顺序，第一个就是最久没用的。
    while (_pool.length >= _maxPooledClients) {
      final oldest = _pool.keys.first;
      _pool.remove(oldest)?.close();
    }
    final created = createChannelHttpClient(
      httpProxy: connection.httpProxy,
      skipSslVerify: connection.skipSslVerify,
    );
    _pool[key] = created;
    return created;
  }

  /// 生成（流式）。
  Stream<GenerationChunk> stream(GenerationRequest request) {
    final adapter = adapterFor(request.connection.backend);
    return adapter.generate(request, _clientFor(request.connection)).handleError((Object e) {
      if (e is BackendException) throw e;
      throw BackendException(e.toString());
    });
  }

  Future<String> complete(GenerationRequest request) {
    final adapter = adapterFor(request.connection.backend);
    return adapter.generateOnce(request, _clientFor(request.connection));
  }

  Future<List<String>> listModels(ConnectionProfile connection) {
    final adapter = adapterFor(connection.backend);
    return adapter.listModels(connection, _clientFor(connection));
  }

  Future<String> testConnection(ConnectionProfile connection) {
    final adapter = adapterFor(connection.backend);
    return adapter.testConnection(connection, _clientFor(connection));
  }

  void dispose() {
    for (final client in _pool.values) {
      client.close();
    }
    _pool.clear();
    _injected?.close();
  }
}
