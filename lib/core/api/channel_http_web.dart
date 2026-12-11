import 'package:http/http.dart' as http;

/// 浏览器里代理由系统 / 浏览器接管，证书校验无法绕过。
///
/// 所以这里只给默认客户端，界面会相应地把选项说明白。
const bool supportsAdvanced = false;

http.Client createChannelHttpClient({
  String httpProxy = '',
  bool skipSslVerify = false,
}) =>
    http.Client();
