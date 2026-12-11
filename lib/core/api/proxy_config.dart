/// 渠道「高级设置」里的 HTTP 代理地址解析。
///
/// 这个文件是**纯 Dart**，不碰 `dart:io`：Web 端虽然用不上真实代理，
/// 但界面仍要能解析用户填的内容并给出提示，测试也要能在任何平台上跑。
///
/// 吃这几种写法（都是从 Clash / v2rayN 之类的客户端里直接抄来的）：
///
/// ```
/// 127.0.0.1:7890                       ← 省略协议，按 http 处理
/// http://127.0.0.1:7890
/// http://user:pass@127.0.0.1:7890      ← 需要认证的代理
/// https://proxy.example.com:8443
/// socks5://127.0.0.1:1080              ← 能解析，但桌面端跑不了
/// ```
class ProxyAddress {
  const ProxyAddress({
    required this.scheme,
    required this.host,
    required this.port,
    this.username = '',
    this.password = '',
  });

  /// `http` / `https` / `socks5` 等，一律小写。
  final String scheme;
  final String host;
  final int port;
  final String username;
  final String password;

  bool get hasAuth => username.isNotEmpty || password.isNotEmpty;

  /// Dart 的 `HttpClient.findProxy` 只认 HTTP 代理，SOCKS 得自己做握手。
  bool get isSocks => scheme.startsWith('socks');

  /// `host:port`，IPv6 会补上方括号。
  String get authority => host.contains(':') ? '[$host]:$port' : '$host:$port';

  /// 给人看的写法，**不含密码**（避免出现在日志 / 报错里）。
  String get display {
    final auth = hasAuth ? '$username:***@' : '';
    return '$scheme://$auth$authority';
  }

  /// 能直接给 `HttpClient.findProxy` 用的字符串。
  String get proxyDirective => 'PROXY $authority';

  @override
  String toString() => display;
}

/// 解析代理地址；空串或解析不出主机时返回 null。
///
/// 不抛异常：这串东西是用户手打的，输错是常态，界面自己决定怎么提示。
ProxyAddress? parseProxyAddress(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return null;

  // 去掉「http=127.0.0.1:7890」这种从别处抄来的前缀写法
  final eq = text.indexOf('=');
  if (eq > 0 && eq < 12 && !text.contains('://')) {
    text = text.substring(eq + 1).trim();
  }

  if (!text.contains('://')) text = 'http://$text';

  Uri uri;
  try {
    uri = Uri.parse(text);
  } catch (_) {
    return null;
  }
  if (uri.host.isEmpty) return null;

  final scheme = uri.scheme.toLowerCase();
  var port = uri.hasPort ? uri.port : 0;
  if (port <= 0) {
    port = scheme.startsWith('socks') ? 1080 : (scheme == 'https' ? 443 : 80);
  }
  if (port <= 0 || port > 65535) return null;

  var user = '';
  var pass = '';
  if (uri.userInfo.isNotEmpty) {
    final info = uri.userInfo;
    final colon = info.indexOf(':');
    if (colon < 0) {
      user = _decode(info);
    } else {
      user = _decode(info.substring(0, colon));
      pass = _decode(info.substring(colon + 1));
    }
  }

  return ProxyAddress(
    scheme: scheme,
    host: uri.host,
    port: port,
    username: user,
    password: pass,
  );
}

String _decode(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}
