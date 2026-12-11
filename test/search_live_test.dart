import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/search/search_service.dart';

/// 真实网络冒烟：不打桩，直接打真实端点。
///
/// 默认跳过，因为 CI 环境没有外网。本地验证命令：
/// ```powershell
/// $env:SF_LIVE_SEARCH='1'; flutter test test/search_live_test.dart
/// ```
///
/// 注意用 `Platform.environment` 而不是 `String.fromEnvironment`：
/// 后者只读 `--dart-define`，**不读环境变量**，写成它会永远返回空串，
/// 表现成「设了变量还是全跳过」。
void main() {
  final live = Platform.environment['SF_LIVE_SEARCH'] == '1';

  test('Tavily 免密钥：真实请求能拿到结果', () async {
    final service = SearchService(
      configResolver: () => SearchConfig(
        backend: SearchBackend.tavily,
        timeoutSeconds: 30,
      ),
    );
    addTearDown(service.dispose);

    final res = await service.search('Flutter Windows', limit: 3);
    // ignore: avoid_print
    print('\n===== Tavily 真实返回 =====');
    // ignore: avoid_print
    print('ok=${res.ok}  backend=${res.backend.id}  '
        '耗时=${res.elapsedMs}ms  条数=${res.hits.length}');
    if (!res.ok) {
      // ignore: avoid_print
      print('error: ${res.error}');
    }
    for (final h in res.hits) {
      // ignore: avoid_print
      print('- ${h.title}\n  ${h.url}\n  ${h.snippet}');
    }
    // ignore: avoid_print
    print('===== 结束 =====\n');

    expect(res.ok, isTrue, reason: res.error);
    expect(res.hits, isNotEmpty);
    expect(res.hits.first.url, startsWith('http'));
    expect(res.hits.first.title, isNotEmpty);
  }, skip: live ? null : '需要外网：设 SF_LIVE_SEARCH=1 才跑');

  test('Bing 默认后端：真实请求能拿到结果', () async {
    final service = SearchService(
      configResolver: () => SearchConfig(
        backend: SearchBackend.bing,
        timeoutSeconds: 30,
      ),
    );
    addTearDown(service.dispose);

    final res = await service.search('Flutter Windows', limit: 3);
    // ignore: avoid_print
    print('\n===== Bing 真实返回 =====');
    // ignore: avoid_print
    print('ok=${res.ok}  耗时=${res.elapsedMs}ms  条数=${res.hits.length}');
    if (!res.ok) {
      // ignore: avoid_print
      print('error: ${res.error}');
    }
    for (final h in res.hits) {
      // ignore: avoid_print
      print('- ${h.title}\n  ${h.url}');
    }
    // ignore: avoid_print
    print('===== 结束 =====\n');

    expect(res.ok, isTrue, reason: res.error);
    expect(res.hits, isNotEmpty);
  }, skip: live ? null : '需要外网：设 SF_LIVE_SEARCH=1 才跑');

  test('连通性诊断：逐个后端报告可达性', () async {
    final report = <String>[];
    for (final backend in SearchBackendLabel.engines) {
      if (backend == SearchBackend.searxng) {
        report.add('${backend.label}: 跳过（需要实例地址）');
        continue;
      }
      final service = SearchService(
        configResolver: () => SearchConfig(
          backend: backend,
          timeoutSeconds: 12,
        ),
      );
      final res = await service.search('test', limit: 1);
      service.dispose();
      report.add('${backend.label}: '
          '${res.ok ? "OK（${res.hits.length} 条）" : "失败 - ${res.error}"}');
    }
    // ignore: avoid_print
    print('\n===== 后端连通性诊断 =====');
    for (final line in report) {
      // ignore: avoid_print
      print(line);
    }
    // ignore: avoid_print
    print('===== 结束 =====\n');
  }, skip: live ? null : '需要外网：设 SF_LIVE_SEARCH=1 才跑');
}
