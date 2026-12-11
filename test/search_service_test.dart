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

    test('未知 backend 退回默认后端（Bing）', () {
      final cfg = SearchConfig.fromJson(<String, dynamic>{'backend': 'google'});
      // 默认值不是 DuckDuckGo：它在部分网络环境连不上，
      // 老用户配置里出现无法识别的值时，退到最稳的那个
      expect(cfg.backend, SearchBackend.bing);
    });

    test('bing 能被认出来，且不进网页引擎下拉框', () {
      final cfg = SearchConfig.fromJson(<String, dynamic>{'backend': 'bing'});
      expect(cfg.backend, SearchBackend.bing);
      expect(SearchBackendLabel.engines, contains(SearchBackend.bing));
      expect(SearchBackendLabel.engines, isNot(contains(SearchBackend.github)));
    });

    test('Bing 免密钥，直接算已配置', () {
      expect(SearchConfig(backend: SearchBackend.bing).isConfigured, isTrue);
    });

    test('githubToken 能存能读，老配置没有这个字段也不炸', () {
      final cfg = SearchConfig(githubToken: 'ghp_x');
      final back = SearchConfig.fromJson(cfg.toJson());
      expect(back.githubToken, 'ghp_x');
      expect(
        SearchConfig.fromJson(<String, dynamic>{'backend': 'bing'}).githubToken,
        isEmpty,
      );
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

  group('解析 Bing RSS', () {
    const xml = """<?xml version="1.0" encoding="utf-8" ?>
<rss version="2.0"><channel><title>必应：flutter</title>
<item><title>Flutter - Build apps for any screen</title><link>https://flutter.dev/</link>
<description>Flutter transforms the entire app development process.</description></item>
<item><title>中文标题 &amp; 实体</title><link>https://flutter.cn/</link>
<description><![CDATA[带 <b>标签</b> 的摘要]]></description></item>
<item><title>非 http 链接</title><link>javascript:void(0)</link></item>
</channel></rss>""";

    test('取出标题、地址、摘要，并解码实体 / CDATA', () {
      final hits = parseBingRss(xml);
      expect(hits, hasLength(2));
      expect(hits[0].title, 'Flutter - Build apps for any screen');
      expect(hits[0].url, 'https://flutter.dev/');
      expect(hits[0].snippet, contains('transforms'));
      expect(hits[1].title, '中文标题 & 实体');
      // CDATA 外壳要剥掉，里面的标签要清掉
      expect(hits[1].snippet, '带 标签 的摘要');
    });

    test('limit 生效', () {
      expect(parseBingRss(xml, limit: 1), hasLength(1));
    });

    test('空响应返回空列表而不是抛异常', () {
      expect(parseBingRss(''), isEmpty);
      expect(parseBingRss('<rss><channel></channel></rss>'), isEmpty);
    });
  });

  group('解析 GitHub JSON', () {
    String repoJson() => jsonEncode(<String, dynamic>{
          'total_count': 2,
          'items': <Map<String, dynamic>>[
            <String, dynamic>{
              'full_name': 'felangel/bloc',
              'html_url': 'https://github.com/felangel/bloc',
              'description': 'A predictable state management library',
              'stargazers_count': 12497,
              'language': 'Dart',
              'pushed_at': '2026-12-01T10:00:00Z',
            },
            <String, dynamic>{
              'full_name': 'no-desc/repo',
              'html_url': 'https://github.com/no-desc/repo',
              'stargazers_count': 42,
            },
            // 没有 html_url 的条目要丢掉
            <String, dynamic>{'full_name': 'broken/repo'},
          ],
        });

    test('仓库：星数压成 k、带语言和更新时间', () {
      final hits = parseGithubJson(repoJson());
      expect(hits, hasLength(2));
      expect(hits[0].title, 'felangel/bloc');
      expect(hits[0].url, 'https://github.com/felangel/bloc');
      expect(hits[0].snippet, contains('★12.5k'));
      expect(hits[0].snippet, contains('Dart'));
      expect(hits[0].snippet, contains('更新 2026-12-01'));
      expect(hits[1].snippet, contains('★42'));
    });

    test('issue：状态、所属仓库、评论数', () {
      final body = jsonEncode(<String, dynamic>{
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'title': 'Flutter 卡在 splash',
            'html_url': 'https://github.com/a/b/issues/1',
            'state': 'open',
            'comments': 7,
            'repository_url': 'https://api.github.com/repos/a/b',
            'body': '启动后一直白屏',
          },
        ],
      });
      final hit = parseGithubJson(body, type: 'issues').single;
      expect(hit.title, 'Flutter 卡在 splash');
      expect(hit.snippet, contains('open'));
      expect(hit.snippet, contains('a/b'));
      expect(hit.snippet, contains('7 条评论'));
    });

    test('用户：登录名 + 关注者', () {
      final body = jsonEncode(<String, dynamic>{
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'login': 'torvalds',
            'html_url': 'https://github.com/torvalds',
            'type': 'User',
            'followers': 200000,
          },
        ],
      });
      final hit = parseGithubJson(body, type: 'users').single;
      expect(hit.title, 'torvalds');
      expect(hit.snippet, contains('User'));
      expect(hit.snippet, contains('200000 关注者'));
    });

    test('代码：文件名 + 仓库 + 路径', () {
      final body = jsonEncode(<String, dynamic>{
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'main.dart',
            'path': 'lib/main.dart',
            'html_url': 'https://github.com/a/b/blob/main/lib/main.dart',
            'repository': <String, dynamic>{'full_name': 'a/b'},
          },
        ],
      });
      final hit = parseGithubJson(body, type: 'code').single;
      expect(hit.title, 'main.dart');
      expect(hit.snippet, contains('a/b'));
      expect(hit.snippet, contains('lib/main.dart'));
    });

    test('结构不对时返回空列表，坏 JSON 直接抛给调用方', () {
      expect(parseGithubJson('{}'), isEmpty);
      expect(parseGithubJson('[]'), isEmpty);
      // 不是 JSON 说明对面返回了错误页，静默当成「没搜到」会让人查错方向，
      // 让它抛出去，SearchService 会包成失败响应。
      expect(() => parseGithubJson('not json'), throwsA(isA<FormatException>()));
    });

    test('类型归一化：模型写什么的都有', () {
      expect(normalizeGithubType(''), 'repositories');
      expect(normalizeGithubType('repo'), 'repositories');
      expect(normalizeGithubType('repositories'), 'repositories');
      expect(normalizeGithubType('CODE'), 'code');
      expect(normalizeGithubType('code search'), 'code');
      expect(normalizeGithubType('issue'), 'issues');
      expect(normalizeGithubType('Users'), 'users');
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
        // 默认后端已改成 Bing，测 DDG 的行为必须显式指定
        configResolver: () => SearchConfig(backend: SearchBackend.duckduckgo),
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
        configResolver: () => SearchConfig(backend: SearchBackend.duckduckgo),
        client: MockClient((req) async {
          headers = req.headers;
          return _html(_ddgHtml);
        }),
      );
      await service.search('测试');
      expect(headers['User-Agent'], contains('Mozilla'));
    });

    test('Bing 走 RSS 端点，语言和安全搜索映射到 mkt / adlt', () async {
      late Uri seen;
      const rss = '<?xml version="1.0" encoding="utf-8" ?><rss><channel>'
          '<item><title>标题一</title><link>https://one.example</link>'
          '<description>摘要一</description></item></channel></rss>';
      final service = SearchService(
        configResolver: () => SearchConfig(backend: SearchBackend.bing),
        client: MockClient((req) async {
          seen = req.url;
          return http.Response(
            rss,
            200,
            headers: <String, String>{'content-type': 'text/xml; charset=utf-8'},
          );
        }),
      );
      final res = await service.search('测试');
      expect(res.ok, isTrue);
      expect(res.hits.single.title, '标题一');
      expect(seen.host, 'www.bing.com');
      expect(seen.queryParameters['format'], 'rss');
      expect(seen.queryParameters['mkt'], 'zh-CN');
      expect(seen.queryParameters['adlt'], 'strict');
    });

    test('Bing 返回 200 但没有结果时算失败，不返回空列表糊弄模型', () async {
      final service = SearchService(
        configResolver: () => SearchConfig(backend: SearchBackend.bing),
        client: MockClient((_) async => http.Response(
              '<rss><channel></channel></rss>',
              200,
              headers: <String, String>{'content-type': 'text/xml; charset=utf-8'},
            )),
      );
      final res = await service.search('没有结果');
      expect(res.ok, isFalse);
      expect(res.error, contains('没有返回结果'));
    });

    test('GitHub：打 /search/repositories，不带 token 就没有 Authorization', () async {
      late Uri seen;
      late Map<String, String> headers;
      final service = SearchService(
        configResolver: SearchConfig.new,
        client: MockClient((req) async {
          seen = req.url;
          headers = req.headers;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'full_name': 'felangel/bloc',
                  'html_url': 'https://github.com/felangel/bloc',
                  'stargazers_count': 12497,
                },
              ],
            }),
            200,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }),
      );
      final res = await service.searchGithub('bloc', limit: 3);
      expect(res.ok, isTrue);
      expect(res.hits.single.title, 'felangel/bloc');
      expect(seen.host, 'api.github.com');
      expect(seen.path, '/search/repositories');
      expect(seen.queryParameters['per_page'], '3');
      expect(headers['Accept'], contains('github+json'));
      expect(headers.containsKey('Authorization'), isFalse);
    });

    test('GitHub：填了 token 就带 Authorization，类型走对应端点', () async {
      late Uri seen;
      late Map<String, String> headers;
      final service = SearchService(
        configResolver: () => SearchConfig(githubToken: 'ghp_test'),
        client: MockClient((req) async {
          seen = req.url;
          headers = req.headers;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'title': '一个 issue',
                  'html_url': 'https://github.com/a/b/issues/1',
                  'state': 'open',
                  'repository_url': 'https://api.github.com/repos/a/b',
                },
              ],
            }),
            200,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }),
      );
      final res = await service.searchGithub('白屏', type: 'issue');
      expect(res.ok, isTrue);
      expect(seen.path, '/search/issues');
      expect(headers['Authorization'], 'Bearer ghp_test');
      expect(res.hits.single.snippet, contains('a/b'));
    });

    test('GitHub：代码搜索没 token 时直接说清楚，不发请求', () async {
      var called = false;
      final service = SearchService(
        configResolver: SearchConfig.new,
        client: MockClient((_) async {
          called = true;
          return http.Response('{}', 200);
        }),
      );
      final res = await service.searchGithub('class Foo', type: 'code');
      expect(called, isFalse);
      expect(res.ok, isFalse);
      expect(res.error, contains('token'));
    });

    test('GitHub：403 且配额归零时提示填 token', () async {
      final service = SearchService(
        configResolver: SearchConfig.new,
        client: MockClient((_) async => http.Response(
              jsonEncode(<String, dynamic>{'message': 'API rate limit exceeded'}),
              403,
              headers: <String, String>{
                'content-type': 'application/json; charset=utf-8',
                'x-ratelimit-remaining': '0',
              },
            )),
      );
      final res = await service.searchGithub('x');
      expect(res.ok, isFalse);
      expect(res.error, contains('403'));
      expect(res.error, contains('10 次/分钟'));
    });

    test('GitHub：空搜索词直接失败，不发请求', () async {
      var called = false;
      final service = SearchService(
        configResolver: SearchConfig.new,
        client: MockClient((_) async {
          called = true;
          return http.Response('{}', 200);
        }),
      );
      final res = await service.searchGithub('   ');
      expect(res.ok, isFalse);
      expect(called, isFalse);
    });
  });

  group('解析 Tavily JSON', () {
    // 真实响应骨架（免密钥模式实测返回的字段）
    const body = '''
{
  "query": "巴黎协定 目标",
  "answer": null,
  "images": [],
  "results": [
    {
      "url": "http://baike.sogou.com/v113787401.htm",
      "title": "巴黎协定 _ 百科",
      "score": 0.8568123,
      "content": "《巴黎协定》是全球195个国家通过的气候变化协定。",
      "raw_content": null,
      "id": "3f6428-00"
    },
    {
      "url": "https://unfccc.int/process-and-meetings/the-paris-agreement",
      "title": "The Paris Agreement | UNFCCC",
      "score": 0.8102,
      "content": "The Paris Agreement is a legally binding international treaty on climate change.",
      "id": "aa11-01"
    }
  ],
  "response_time": 1.24
}
''';

    test('解析出标题、URL 与正文', () {
      final hits = parseTavilyJson(body, limit: 5);
      expect(hits, hasLength(2));
      expect(hits.first.title, '巴黎协定 _ 百科');
      expect(hits.first.url, 'http://baike.sogou.com/v113787401.htm');
      expect(hits.first.snippet, contains('195个国家'));
    });

    test('正文按 maxContentChars 截断并加省略号', () {
      final hits = parseTavilyJson(body, limit: 5, maxContentChars: 10);
      expect(hits.first.snippet.length, lessThanOrEqualTo(11)); // 10 + …
      expect(hits.first.snippet, endsWith('…'));
    });

    test('maxContentChars 为 0 表示不截断', () {
      final hits = parseTavilyJson(body, limit: 5, maxContentChars: 0);
      expect(hits.first.snippet, contains('195个国家'));
      expect(hits.first.snippet, isNot(endsWith('…')));
    });

    test('按 limit 截断', () {
      expect(parseTavilyJson(body, limit: 1), hasLength(1));
    });

    test('跳过空 url / 空 title / 非 http 的条目', () {
      final hits = parseTavilyJson(jsonEncode(<String, dynamic>{
        'results': <Map<String, dynamic>>[
          <String, dynamic>{'url': '', 'title': '空地址', 'content': 'x'},
          <String, dynamic>{'url': 'https://a.example', 'title': '', 'content': 'x'},
          <String, dynamic>{'url': 'ftp://b.example', 'title': '非 http', 'content': 'x'},
          <String, dynamic>{'url': 'https://ok.example', 'title': '有效', 'content': 'y'},
        ],
      }));
      expect(hits, hasLength(1));
      expect(hits.single.title, '有效');
    });

    test('同一 URL 去重', () {
      final hits = parseTavilyJson(jsonEncode(<String, dynamic>{
        'results': <Map<String, dynamic>>[
          <String, dynamic>{'url': 'https://same.example', 'title': 'A', 'content': ''},
          <String, dynamic>{'url': 'https://same.example', 'title': 'B', 'content': ''},
        ],
      }));
      expect(hits, hasLength(1));
      expect(hits.single.title, 'A');
    });

    test('畸形输入不抛异常，返回空列表', () {
      expect(parseTavilyJson('{}'), isEmpty);
      expect(parseTavilyJson('{"results": null}'), isEmpty);
      expect(parseTavilyJson('{"results": "不是数组"}'), isEmpty);
      expect(parseTavilyJson('[]'), isEmpty);
    });

    test('正文里的 HTML 标签与实体被清掉', () {
      final hits = parseTavilyJson(jsonEncode(<String, dynamic>{
        'results': <Map<String, dynamic>>[
          <String, dynamic>{
            'url': 'https://a.example',
            'title': 'A',
            'content': '<p>带<strong>标签</strong> &amp; 实体</p>',
          },
        ],
      }));
      expect(hits.single.snippet, isNot(contains('<p>')));
      expect(hits.single.snippet, contains('带标签'));
      expect(hits.single.snippet, contains('&'));
    });
  });

  group('Tavily 请求层', () {
    test('没填 key 时走免密钥请求头', () async {
      http.Request? seen;
      final service = SearchService(
        configResolver: () => SearchConfig(backend: SearchBackend.tavily),
        client: MockClient((req) async {
          seen = req;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'results': <Map<String, dynamic>>[
                <String, dynamic>{
                  'url': 'https://a.example',
                  'title': 'A',
                  'content': '正文',
                },
              ],
            }),
            200,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }),
      );

      final res = await service.search('测试');
      expect(res.ok, isTrue, reason: res.error);
      expect(seen!.url.toString(), 'https://api.tavily.com/search');
      expect(seen!.method, 'POST');
      expect(seen!.headers['X-Tavily-Access-Mode'], 'keyless');
      expect(seen!.headers.containsKey('Authorization'), isFalse);
    });

    test('填了 key 时走 Bearer，不再带 keyless 头', () async {
      http.Request? seen;
      final service = SearchService(
        configResolver: () => SearchConfig(
          backend: SearchBackend.tavily,
          tavilyApiKey: 'tvly-secret',
        ),
        client: MockClient((req) async {
          seen = req;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'results': <Map<String, dynamic>>[
                <String, dynamic>{
                  'url': 'https://a.example',
                  'title': 'A',
                  'content': '正文',
                },
              ],
            }),
            200,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }),
      );

      await service.search('测试');
      expect(seen!.headers['Authorization'], 'Bearer tvly-secret');
      expect(seen!.headers.containsKey('X-Tavily-Access-Mode'), isFalse);
    });

    test('请求体带上 query、max_results 与 basic 深度', () async {
      http.Request? seen;
      final service = SearchService(
        configResolver: () => SearchConfig(backend: SearchBackend.tavily),
        client: MockClient((req) async {
          seen = req;
          return http.Response(
            jsonEncode(<String, dynamic>{'results': <Map<String, dynamic>>[]}),
            200,
            headers: <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }),
      );
      await service.search('关键词', limit: 7);

      final sent = jsonDecode(seen!.body) as Map<String, dynamic>;
      expect(sent['query'], '关键词');
      expect(sent['max_results'], 7);
      // basic 每次 1 credit，advanced 2 credit —— 别偷偷用贵的
      expect(sent['search_depth'], 'basic');
      expect(sent['include_raw_content'], isFalse);
    });

    test('200 + 空结果要当失败报出来', () async {
      final service = SearchService(
        configResolver: () => SearchConfig(backend: SearchBackend.tavily),
        client: MockClient((_) async => http.Response(
              '{"results":[]}',
              200,
              headers: <String, String>{
                'content-type': 'application/json; charset=utf-8',
              },
            )),
      );
      final res = await service.search('x');
      // 静默返回空列表的话，模型会以为「网上确实没有」然后开编
      expect(res.ok, isFalse);
      expect(res.error, contains('没有返回结果'));
    });

    test('429 提示免密钥限速与领取 key 的路径', () async {
      final service = SearchService(
        configResolver: () => SearchConfig(backend: SearchBackend.tavily),
        client: MockClient((_) async => http.Response(
              '{"detail":{"error":"rate limited"}}',
              429,
              headers: <String, String>{'content-type': 'application/json'},
            )),
      );
      final res = await service.search('x');
      expect(res.ok, isFalse);
      expect(res.error, contains('429'));
      expect(res.error, contains('免密钥'));
    });

    test('429 且填了 key 时提示额度而不是免密钥', () async {
      final service = SearchService(
        configResolver: () => SearchConfig(
          backend: SearchBackend.tavily,
          tavilyApiKey: 'tvly-x',
        ),
        client: MockClient((_) async => http.Response(
              '{"detail":{"error":"rate limited"}}',
              429,
              headers: <String, String>{
                'content-type': 'application/json',
                'retry-after': '60',
              },
            )),
      );
      final res = await service.search('x');
      expect(res.ok, isFalse);
      expect(res.error, contains('额度'));
      expect(res.error, contains('60'));
    });

    test('401 提示 key 无效并可退回免密钥', () async {
      final service = SearchService(
        configResolver: () => SearchConfig(
          backend: SearchBackend.tavily,
          tavilyApiKey: 'bad',
        ),
        client: MockClient((_) async => http.Response(
              '{"detail":{"error":"invalid api key"}}',
              401,
              headers: <String, String>{'content-type': 'application/json'},
            )),
      );
      final res = await service.search('x');
      expect(res.ok, isFalse);
      expect(res.error, contains('401'));
      expect(res.error, contains('免密钥'));
    });

    test('免密钥限流返回纯文本说明时也能读出原因', () async {
      final service = SearchService(
        configResolver: () => SearchConfig(backend: SearchBackend.tavily),
        client: MockClient((_) async => http.Response(
              'Keyless rate limit reached. Sign up for a free API key to continue.',
              429,
            )),
      );
      final res = await service.search('x');
      expect(res.ok, isFalse);
      expect(res.error, contains('Keyless rate limit'));
    });

    test('正文截断长度取自配置', () async {
      final service = SearchService(
        configResolver: () => SearchConfig(
          backend: SearchBackend.tavily,
          tavilyMaxContentChars: 5,
        ),
        client: MockClient((_) async => http.Response(
              jsonEncode(<String, dynamic>{
                'results': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'url': 'https://a.example',
                    'title': 'A',
                    'content': '这是一段很长很长的正文内容',
                  },
                ],
              }),
              200,
              headers: <String, String>{
                'content-type': 'application/json; charset=utf-8',
              },
            )),
      );
      final res = await service.search('x');
      expect(res.hits.single.snippet, '这是一段很…');
    });
  });

  group('默认后端', () {
    test('未配置时默认是 Bing，不是 DuckDuckGo', () {
      // DuckDuckGo 在部分网络环境（含国内）连 TCP 都建不起来，
      // 表现成「搜索一直失败」。默认值必须是可达性最好的那个。
      expect(SearchConfig().backend, SearchBackend.bing);
      expect(SearchBackendLabel.defaultBackend, SearchBackend.bing);
    });

    test('从 JSON 读不到 backend 时也退回 Bing', () {
      final config = SearchConfig.fromJson(<String, dynamic>{});
      expect(config.backend, SearchBackend.bing);
    });

    test('无法识别的 backend 字符串退回 Bing', () {
      expect(SearchBackendLabel.parse('nonsense'), SearchBackend.bing);
      expect(SearchBackendLabel.parse(null), SearchBackend.bing);
    });

    test('Tavily 在引擎下拉框里，GitHub 不在', () {
      expect(SearchBackendLabel.engines, contains(SearchBackend.tavily));
      expect(SearchBackendLabel.engines, isNot(contains(SearchBackend.github)));
    });

    test('Tavily 免密钥也算已配置（不需要填任何东西）', () {
      final config = SearchConfig(backend: SearchBackend.tavily);
      expect(config.isConfigured, isTrue);
    });
  });

  group('SearchConfig 序列化（Tavily 字段）', () {
    test('往返保留 tavilyApiKey 与截断长度', () {
      final config = SearchConfig(
        backend: SearchBackend.tavily,
        tavilyApiKey: 'tvly-abc',
        tavilyMaxContentChars: 1500,
      );
      final back = SearchConfig.fromJson(config.toJson());
      expect(back.backend, SearchBackend.tavily);
      expect(back.tavilyApiKey, 'tvly-abc');
      expect(back.tavilyMaxContentChars, 1500);
    });

    test('老配置没有新字段时用默认值', () {
      final back = SearchConfig.fromJson(<String, dynamic>{
        'backend': 'bing',
        'maxResults': 8,
      });
      expect(back.tavilyApiKey, isEmpty);
      expect(back.tavilyMaxContentChars, 400);
      expect(back.maxResults, 8);
    });

    test('copyWith 能单独改 Tavily 字段', () {
      final base = SearchConfig();
      final updated = base.copyWith(tavilyApiKey: 'k');
      expect(updated.tavilyApiKey, 'k');
      // 其它字段不受影响
      expect(updated.backend, base.backend);
      expect(updated.tavilyMaxContentChars, base.tavilyMaxContentChars);
    });
  });
}
