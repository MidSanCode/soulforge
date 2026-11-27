/// 一次 HTTP 调用的描述。
///
/// 把「拼请求」与「发请求」分开，是为了让引擎可以被单测：
/// 断言 URL / 头 / body 不需要真的联网，也不需要 mock 整个 client。
class HttpCall {
  const HttpCall({required this.uri, required this.headers, required this.body});

  final Uri uri;
  final Map<String, String> headers;
  final String body;
}
