import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soulforge/core/api/channel_http.dart';
import 'package:soulforge/core/api/llm_client.dart';
import 'package:soulforge/core/api/proxy_config.dart';
import 'package:soulforge/core/models/settings.dart';

ConnectionProfile _conn({
  String httpProxy = '',
  bool skipSslVerify = false,
  String proxyUrl = '',
}) =>
    ConnectionProfile(
      id: 'c1',
      name: 'OpenAI',
      backend: ApiBackend.openai,
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
      apiKey: 'sk-test',
      proxyUrl: proxyUrl,
      httpProxy: httpProxy,
      skipSslVerify: skipSslVerify,
    );

void main() {
  group('parseProxyAddress', () {
    test('留空表示直连', () {
      expect(parseProxyAddress(''), isNull);
      expect(parseProxyAddress('   '), isNull);
    });

    test('省略协议时按 http 处理', () {
      final p = parseProxyAddress('127.0.0.1:7890')!;
      expect(p.scheme, 'http');
      expect(p.host, '127.0.0.1');
      expect(p.port, 7890);
      expect(p.proxyDirective, 'PROXY 127.0.0.1:7890');
    });

    test('带协议也能解析', () {
      final p = parseProxyAddress('http://proxy.local:8080/')!;
      expect(p.host, 'proxy.local');
      expect(p.port, 8080);
    });

    test('用户名密码会被解出来并百分号解码', () {
      final p = parseProxyAddress('http://us%40er:p%3Ass@10.0.0.2:3128')!;
      expect(p.username, 'us@er');
      expect(p.password, 'p:ss');
      expect(p.hasAuth, isTrue);
    });

    test('展示用字符串里不带密码', () {
      final p = parseProxyAddress('http://user:secret@10.0.0.2:3128')!;
      expect(p.display.contains('secret'), isFalse);
      expect(p.display, 'http://user:***@10.0.0.2:3128');
    });

    test('没写端口时按协议给默认值', () {
      expect(parseProxyAddress('http://proxy.local')!.port, 80);
      expect(parseProxyAddress('https://proxy.local')!.port, 443);
      expect(parseProxyAddress('socks5://proxy.local')!.port, 1080);
    });

    test('SOCKS 会被标记出来（桌面端用不了）', () {
      final p = parseProxyAddress('socks5://127.0.0.1:1080')!;
      expect(p.isSocks, isTrue);
      expect(p.proxyDirective, 'PROXY 127.0.0.1:1080');
    });

    test('IPv6 主机补方括号', () {
      final p = parseProxyAddress('http://[::1]:7890')!;
      expect(p.authority, '[::1]:7890');
      expect(p.proxyDirective, 'PROXY [::1]:7890');
    });

    test('从客户端里抄来的 http=host:port 也能认', () {
      final p = parseProxyAddress('http=127.0.0.1:7890')!;
      expect(p.host, '127.0.0.1');
      expect(p.port, 7890);
    });

    test('乱写的地址返回 null 而不是抛异常', () {
      expect(parseProxyAddress('http://'), isNull);
      expect(parseProxyAddress('://'), isNull);
      expect(parseProxyAddress(':7890'), isNull);
    });
  });

  group('ConnectionProfile 高级设置', () {
    test('新字段能存能读', () {
      final c = _conn(httpProxy: '127.0.0.1:7890', skipSslVerify: true);
      final back = ConnectionProfile.fromJson(
        jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>,
      );
      expect(back.httpProxy, '127.0.0.1:7890');
      expect(back.skipSslVerify, isTrue);
    });

    test('老配置没有这两个字段时用安全默认值', () {
      final back = ConnectionProfile.fromJson(<String, dynamic>{
        'id': 'c1',
        'name': 'old',
        'backend': 'openai',
      });
      expect(back.httpProxy, '');
      expect(back.skipSslVerify, isFalse);
    });

    test('copyWith 能单独改一项而不丢另一项', () {
      final c = _conn(httpProxy: '127.0.0.1:7890', skipSslVerify: true);
      final next = c.copyWith(skipSslVerify: false);
      expect(next.httpProxy, '127.0.0.1:7890');
      expect(next.skipSslVerify, isFalse);
    });

    test('httpProxy 与跨域代理是两个字段，互不影响', () {
      final c = _conn(
        httpProxy: '127.0.0.1:7890',
        proxyUrl: 'https://cors.example.com/?url={url}',
      );
      expect(c.httpProxy, '127.0.0.1:7890');
      expect(c.proxyUrl, 'https://cors.example.com/?url={url}');
    });
  });

  group('createChannelHttpClient', () {
    test('桌面端支持真实代理与跳过证书', () {
      expect(channelHttpSupportsAdvanced, isTrue);
    });

    test('没配代理时也能拿到可用客户端', () {
      final client = createChannelHttpClient();
      expect(client, isA<http.Client>());
      client.close();
    });

    test('配了代理 / 关掉证书校验不会炸', () {
      final a = createChannelHttpClient(httpProxy: '127.0.0.1:7890');
      final b = createChannelHttpClient(skipSslVerify: true);
      final c = createChannelHttpClient(
        httpProxy: 'http://user:pass@127.0.0.1:7890',
        skipSslVerify: true,
      );
      expect(a, isA<http.Client>());
      expect(b, isA<http.Client>());
      expect(c, isA<http.Client>());
      a.close();
      b.close();
      c.close();
    });

    test('注入的客户端优先，代理设置不会另建连接', () async {
      var hits = 0;
      final mock = MockClient((http.Request request) async {
        hits++;
        return http.Response(
          '{"choices":[{"message":{"content":"pong"}}]}',
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });
      final llm = LlmClient(client: mock);
      final result = await llm.testConnection(_conn(httpProxy: '127.0.0.1:7890'));
      expect(hits, 1);
      expect(result, 'pong');
      llm.dispose();
    });
  });
}
