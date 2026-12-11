import 'package:http/http.dart' as http;

import 'channel_http_io.dart' if (dart.library.js_interop) 'channel_http_web.dart'
    as impl;

/// 按渠道的「高级设置」创建 HTTP 客户端。
///
/// 为什么每个渠道一个客户端而不是全局共用一个：代理和证书校验都是
/// `HttpClient` 级别的设置，改不了单个请求。共用就得在设置变化时重建，
/// 反而更麻烦，而且一个渠道配错代理会连累其他渠道。
///
/// 两个参数都为空时返回最普通的客户端，不引入额外开销。
http.Client createChannelHttpClient({
  String httpProxy = '',
  bool skipSslVerify = false,
}) =>
    impl.createChannelHttpClient(
      httpProxy: httpProxy,
      skipSslVerify: skipSslVerify,
    );

/// 当前平台是否支持「真实代理 / 跳过证书校验」。
///
/// 浏览器里这两件事都做不了（代理由浏览器 / 系统接管，证书校验无法绕过），
/// 界面据此把这两个选项灰掉并说明原因，而不是让用户填完发现没生效。
bool get channelHttpSupportsAdvanced => impl.supportsAdvanced;
