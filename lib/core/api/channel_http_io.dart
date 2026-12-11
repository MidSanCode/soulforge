import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'proxy_config.dart';

/// 桌面 / 移动端：真的能用代理，也真的能关掉证书校验。
const bool supportsAdvanced = true;

http.Client createChannelHttpClient({
  String httpProxy = '',
  bool skipSslVerify = false,
}) {
  final proxy = parseProxyAddress(httpProxy);
  // SOCKS 代理在这里没法用（dart:io 不支持），当作「没配代理」处理，
  // 界面上会有一句提示，不至于让人以为连上了。
  final usable = proxy != null && !proxy.isSocks;
  if (!usable && !skipSslVerify) return http.Client();

  final inner = HttpClient()
    // 只限制「连不上」的那一段。别设 idleTimeout：SSE 长连接会被误杀。
    ..connectionTimeout = const Duration(seconds: 20);

  if (skipSslVerify) {
    // 自签证书 / 公司内网 MITM 代理都会在这里挂掉，放开即可。
    inner.badCertificateCallback =
        (X509Certificate cert, String host, int port) => true;
  }

  if (usable) {
    final host = proxy.host;
    final port = proxy.port;
    // findProxy 对每个请求调用一次，这里返回固定的 HTTP 代理。
    // HTTPS 目标会自动走 CONNECT 隧道，不用我们操心。
    inner.findProxy = (Uri uri) => proxy.proxyDirective;
    if (proxy.hasAuth) {
      // realm 传空串 = 任何 realm 都带上这组凭据。
      inner.addProxyCredentials(
        host,
        port,
        '',
        HttpClientBasicCredentials(proxy.username, proxy.password),
      );
    }
  }

  return IOClient(inner);
}
