import 'dart:convert';

import 'package:http/http.dart' as http;

/// 联网搜索后端。
enum SearchBackend {
  /// DuckDuckGo 的免密钥 HTML 端点。
  duckduckgo,

  /// SearXNG 实例（需要自己提供一个可用地址）。
  searxng,
}

extension SearchBackendLabel on SearchBackend {
  String get label {
    switch (this) {
      case SearchBackend.duckduckgo:
        return 'DuckDuckGo（免密钥）';
      case SearchBackend.searxng:
        return 'SearXNG 实例';
    }
  }

  String get id => name;

  static SearchBackend parse(String? raw) {
    for (final b in SearchBackend.values) {
      if (b.name == raw) return b;
    }
    return SearchBackend.duckduckgo;
  }
}

/// 搜索配置。
///
/// 存在 `AppSettings.extensionSettings['searchConfig']` 里，
/// 与生图/TTS 的配置方式保持一致。
class SearchConfig {
  SearchConfig({
    this.backend = SearchBackend.duckduckgo,
    this.searxngBaseUrl = '',
    this.language = 'zh-CN',
    this.safeSearch = true,
    this.maxResults = 5,
    this.timeoutSeconds = 15,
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

  bool get isConfigured =>
      backend == SearchBackend.duckduckgo || searxngBaseUrl.trim().isNotEmpty;

  SearchConfig copyWith({
    SearchBackend? backend,
    String? searxngBaseUrl,
    String? language,
    bool? safeSearch,
    int? maxResults,
    int? timeoutSeconds,
  }) {
    return SearchConfig(
      backend: backend ?? this.backend,
      searxngBaseUrl: searxngBaseUrl ?? this.searxngBaseUrl,
      language: language ?? this.language,
      safeSearch: safeSearch ?? this.safeSearch,
      maxResults: maxResults ?? this.maxResults,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'backend': backend.id,
        'searxngBaseUrl': searxngBaseUrl,
        'language': language,
        'safeSearch': safeSearch,
        'maxResults': maxResults,
        'timeoutSeconds': timeoutSeconds,
      };

  factory SearchConfig.fromJson(Map<String, dynamic> json) => SearchConfig(
        backend: SearchBackendLabel.parse(json['backend']?.toString()),
        searxngBaseUrl: (json['searxngBaseUrl'] ?? '').toString(),
        language: (json['language'] ?? 'zh-CN').toString(),
        safeSearch: json['safeSearch'] != false,
        maxResults: (json['maxResults'] as num?)?.toInt() ?? 5,
        timeoutSeconds: (json['timeoutSeconds'] as num?)?.toInt() ?? 15,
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
    this.backend = SearchBackend.duckduckgo,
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
        backend: backend ?? SearchBackend.duckduckgo,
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
