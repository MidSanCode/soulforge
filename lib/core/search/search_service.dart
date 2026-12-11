import 'dart:convert';

import 'package:http/http.dart' as http;

/// 联网搜索后端。
enum SearchBackend {
  /// DuckDuckGo 的免密钥 HTML 端点。
  ///
  /// 注意：**部分网络环境下 html.duckduckgo.com 完全不可达**
  /// （国内尤其明显，TCP 都连不上）。所以它不再是默认后端。
  duckduckgo,

  /// SearXNG 实例（需要自己提供一个可用地址）。
  searxng,

  /// Bing 的免密钥 RSS 输出。**默认后端**。
  bing,

  /// Tavily 的搜索 API。
  ///
  /// 两种模式共用一个端点：
  /// - **免密钥**（默认）：只带 `X-Tavily-Access-Mode: keyless` 请求头，
  ///   不注册、不填 key 就能用，有速率限制；
  /// - **带 key**：填了 token 就自动走账号额度（1000 次/月，100 RPM）。
  ///
  /// 两者的响应结构**完全一致**，所以解析代码只有一份。
  tavily,

  /// GitHub 的官方 REST 搜索接口。
  ///
  /// 它不是「网页搜索引擎」，放在同一个枚举里只是为了复用 [SearchResponse]
  /// 和错误处理；界面上的引擎下拉框用 [SearchBackendLabel.engines] 把它排除。
  github,
}

extension SearchBackendLabel on SearchBackend {
  String get label {
    switch (this) {
      case SearchBackend.duckduckgo:
        return 'DuckDuckGo（免密钥）';
      case SearchBackend.searxng:
        return 'SearXNG 实例';
      case SearchBackend.bing:
        return 'Bing（免密钥）';
      case SearchBackend.tavily:
        return 'Tavily（免密钥 / 可选 key）';
      case SearchBackend.github:
        return 'GitHub API';
    }
  }

  /// 一句话说明「这个后端需要什么」。
  ///
  /// 设置页直接显示，省得用户切过去才发现要填地址或 token。
  String get requirementHint {
    switch (this) {
      case SearchBackend.duckduckgo:
        return '不需要配置。但部分网络环境下这个域名连不上，失败时换个后端试试。';
      case SearchBackend.searxng:
        return '需要填一个开了 JSON 输出的实例地址。';
      case SearchBackend.bing:
        return '不需要配置。走 RSS 端点，最稳的免密钥选择。';
      case SearchBackend.tavily:
        return '不需要配置就能用（免密钥，有限速）。'
            '想要更高额度可在设置里填免费 key（1000 次/月）。';
      case SearchBackend.github:
        return '搜索仓库与代码。代码搜索必须填 token。';
    }
  }

  String get id => name;

  /// 能当「网页搜索引擎」用的后端。
  ///
  /// GitHub 搜的是代码和仓库，不能拿来搜网页，所以不进下拉框。
  static List<SearchBackend> get engines => SearchBackend.values
      .where((b) => b != SearchBackend.github)
      .toList(growable: false);

  static SearchBackend parse(String? raw) {
    for (final b in SearchBackend.values) {
      if (b.name == raw) return b;
    }
    return defaultBackend;
  }

  /// 没有配置过的用户默认用 Bing。
  ///
  /// 为什么不是 DuckDuckGo：它在部分网络环境（含国内）连 TCP 都建不起来，
  /// 表现成「搜索一直失败」，用户会以为是功能坏了。Bing 的 RSS 端点
  /// 实测可达性最好，且同样免密钥。
  static const SearchBackend defaultBackend = SearchBackend.bing;
}

/// 搜索配置。
///
/// 存在 `AppSettings.extensionSettings['searchConfig']` 里，
/// 与生图/TTS 的配置方式保持一致。
class SearchConfig {
  SearchConfig({
    this.backend = SearchBackendLabel.defaultBackend,
    this.searxngBaseUrl = '',
    this.language = 'zh-CN',
    this.safeSearch = true,
    this.maxResults = 5,
    this.timeoutSeconds = 15,
    this.githubToken = '',
    this.tavilyApiKey = '',
    this.tavilyMaxContentChars = 400,
  });

  SearchBackend backend;

  /// SearXNG 实例地址，例如 `https://searx.be`。
  String searxngBaseUrl;

  /// 结果语言偏好（`zh-CN` / `en-US` / 空串表示不限）。
  String language;

  bool safeSearch;

  /// 单次最多返回几条。
  int maxResults;

  int timeoutSeconds;

  /// GitHub 个人访问令牌（可选）。
  ///
  /// 不填也能搜仓库和 issue，但未登录的搜索接口只有 10 次/分钟；
  /// 代码搜索（code）必须带 token，GitHub 不接受匿名调用。
  String githubToken;

  /// Tavily 的 API key（**可选**）。
  ///
  /// 留空时走免密钥模式（`X-Tavily-Access-Mode: keyless`），零配置可用，
  /// 但有速率限制。填了就走账号额度（免费 1000 次/月）。
  /// 两种模式的响应结构完全一致，所以留空不需要任何额外处理。
  String tavilyApiKey;

  /// Tavily 的 `content` 字段最多截多少字给模型看。
  ///
  /// Tavily 返回的是**完整正文**，不是摘要。全塞进上下文会吃掉大量 token，
  /// 而搜索工具的输出最终是进提示词的。400 是默认值（跟其他后端的
  /// snippet 截断保持一致），嫌短可以在设置里调大。
  int tavilyMaxContentChars;

  bool get isConfigured => switch (backend) {
        SearchBackend.searxng => searxngBaseUrl.trim().isNotEmpty,
        _ => true,
      };

  SearchConfig copyWith({
    SearchBackend? backend,
    String? searxngBaseUrl,
    String? language,
    bool? safeSearch,
    int? maxResults,
    int? timeoutSeconds,
    String? githubToken,
    String? tavilyApiKey,
    int? tavilyMaxContentChars,
  }) {
    return SearchConfig(
      backend: backend ?? this.backend,
      searxngBaseUrl: searxngBaseUrl ?? this.searxngBaseUrl,
      language: language ?? this.language,
      safeSearch: safeSearch ?? this.safeSearch,
      maxResults: maxResults ?? this.maxResults,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
      githubToken: githubToken ?? this.githubToken,
      tavilyApiKey: tavilyApiKey ?? this.tavilyApiKey,
      tavilyMaxContentChars: tavilyMaxContentChars ?? this.tavilyMaxContentChars,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'backend': backend.id,
        'searxngBaseUrl': searxngBaseUrl,
        'language': language,
        'safeSearch': safeSearch,
        'maxResults': maxResults,
        'timeoutSeconds': timeoutSeconds,
        'githubToken': githubToken,
        'tavilyApiKey': tavilyApiKey,
        'tavilyMaxContentChars': tavilyMaxContentChars,
      };

  factory SearchConfig.fromJson(Map<String, dynamic> json) => SearchConfig(
        backend: SearchBackendLabel.parse(json['backend']?.toString()),
        searxngBaseUrl: (json['searxngBaseUrl'] ?? '').toString(),
        language: (json['language'] ?? 'zh-CN').toString(),
        safeSearch: json['safeSearch'] != false,
        maxResults: (json['maxResults'] as num?)?.toInt() ?? 5,
        timeoutSeconds: (json['timeoutSeconds'] as num?)?.toInt() ?? 15,
        githubToken: (json['githubToken'] ?? '').toString(),
        tavilyApiKey: (json['tavilyApiKey'] ?? '').toString(),
        tavilyMaxContentChars:
            (json['tavilyMaxContentChars'] as num?)?.toInt() ?? 400,
      );
}

/// 一条搜索结果。
class SearchHit {
  const SearchHit({required this.title, required this.url, this.snippet = ''});

  final String title;
  final String url;
  final String snippet;

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'title': title, 'url': url, 'snippet': snippet};
}

/// 一次搜索的结果。
class SearchResponse {
  SearchResponse({
    required this.ok,
    this.query = '',
    this.hits = const <SearchHit>[],
    this.error = '',
    this.backend = SearchBackendLabel.defaultBackend,
    this.elapsedMs = 0,
  });

  final bool ok;
  final String query;
  final List<SearchHit> hits;
  final String error;
  final SearchBackend backend;
  final int elapsedMs;

  bool get isEmpty => hits.isEmpty;

  /// 给模型看的纯文本。工具返回的就是它。
  String toPlainText({int maxSnippetChars = 400}) {
    if (!ok) return '搜索失败：$error';
    if (hits.isEmpty) return '没有找到与「$query」相关的结果。';
    final buffer = StringBuffer()..writeln('搜索「$query」的结果：');
    for (var i = 0; i < hits.length; i++) {
      final hit = hits[i];
      buffer.writeln('${i + 1}. ${hit.title}');
      buffer.writeln('   ${hit.url}');
      if (hit.snippet.isNotEmpty) {
        var snippet = hit.snippet;
        if (snippet.length > maxSnippetChars) {
          snippet = '${snippet.substring(0, maxSnippetChars)}…';
        }
        buffer.writeln('   $snippet');
      }
    }
    return buffer.toString().trimRight();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        'query': query,
        'backend': backend.id,
        'results': hits.map((h) => h.toJson()).toList(),
        if (error.isNotEmpty) 'error': error,
      };

  factory SearchResponse.failure(String error, {SearchBackend? backend}) =>
      SearchResponse(
        ok: false,
        error: error,
        backend: backend ?? SearchBackendLabel.defaultBackend,
      );
}

/// 联网搜索服务。
///
/// 为什么把 HTTP 与解析放在 Dart 而不是插件 JS 里：
/// 1. QuickJS 里没有 `DOMParser`，HTML 只能靠正则硬啃，改一次就崩一次；
/// 2. 放在 Dart 里可以被单元测试覆盖（给一段真实 HTML 断言解析结果），
///    JS 那部分只能靠手工点。
/// 插件仍然是插件：它声明工具、决定参数、组织给模型看的文本，
/// 只是把「发请求 + 解析」这件脏活交给宿主。
class SearchService {
  SearchService({
    required this.configResolver,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final SearchConfig Function() configResolver;
  final http.Client _client;

  SearchConfig get config => configResolver();

  bool get isAvailable => config.isConfigured;

  /// 执行一次搜索。
  Future<SearchResponse> search(String query, {int? limit}) async {
    final cfg = config;
    final q = query.trim();
    if (q.isEmpty) {
      return SearchResponse.failure('搜索词为空', backend: cfg.backend);
    }
    final take = (limit ?? cfg.maxResults).clamp(1, 20);
    final watch = Stopwatch()..start();

    try {
      final hits = switch (cfg.backend) {
        SearchBackend.duckduckgo => await _searchDuckDuckGo(q, cfg, take),
        SearchBackend.searxng => await _searchSearxng(q, cfg, take),
        SearchBackend.bing => await _searchBing(q, cfg, take),
        SearchBackend.tavily => await _searchTavily(q, cfg, take),
        // 后端被手工改成 github 时也让它跑起来：只搜仓库，语义最接近网页搜索。
        SearchBackend.github => await _searchGithub(q, cfg, take, 'repositories'),
      };
      watch.stop();
      return SearchResponse(
        ok: true,
        query: q,
        hits: hits,
        backend: cfg.backend,
        elapsedMs: watch.elapsedMilliseconds,
      );
    } catch (e) {
      watch.stop();
      return SearchResponse(
        ok: false,
        query: q,
        error: e.toString(),
        backend: cfg.backend,
        elapsedMs: watch.elapsedMilliseconds,
      );
    }
  }

  Future<List<SearchHit>> _searchDuckDuckGo(
    String query,
    SearchConfig cfg,
    int limit,
  ) async {
    // html.duckduckgo.com 是给「无 JS 浏览器」用的端点，返回纯静态 HTML。
    // lite 版是它的精简版，解析规则不同但更稳，作为兜底。
    final endpoints = <Uri>[
      Uri.https('html.duckduckgo.com', '/html/', <String, String>{
        'q': query,
        if (cfg.language.isNotEmpty) 'kl': cfg.language,
        if (cfg.safeSearch) 'kp': '1',
      }),
      Uri.https('lite.duckduckgo.com', '/lite/', <String, String>{
        'q': query,
        if (cfg.language.isNotEmpty) 'kl': cfg.language,
        if (cfg.safeSearch) 'kp': '1',
      }),
    ];

    Object? lastError;
    for (final uri in endpoints) {
      try {
        final response = await _client
            .get(uri, headers: _browserHeaders)
            .timeout(Duration(seconds: cfg.timeoutSeconds));
        if (response.statusCode != 200) {
          lastError = 'HTTP ${response.statusCode}';
          continue;
        }
        final hits = parseDuckDuckGoHtml(response.body, limit: limit);
        if (hits.isNotEmpty) return hits;
        lastError = '没有解析到结果（页面结构可能变了）';
      } catch (e) {
        lastError = e;
      }
    }
    throw StateError('DuckDuckGo 搜索失败：$lastError');
  }

  Future<List<SearchHit>> _searchSearxng(
    String query,
    SearchConfig cfg,
    int limit,
  ) async {
    final base = cfg.searxngBaseUrl.trim();
    if (base.isEmpty) throw StateError('未填写 SearXNG 实例地址');
    var root = base;
    while (root.endsWith('/')) {
      root = root.substring(0, root.length - 1);
    }
    final uri = Uri.parse('$root/search').replace(queryParameters: <String, String>{
      'q': query,
      'format': 'json',
      if (cfg.language.isNotEmpty) 'language': cfg.language,
      'safesearch': cfg.safeSearch ? '1' : '0',
    });

    final response = await _client
        .get(uri, headers: _browserHeaders)
        .timeout(Duration(seconds: cfg.timeoutSeconds));
    if (response.statusCode != 200) {
      throw StateError('SearXNG 返回 HTTP ${response.statusCode}');
    }
    return parseSearxngJson(response.body, limit: limit);
  }

  /// Bing。
  ///
  /// 走它的 RSS 输出（`format=rss`）：HTML 版整页都是 JS 壳子，正则啃不出结果，
  /// RSS 结构固定、不需要 key，解析器几十行就够。注意它会按地区 302 到
  /// `cn.bing.com`，`http` 包默认跟随重定向，所以不用自己处理。
  Future<List<SearchHit>> _searchBing(
    String query,
    SearchConfig cfg,
    int limit,
  ) async {
    final uri = Uri.https('www.bing.com', '/search', <String, String>{
      'q': query,
      'format': 'rss',
      'count': '$limit',
      if (cfg.language.isNotEmpty) 'mkt': cfg.language,
      if (cfg.safeSearch) 'adlt': 'strict',
    });

    final response = await _client
        .get(uri, headers: _browserHeaders)
        .timeout(Duration(seconds: cfg.timeoutSeconds));
    if (response.statusCode != 200) {
      throw StateError('Bing 返回 HTTP ${response.statusCode}');
    }
    // 别用 response.body：响应头没带 charset 时 `http` 会按 latin1 解码，
    // 中文标题会变成一串问号。
    final xml = utf8.decode(response.bodyBytes, allowMalformed: true);
    final hits = parseBingRss(xml, limit: limit);
    if (hits.isEmpty) {
      throw StateError('Bing 没有返回结果（搜索词太生僻，或 RSS 端点被限流了）');
    }
    return hits;
  }

  /// Tavily 搜索。
  ///
  /// 两种模式共用一个端点，靠请求头区分：
  /// - 没填 key → `X-Tavily-Access-Mode: keyless`（免注册，有限速）；
  /// - 填了 key → `Authorization: Bearer <key>`（免费 1000 次/月）。
  ///
  /// 响应结构完全一致，所以下面只写一套解析。
  /// 它返回的是**完整正文**而不是摘要，对模型更有用，但要注意 token 消耗
  /// （见 [SearchConfig.tavilyMaxContentChars]）。
  Future<List<SearchHit>> _searchTavily(
    String query,
    SearchConfig cfg,
    int limit,
  ) async {
    final key = cfg.tavilyApiKey.trim();
    final uri = Uri.https('api.tavily.com', '/search');
    final body = jsonEncode(<String, dynamic>{
      'query': query,
      'max_results': limit,
      // basic 每次 1 credit，advanced 每次 2 credit。搜索场景 basic 足够，
      // 省额度比多拿一点相关性更划算。
      'search_depth': 'basic',
      // 不要原始 HTML：raw_content 会显著变大，而且模型读不动整页。
      'include_raw_content': false,
      if (cfg.language.isNotEmpty) 'topic': 'general',
    });

    final response = await _client
        .post(
          uri,
          headers: <String, String>{
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            // 没填 key 时走免密钥模式；两者返回结构一致，解析不用分支。
            if (key.isEmpty)
              'X-Tavily-Access-Mode': 'keyless'
            else
              'Authorization': 'Bearer $key',
          },
          body: body,
        )
        .timeout(Duration(seconds: cfg.timeoutSeconds));

    final text = utf8.decode(response.bodyBytes, allowMalformed: true);

    if (response.statusCode != 200) {
      throw StateError(_tavilyError(response, text, hasKey: key.isNotEmpty));
    }

    final hits = parseTavilyJson(
      text,
      limit: limit,
      maxContentChars: cfg.tavilyMaxContentChars,
    );
    if (hits.isEmpty) {
      // 200 + 空结果不能静默返回：模型会理解成「网上确实没有」，然后开始编。
      throw StateError('Tavily 没有返回结果（搜索词太生僻，或免密钥额度被限流了）');
    }
    return hits;
  }

  /// 把 Tavily 的错误翻译成人话。
  ///
  /// 它的限流响应跟别家不一样：免密钥模式返回的是自然语言说明
  /// （官方文档明说「告诉你发生了什么、怎么继续」），所以两种都要能读。
  static String _tavilyError(
    http.Response response,
    String body, {
    required bool hasKey,
  }) {
    var message = '';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final detail = decoded['detail'];
        if (detail is Map) {
          message = (detail['error'] ?? '').toString();
        } else if (detail != null) {
          message = detail.toString();
        }
        if (message.isEmpty) message = (decoded['error'] ?? '').toString();
      }
    } catch (_) {
      // 非 JSON（网关错误页），只报状态码
    }
    // 免密钥限流有时返回纯文本说明，取前 200 字足够定位
    if (message.isEmpty && body.trim().isNotEmpty && !body.trim().startsWith('{')) {
      final flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
      message = flat.length > 200 ? '${flat.substring(0, 200)}…' : flat;
    }

    final buffer = StringBuffer('Tavily 返回 HTTP ${response.statusCode}');
    if (message.isNotEmpty) buffer.write('：$message');

    switch (response.statusCode) {
      case 401:
        buffer.write('（key 无效，检查设置里的 Tavily Key；也可以清空改用免密钥模式）');
      case 429:
        final retry = response.headers['retry-after'];
        buffer.write(hasKey
            ? '（额度或速率用完了${retry == null ? "" : "，${retry}s 后重试"}）'
            : '（免密钥模式有速率限制，等一会儿再试；'
                '想要更高额度可去 tavily.com 领一个免费 key，1000 次/月）');
      case 432:
      case 433:
        buffer.write('（账号额度已用尽）');
      case 434:
        buffer.write('（Tavily 负载高，稍后重试）');
    }
    return buffer.toString();
  }

  /// GitHub 搜索（走官方 REST API）。
  ///
  /// 为什么不直接 `web_search site:github.com`：搜索接口返回的是结构化数据
  /// （星数、语言、更新时间、issue 状态），比网页摘要准得多，也不怕改版。
  Future<SearchResponse> searchGithub(
    String query, {
    String type = 'repositories',
    int? limit,
  }) async {
    final cfg = config;
    final q = query.trim();
    if (q.isEmpty) {
      return SearchResponse.failure('搜索词为空', backend: SearchBackend.github);
    }
    final take = (limit ?? cfg.maxResults).clamp(1, 20);
    final kind = normalizeGithubType(type);
    final watch = Stopwatch()..start();
    try {
      final hits = await _searchGithub(q, cfg, take, kind);
      watch.stop();
      return SearchResponse(
        ok: true,
        query: q,
        hits: hits,
        backend: SearchBackend.github,
        elapsedMs: watch.elapsedMilliseconds,
      );
    } catch (e) {
      watch.stop();
      return SearchResponse(
        ok: false,
        query: q,
        error: e.toString(),
        backend: SearchBackend.github,
        elapsedMs: watch.elapsedMilliseconds,
      );
    }
  }

  Future<List<SearchHit>> _searchGithub(
    String query,
    SearchConfig cfg,
    int limit,
    String type,
  ) async {
    final token = cfg.githubToken.trim();
    // 代码搜索不接受匿名调用，GitHub 直接 401。与其让用户看到
    // 「HTTP 401」猜半天，不如在发请求之前就把话说清楚。
    if (type == 'code' && token.isEmpty) {
      throw StateError('GitHub 代码搜索必须带 token：去 设置 → 联网搜索 填一个（只读权限就够）');
    }

    final uri = Uri.https('api.github.com', '/search/$type', <String, String>{
      'q': query,
      'per_page': '$limit',
    });

    final response = await _client.get(uri, headers: <String, String>{
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
      'User-Agent': 'SoulForge',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    }).timeout(Duration(seconds: cfg.timeoutSeconds));

    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) {
      throw StateError(_githubError(response, body, hasToken: token.isNotEmpty));
    }
    return parseGithubJson(body, type: type, limit: limit);
  }

  static String _githubError(
    http.Response response,
    String body, {
    required bool hasToken,
  }) {
    var message = '';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) message = (decoded['message'] ?? '').toString();
    } catch (_) {
      // 非 JSON 错误页（网关 502 之类），只报状态码
    }
    final buffer = StringBuffer('GitHub 返回 HTTP ${response.statusCode}');
    if (message.isNotEmpty) buffer.write('：$message');

    if (response.statusCode == 401 || response.statusCode == 403) {
      final remaining = response.headers['x-ratelimit-remaining'];
      if (remaining == '0') {
        buffer.write(hasToken
            ? '（token 的搜索配额用完了，等一分钟再试）'
            : '（未登录的搜索接口限 10 次/分钟，填一个 token 能提高上限）');
      }
    } else if (response.statusCode == 422) {
      buffer.write('（搜索词写法有问题，GitHub 要求至少一个有效关键词）');
    }
    return buffer.toString();
  }

  static const Map<String, String> _browserHeaders = <String, String>{
    // 不带 UA 会被 DDG 直接返回一个空壳页面
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
    'Accept': 'text/html,application/json;q=0.9,*/*;q=0.8',
    'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
  };

  void dispose() => _client.close();
}

/// 全局搜索服务注册表。
///
/// 与 `ImageGenRegistry` / `SpeechServiceRegistry` 对称：
/// `main.dart` 启动时注册，插件宿主与界面共用同一个实例（共享连接池与配置）。
class SearchServiceRegistry {
  SearchServiceRegistry._();

  static final SearchServiceRegistry instance = SearchServiceRegistry._();

  SearchService? _service;

  SearchService? get service => _service;

  bool get isAvailable => _service?.isAvailable ?? false;

  void register(SearchService service) {
    _service = service;
  }
}

// ---------- 解析（纯函数，可单测） ----------

/// 解析 SearXNG 的 JSON 响应。
List<SearchHit> parseSearxngJson(String body, {int limit = 5}) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return <SearchHit>[];
  final raw = decoded['results'];
  if (raw is! List) return <SearchHit>[];

  final hits = <SearchHit>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final title = _stripTags((item['title'] ?? '').toString()).trim();
    final url = (item['url'] ?? '').toString().trim();
    final snippet = _stripTags((item['content'] ?? item['snippet'] ?? '').toString()).trim();
    if (title.isEmpty || url.isEmpty) continue;
    hits.add(SearchHit(title: title, url: url, snippet: snippet));
    if (hits.length >= limit) break;
  }
  return hits;
}

/// 解析 Bing 的 RSS 输出。
///
/// 解析 Tavily 的搜索响应。
///
/// 响应结构（两种鉴权模式完全一致）：
/// ```json
/// {
///   "query": "...",
///   "answer": null,
///   "results": [
///     {"url": "...", "title": "...", "score": 0.85, "content": "正文...", "id": "..."}
///   ],
///   "response_time": 1.2
/// }
/// ```
///
/// 两个与别家不同的点要处理好：
/// 1. `content` 是**完整正文**，不是摘要。直接塞进上下文会吃掉大量 token，
///    所以按 [maxContentChars] 截断（默认 400，与其它后端的 snippet 一致）；
/// 2. `results` 已按 `score` 排好序，不用自己再排，但要去掉空 url/title。
List<SearchHit> parseTavilyJson(
  String body, {
  int limit = 5,
  int maxContentChars = 400,
}) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return <SearchHit>[];
  final raw = decoded['results'];
  if (raw is! List) return <SearchHit>[];

  final hits = <SearchHit>[];
  final seen = <String>{};
  for (final item in raw) {
    if (item is! Map) continue;
    final url = (item['url'] ?? '').toString().trim();
    final title = (item['title'] ?? '').toString().trim();
    if (url.isEmpty || title.isEmpty) continue;
    if (!url.startsWith('http')) continue;
    // 同一 URL 出现两次没有意义（Tavily 偶尔会返回镜像页）
    if (!seen.add(url)) continue;

    var content = _cleanText((item['content'] ?? '').toString());
    if (maxContentChars > 0 && content.length > maxContentChars) {
      content = '${content.substring(0, maxContentChars)}…';
    }

    hits.add(SearchHit(
      title: title,
      url: url,
      snippet: content,
    ));
    if (hits.length >= limit) break;
  }
  return hits;
}

/// 结构就是标准 RSS 2.0：`<item>` 里 `<title>` / `<link>` / `<description>`。
/// 不引 XML 包：这几个标签用正则取足够，而且省一个依赖。
List<SearchHit> parseBingRss(String xml, {int limit = 5}) {
  final hits = <SearchHit>[];
  final seen = <String>{};
  final itemPattern = RegExp(r'<item[^>]*>([\s\S]*?)</item>', caseSensitive: false);

  for (final m in itemPattern.allMatches(xml)) {
    final body = m.group(1) ?? '';
    final title = _tagText(body, 'title');
    final link = _tagText(body, 'link');
    if (title.isEmpty || link.isEmpty) continue;
    if (!link.startsWith('http')) continue;
    if (!seen.add(link)) continue;
    hits.add(SearchHit(
      title: title,
      url: link,
      snippet: _tagText(body, 'description'),
    ));
    if (hits.length >= limit) break;
  }
  return hits;
}

/// 取一个标签的纯文本。顺手剥掉 CDATA 外壳。
String _tagText(String body, String tag) {
  final m = RegExp('<$tag[^>]*>([\\s\\S]*?)</$tag>', caseSensitive: false)
      .firstMatch(body);
  if (m == null) return '';
  var raw = m.group(1) ?? '';
  raw = raw.replaceAll('<![CDATA[', '').replaceAll(']]>', '');
  return _cleanText(raw);
}

/// 把模型/用户写的搜索类型归一化成 GitHub 的端点名。
///
/// 模型很爱写 `repo` / `code search` / `issue`，直接拼进 URL 就是 404。
String normalizeGithubType(String raw) {
  final t = raw.trim().toLowerCase();
  if (t.isEmpty) return 'repositories';
  if (t.contains('code')) return 'code';
  if (t.contains('issue')) return 'issues';
  if (t.contains('user')) return 'users';
  return 'repositories';
}

/// 解析 GitHub 搜索接口的 JSON。
///
/// 四种类型返回的字段不一样，这里统一压成 [SearchHit]：
/// 标题是「人一眼能认出这是什么」，摘要里塞星数 / 语言 / 状态这类硬信息。
List<SearchHit> parseGithubJson(
  String body, {
  String type = 'repositories',
  int limit = 5,
}) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return <SearchHit>[];
  final items = decoded['items'];
  if (items is! List) return <SearchHit>[];

  final hits = <SearchHit>[];
  for (final item in items) {
    if (item is! Map) continue;
    final hit = _githubHit(item, type);
    if (hit == null) continue;
    hits.add(hit);
    if (hits.length >= limit) break;
  }
  return hits;
}

SearchHit? _githubHit(Map item, String type) {
  final url = (item['html_url'] ?? '').toString().trim();
  if (url.isEmpty) return null;

  switch (type) {
    case 'issues':
      final title = (item['title'] ?? '').toString().trim();
      if (title.isEmpty) return null;
      final comments = item['comments'];
      return SearchHit(
        title: title,
        url: url,
        snippet: _composeSnippet(<String>[
          (item['state'] ?? '').toString(),
          _repoNameFromApiUrl((item['repository_url'] ?? '').toString()),
          if (comments is num) '$comments 条评论',
        ], (item['body'] ?? '').toString()),
      );

    case 'users':
      final login = (item['login'] ?? '').toString().trim();
      if (login.isEmpty) return null;
      final followers = item['followers'];
      return SearchHit(
        title: login,
        url: url,
        snippet: _composeSnippet(<String>[
          (item['type'] ?? '').toString(),
          if (followers is num) '$followers 关注者',
        ], ''),
      );

    case 'code':
      final name = (item['name'] ?? '').toString().trim();
      final path = (item['path'] ?? '').toString().trim();
      final title = name.isNotEmpty ? name : path;
      if (title.isEmpty) return null;
      final repo = item['repository'];
      final fullName = repo is Map ? (repo['full_name'] ?? '').toString() : '';
      return SearchHit(
        title: title,
        url: url,
        snippet: _composeSnippet(<String>[fullName, path], ''),
      );

    default:
      final fullName = (item['full_name'] ?? '').toString().trim();
      if (fullName.isEmpty) return null;
      final stars = item['stargazers_count'];
      final pushed = (item['pushed_at'] ?? '').toString();
      return SearchHit(
        title: fullName,
        url: url,
        snippet: _composeSnippet(<String>[
          if (stars is num) '★${_compactCount(stars.toInt())}',
          (item['language'] ?? '').toString(),
          if (pushed.length >= 10) '更新 ${pushed.substring(0, 10)}',
        ], (item['description'] ?? '').toString()),
      );
  }
}

/// 把若干元信息和一个描述拼成一行摘要。
String _composeSnippet(List<String> meta, String description) {
  final parts = <String>[
    for (final m in meta)
      if (m.trim().isNotEmpty) m.trim(),
  ];
  final desc = _cleanText(description);
  if (desc.isNotEmpty) {
    parts.add(desc.length > 300 ? '${desc.substring(0, 300)}…' : desc);
  }
  return parts.join(' · ');
}

/// `https://api.github.com/repos/owner/name` → `owner/name`。
String _repoNameFromApiUrl(String raw) {
  const marker = '/repos/';
  final index = raw.indexOf(marker);
  if (index < 0) return '';
  return raw.substring(index + marker.length).trim();
}

/// 12497 → `12.5k`。星数写全了会挤掉摘要的位置。
String _compactCount(int n) {
  if (n < 1000) return '$n';
  return '${(n / 1000).toStringAsFixed(1)}k';
}

/// 解析 DuckDuckGo 的 HTML 结果页（html 版与 lite 版都支持）。
///
/// 两种版式的差别不只是类名，而是**属性挂在哪一层**：
/// - html 版：类名在锚点上 ——
///   `<a class="result__a" href="//duckduckgo.com/l/?uddg=...">标题</a>`
/// - lite 版：类名在外层表格单元上，锚点是里层一个裸 `<a href>` ——
///   `<td class="result-link"><a href="...">标题</a></td>`
///
/// 所以不能只用一个正则（早先只认 `class` 在 `<a>` 上的写法，
/// lite 端点会整页解析出零条，兜底等于没有兜底）。
/// 真实 URL 藏在 `uddg` 查询参数里，需要二次解码。
List<SearchHit> parseDuckDuckGoHtml(String html, {int limit = 5}) {
  final hits = <SearchHit>[];
  final seen = <String>{};

  // 标题 + 链接。按版式各来一条，先匹配到的先算。
  final linkPatterns = <RegExp>[
    // html 版：class 在 a 上、href 在后
    RegExp(
      r'''<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>''',
      caseSensitive: false,
    ),
    // 少数镜像把 href 写在 class 前面
    RegExp(
      r'''<a[^>]*href="([^"]+)"[^>]*class="[^"]*result__a[^"]*"[^>]*>([\s\S]*?)</a>''',
      caseSensitive: false,
    ),
    // lite 版：class 在 td/div 上，锚点在里层
    RegExp(
      r'''<(?:td|div)[^>]*class="[^"]*result-link[^"]*"[^>]*>\s*<a[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>''',
      caseSensitive: false,
    ),
  ];
  final snippetPattern = RegExp(
    r'''<(?:a|td|div)[^>]*class="[^"]*result(?:__snippet|-snippet)[^"]*"[^>]*>([\s\S]*?)</(?:a|td|div)>''',
    caseSensitive: false,
  );

  final snippets = snippetPattern
      .allMatches(html)
      .map((m) => _cleanText(m.group(1) ?? ''))
      .toList();

  var index = 0;
  for (final pattern in linkPatterns) {
    for (final m in pattern.allMatches(html)) {
      final href = _unwrapDuckDuckGoUrl(m.group(1) ?? '');
      final title = _cleanText(m.group(2) ?? '');
      if (title.isEmpty || href.isEmpty) continue;
      if (!href.startsWith('http')) continue;
      // 多个版式正则可能命中同一条，按最终地址去重
      if (!seen.add(href)) continue;      hits.add(SearchHit(
        title: title,
        url: href,
        snippet: index < snippets.length ? snippets[index] : '',
      ));
      index++;
      if (hits.length >= limit) return hits;
    }
  }
  return hits;
}

/// DDG 的链接是 `//duckduckgo.com/l/?uddg=<encoded>&rut=...`，
/// 取 `uddg` 才是真正的目标地址。
String _unwrapDuckDuckGoUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return '';
  if (url.startsWith('//')) url = 'https:$url';
  final uri = Uri.tryParse(url);
  if (uri == null) return '';
  final target = uri.queryParameters['uddg'];
  if (target != null && target.isNotEmpty) return target;
  return url;
}

String _cleanText(String raw) {
  var text = raw.replaceAll(RegExp(r'<[^>]*>'), '');
  text = decodeHtmlEntities(text);
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _stripTags(String raw) => _cleanText(raw);

/// 解码常见 HTML 实体。
///
/// 不引第三方包：只需要处理 `&amp; &lt; &gt; &quot; &#39; &#x27;` 与
/// 数字实体，搜索结果的标题里不会有更复杂的东西。
String decodeHtmlEntities(String raw) {
  if (!raw.contains('&')) return raw;
  var text = raw
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ');

  // 数字实体：&#123; / &#x1F600;
  text = text.replaceAllMapped(
    RegExp(r'&#(x?)([0-9a-fA-F]+);'),
    (m) {
      final isHex = m.group(1) == 'x';
      final code = int.tryParse(m.group(2) ?? '', radix: isHex ? 16 : 10);
      if (code == null) return m.group(0)!;
      try {
        return String.fromCharCode(code);
      } catch (_) {
        return m.group(0)!;
      }
    },
  );
  return text;
}
