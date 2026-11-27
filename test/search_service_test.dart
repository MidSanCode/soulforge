import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soulforge/core/search/search_service.dart';

/// DDG html 版结果页的真实骨架（截取了两个结果，含 uddg 跳转与实体）。
const String _ddgHtml = '''
<!DOCTYPE html><html><body>
<div class="result results_links results_links_deep web-result">
  <div class="links_main links_deep result__body">
    <h2 class="result__title">
      <a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fzh.wikipedia.org%2Fwiki%2FSillyTavern&amp;rut=abc123">SillyTavern &amp; 前端生态 - 维基百科</a>
    </h2>
    <a class="result__snippet" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fzh.wikipedia.org%2Fwiki%2FSillyTavern">
      一个<strong>角色扮演</strong>前端，支持角色卡与世界书。
    </a>
  </div>
</div>
<div class="result results_links results_links_deep web-result">
  <div class="links_main links_deep result__body">
    <h2 class="result__title">
      <a rel="nofollow" class="result__a" href="https://github.com/SillyTavern/SillyTavern">GitHub &#39;SillyTavern&#39;</a>
    </h2>
    <a class="result__snippet" href="https://github.com/SillyTavern/SillyTavern">
      LLM Frontend for Power Users &#x1F600;
    </a>
  </div>
</div>
</body></html>
''';

/// DDG lite 版结果页：结构更扁平，用 table 排版。
const String _ddgLite = '''
<html><body><table>
<tr><td class="result-link"><a href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa">示例 A</a></td></tr>
<tr><td class="result-snippet">这是 A 的摘要</td></tr>
<tr><td class="result-link"><a href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fb">示例 B</a></td></tr>
<tr><td class="result-snippet">这是 B 的摘要</td></tr>
</table></body></html>
''';

/// 构造一个带 UTF-8 声明的响应。
///
/// `http.Response(String, int)` 不带 charset 时按 latin1 编码 body，
/// 只要 fixture 里有中文就会直接抛 `Contains invalid characters`。
http.Response _html(String body, [int status = 200]) => http.Response(
      body,
      status,
      headers: <String, String>{'content-type': 'text/html; charset=utf-8'},
    );

void main() {
  group('解析 DuckDuckGo HTML', () {
    test('html 版：取出标题、解开 uddg 跳转、解码实体', () {
      final hits = parseDuckDuckGoHtml(_ddgHtml);
      expect(hits, hasLength(2));

      expect(hits[0].title, 'SillyTavern & 前端生态 - 维基百科');
      // 关键是取到 uddg 里的真实地址，而不是 duckduckgo.com/l/ 跳转
      expect(hits[0].url, 'https://zh.wikipedia.org/wiki/SillyTavern');
      expect(hits[0].snippet, contains('角色扮演'));

      expect(hits[1].title, "GitHub 'SillyTavern'");
      expect(hits[1].url, 'https://github.com/SillyTavern/SillyTavern');
      expect(hits[1].snippet, contains('LLM Frontend'));
    });

    test('lite 版：result-link / result-snippet 也能认', () {
      final hits = parseDuckDuckGoHtml(_ddgLite);
      expect(hits, hasLength(2));
      expect(hits[0].title, '示例 A');
      expect(hits[0].url, 'https://example.com/a');
      expect(hits[0].snippet, '这是 A 的摘要');
      expect(hits[1].url, 'https://example.com/b');
    });

    test('limit 生效', () {
      expect(parseDuckDuckGoHtml(_ddgHtml, limit: 1), hasLength(1));
    });

    test('重复链接只保留第一条', () {
      const html = '<a class="result__a" href="https://a.com/x">一</a>'
          '<a class="result__a" href="https://a.com/x">二</a>';
      final hits = parseDuckDuckGoHtml(html);
      expect(hits, hasLength(1));
      expect(hits.first.title, '一');
    });

    test('空页面 / 结构变化时返回空列表而不是抛异常', () {
      expect(parseDuckDuckGoHtml(''), isEmpty);
      expect(parseDuckDuckGoHtml('<html><body>没有结果</body></html>'), isEmpty);
    });

    test('非 http 链接（广告、javascript:）被跳过', () {
      const html = '<a class="result__a" href="javascript:void(0)">坏链接</a>'
          '<a class="result__a" href="https://good.com/">好链接</a>';
      final hits = parseDuckDuckGoHtml(html);
      expect(hits, hasLength(1));
      expect(hits.single.url, 'https://good.com/');
    });
  });

  group('解析 SearXNG JSON', () {
    test('读取 results 数组', () {
      final body = jsonEncode(<String, dynamic>{
        'query': 'flutter',
        'results': <Map<String, dynamic>>[
          <String, dynamic>{
            'title': 'Flutter <b>官网</b>',
            'url': 'https://flutter.dev',
            'content': '构建精美应用的 UI 工具包',
          },
          <String, dynamic>{
            'title': 'Dart',
            'url': 'https://dart.dev',
            'snippet': '客户端优化语言',
          },
        ],
      });
      final hits = parseSearxngJson(body);
      expect(hits, hasLength(2));
      expect(hits[0].title, 'Flutter 官网');
      expect(hits[0].snippet, '构建精美应用的 UI 工具包');
      // content 缺失时退到 snippet 字段
      expect(hits[1].snippet, '客户端优化语言');
    });

    test('缺 title 或 url 的条目被丢弃', () {
      final body = jsonEncode(<String, dynamic>{
        'results': <Map<String, dynamic>>[
          <String, dynamic>{'title': '', 'url': 'https://a.com'},
          <String, dynamic>{'title': '有标题没地址'},
          <String, dynamic>{'title': '正常', 'url': 'https://b.com'},
        ],
      });
      final hits = parseSearxngJson(body);
      expect(hits, hasLength(1));
      expect(hits.single.url, 'https://b.com');
    });

    test('非对象 / 无 results 字段时返回空列表', () {
      expect(parseSearxngJson('[]'), isEmpty);
      expect(parseSearxngJson('{"query":"x"}'), isEmpty);
    });
  });

  group('HTML 实体解码', () {
    test('常见命名实体', () {
      expect(decodeHtmlEntities('a &amp; b &lt;c&gt; &quot;d&quot;'),
          'a & b <c> "d"');
      expect(decodeHtmlEntities('it&#39;s'), "it's");
      expect(decodeHtmlEntities('x&nbsp;y'), 'x y');
    });

    test('十进制与十六进制数字实体', () {
      expect(decodeHtmlEntities('&#20320;&#22909;'), '你好');
      expect(decodeHtmlEntities('&#x4F60;&#x597D;'), '你好');
    });

    test('不含 & 时原样返回', () {
      const raw = '普通文本 without entity';
      expect(decodeHtmlEntities(raw), same(raw));
    });
  });

  group('SearchResponse 文本化', () {
    test('失败时给出错误文案', () {
      final res = SearchResponse.failure('连接超时');
      expect(res.toPlainText(), contains('连接超时'));
    });

    test('空结果时给出提示', () {
      final res = SearchResponse(ok: true, query: '不存在的词');
      expect(res.toPlainText(), contains('没有找到'));
      expect(res.toPlainText(), contains('不存在的词'));
    });

    test('正常结果按序编号并带地址', () {
      final res = SearchResponse(
        ok: true,
        query: 'flutter',
        hits: const <SearchHit>[
          SearchHit(title: '官网', url: 'https://flutter.dev', snippet: 'UI 工具包'),
          SearchHit(title: 'Dart', url: 'https://dart.dev'),
        ],
      );
      final text = res.toPlainText();
      expect(text, contains('1. 官网'));
      expect(text, contains('2. Dart'));
      expect(text, contains('https://dart.dev'));
    });

    test('超长摘要被截断', () {
      final res = SearchResponse(
        ok: true,
        query: 'q',
        hits: <SearchHit>[
          SearchHit(title: 't', url: 'https://a.com', snippet: 'x' * 900),
        ],
      );
      final text = res.toPlainText(maxSnippetChars: 100);
      expect(text, contains('…'));
      expect(text.length, lessThan(300));
    });
  });

  group('SearchConfig', () {
    test('JSON 往返', () {
      final cfg = SearchConfig(
        backend: SearchBackend.searxng,
        searxngBaseUrl: 'https://searx.be',
        language: 'en-US',
        safeSearch: false,
        maxResults: 8,
        timeoutSeconds: 20,
      );
      final back = SearchConfig.fromJson(cfg.toJson());
      expect(back.backend, SearchBackend.searxng);
      expect(back.searxngBaseUrl, 'https://searx.be');
      expect(back.language, 'en-US');
      expect(back.safeSearch, isFalse);
      expect(back.maxResults, 8);
      expect(back.timeoutSeconds, 20);
    });

    test('未知 backend 退回 DuckDuckGo', () {
      final cfg = SearchConfig.fromJson(<String, dynamic>{'backend': 'bing'});
      expect(cfg.backend, SearchBackend.duckduckgo);
    });

    test('SearXNG 未填地址时视为未配置', () {
      expect(SearchConfig(backend: SearchBackend.searxng).isConfigured, isFalse);
      expect(
        SearchConfig(backend: SearchBackend.searxng, searxngBaseUrl: '  ')
            .isConfigured,
        isFalse,
      );
      expect(SearchConfig().isConfigured, isTrue);
    });
  });

  group('SearchService 请求层', () {
    test('空搜索词直接失败，不发请求', () async {
      var called = false;
      final service = SearchService(
        configResolver: SearchConfig.new,
        client: MockClient((_) async {
          called = true;
          return http.Response('', 200);
        }),
      );
      final res = await service.search('   ');
      expect(res.ok, isFalse);
      expect(called, isFalse);
    });

    test('SearXNG 走 JSON 端点并解析', () async {
      late Uri seen;
      final service = SearchService(
        configResolver: () => SearchConfig(
          backend: SearchBackend.searxng,
          searxngBaseUrl: 'https://searx.example/',
        ),
        client: MockClient((req) async {
          seen = req.url;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'results': <Map<String, dynamic>>[
                <String, dynamic>{
                  'title': '结果一',
                  'url': 'https://one.example',
                  'content': '摘要一',
                },
              ],
            }),
            200,
            // 不给 charset 的话 http 包按 latin1 解码，中文会直接炸
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }),
      );
      final res = await service.search('测试');
      expect(res.ok, isTrue);
      expect(res.hits, hasLength(1));
      expect(res.hits.single.title, '结果一');
      // 末尾斜杠被规范化，不能出现 //search
      expect(seen.toString(), startsWith('https://searx.example/search?'));
      expect(seen.queryParameters['format'], 'json');
    });

    test('HTTP 错误被包装成失败响应而不是抛出', () async {
      final service = SearchService(
        configResolver: () => SearchConfig(
          backend: SearchBackend.searxng,
          searxngBaseUrl: 'https://searx.example',
        ),
        client: MockClient((_) async => http.Response('nope', 502)),
      );
      final res = await service.search('x');
      expect(res.ok, isFalse);
      expect(res.error, contains('502'));
    });

    test('DuckDuckGo 第一个端点失败时退回 lite 端点', () async {
      final paths = <String>[];
      final service = SearchService(
        configResolver: SearchConfig.new,
        client: MockClient((req) async {
          paths.add(req.url.host);
          if (req.url.host.startsWith('html.')) {
            return _html('boom', 500);
          }
          return _html(_ddgLite);
        }),
      );
      final res = await service.search('测试');
      expect(res.ok, isTrue);
      expect(res.hits, hasLength(2));
      expect(paths, <String>['html.duckduckgo.com', 'lite.duckduckgo.com']);
    });

    test('DuckDuckGo 请求带上 UA，否则会被返回空壳', () async {
      late Map<String, String> headers;
      final service = SearchService(
        configResolver: SearchConfig.new,
        client: MockClient((req) async {
          headers = req.headers;
          return _html(_ddgHtml);
        }),
      );
      await service.search('测试');
      expect(headers['User-Agent'], contains('Mozilla'));
    });
  });
}
