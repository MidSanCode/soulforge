import 'dart:async';

import 'package:http/http.dart' as http;

import '../models/preset.dart';
import '../models/settings.dart';
import '../prompt/prompt_builder.dart';

/// 后端返回的 token 使用统计。
class TokenUsage {
  const TokenUsage({this.promptTokens = 0, this.completionTokens = 0, this.totalTokens = 0});

  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
}

/// 一次生成请求。
class GenerationRequest {
  GenerationRequest({
    required this.messages,
    required this.connection,
    SamplerSettings? samplers,
    this.model,
    this.maxTokens,
    this.stopStrings = const <String>[],
    this.stream = true,
    this.extraBody = const <String, dynamic>{},
    this.prefixText = '',
  }) : samplers = samplers ?? SamplerSettings();

  final List<BuiltPromptMessage> messages;
  final ConnectionProfile connection;
  final SamplerSettings samplers;
  final String? model;
  final int? maxTokens;
  final List<String> stopStrings;
  bool stream;
  final Map<String, dynamic> extraBody;

  /// 续写时已存在的前缀文本。
  final String prefixText;
}

/// 流式响应事件。
class GenerationChunk {
  GenerationChunk({this.text = '', this.done = false, this.error, this.usage});

  final String text;
  final bool done;
  final String? error;
  final TokenUsage? usage;
}

/// 后端异常。
class BackendException implements Exception {
  BackendException(this.message, {this.statusCode, this.body});

  final String message;
  final int? statusCode;
  final String? body;

  @override
  String toString() {
    final code = statusCode != null ? ' [$statusCode]' : '';
    return 'BackendException$code: $message';
  }
}

/// 后端适配器基类。
abstract class BackendAdapter {
  const BackendAdapter();

  /// 发起流式生成，返回文本增量流。
  Stream<GenerationChunk> generate(GenerationRequest request, http.Client client);

  /// 非流式一次性生成。
  Future<String> generateOnce(GenerationRequest request, http.Client client);

  /// 拉取可用模型列表（部分后端支持）。
  Future<List<String>> listModels(ConnectionProfile connection, http.Client client) async => <String>[];

  /// 连通性测试。
  Future<String> testConnection(ConnectionProfile connection, http.Client client) async {
    final req = GenerationRequest(
      messages: <BuiltPromptMessage>[
        BuiltPromptMessage(role: 'user', content: 'Hi', source: 'test'),
      ],
      connection: connection,
      stream: false,
      maxTokens: 16,
    );
    final result = await generateOnce(req, client);
    return result;
  }

  Map<String, String> baseHeaders(ConnectionProfile c) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream',
    };
    if (c.apiKey.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${c.apiKey.trim()}';
    }
    headers.addAll(c.extraHeaders);
    return headers;
  }

  /// 按连接的代理设置把「真实接口地址」包一层。
  ///
  /// 网页版直连大部分厂商 API 会被浏览器的 CORS 拦掉（响应里没有
  /// `Access-Control-Allow-Origin`，请求根本没到服务端），所以需要用户
  /// 自己填一个能转发的代理。两种写法：
  ///
  /// - 带占位符：`https://cors.example.com/?url={url}`，`{url}` 会被替换成
  ///   **URL 编码后**的完整地址（allorigins / corsproxy.io 这类查询式代理）
  /// - 纯前缀：`https://cors.example.com/`，直接拼在完整地址前面
  ///   （`https://cors.example.com/https://api.openai.com/v1/...`）
  ///
  /// 留空就是直连。桌面端一般留空即可——那里没有 CORS 限制。
  Uri resolveUrl(ConnectionProfile c, Uri direct) =>
      applyProxy(c.proxyUrl, direct);

  /// [resolveUrl] 的纯函数版本，方便单测。
  static Uri applyProxy(String proxyUrl, Uri direct) {
    final proxy = proxyUrl.trim();
    if (proxy.isEmpty) return direct;

    if (proxy.contains('{url}')) {
      return Uri.parse(proxy.replaceAll('{url}', Uri.encodeComponent(direct.toString())));
    }
    if (proxy.endsWith('{raw}')) {
      return Uri.parse(proxy.replaceAll('{raw}', direct.toString()));
    }
    final base = proxy.endsWith('/') ? proxy.substring(0, proxy.length - 1) : proxy;
    return Uri.parse('$base/$direct');
  }
}
