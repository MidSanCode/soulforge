import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/api/backend_adapter.dart';
import 'package:soulforge/core/diagnostics/app_log.dart';

void main() {
  group('describeApiError 把上游错误翻译成人话', () {
    test('401 说 Key 不对，并缀上 HTTP 码', () {
      final info = describeApiError(
        BackendException('invalid api key', statusCode: 401),
      );
      expect(info.message, contains('API Key'));
      expect(info.message, contains('HTTP 401'));
      expect(info.code, 'HTTP 401');
      expect(info.hint, isNotEmpty);
    });

    test('429 提示太频繁 / 额度用尽', () {
      final info = describeApiError(
        BackendException('rate limited', statusCode: 429),
      );
      expect(info.message, contains('频繁'));
      expect(info.code, 'HTTP 429');
    });

    test('413 建议压缩上下文', () {
      final info = describeApiError(
        BackendException('context too long', statusCode: 413),
      );
      expect(info.message, contains('上下文'));
      expect(info.hint, contains('压缩'));
    });

    test('5xx 归到「服务端的问题」', () {
      for (final status in <int>[500, 502, 503, 504]) {
        final info = describeApiError(BackendException('boom', statusCode: status));
        expect(info.message, contains('HTTP $status'));
        expect(info.hint, isNotEmpty);
      }
    });

    test('未知状态码也给得出人话，不会只剩异常字符串', () {
      final info = describeApiError(BackendException('weird', statusCode: 418));
      expect(info.message, isNotEmpty);
      expect(info.message, contains('HTTP 418'));
    });

    test('超时单独成一类', () {
      final info = describeApiError(TimeoutException('took too long'));
      expect(info.message, contains('超时'));
      expect(info.code, '超时');
    });

    test('网络错误识别成「连不上服务器」', () {
      final info = describeApiError(
        BackendException('SocketException: Failed host lookup'),
      );
      expect(info.message, contains('连不上'));
      expect(info.code, '网络');
    });

    test('原始响应体留在 detail 里，供「详情」展开', () {
      final info = describeApiError(
        BackendException('bad request', statusCode: 400, body: '{"error":"nope"}'),
      );
      expect(info.detail, contains('nope'));
    });

    test('fullMessage 会把建议接在后面', () {
      final info = describeApiError(BackendException('x', statusCode: 401));
      expect(info.fullMessage, contains(info.message));
      expect(info.fullMessage, contains(info.hint));
    });

    test('普通异常也能兜住，不会抛', () {
      final info = describeApiError(StateError('something broke'));
      expect(info.message, isNotEmpty);
      expect(info.message, contains('something broke'));
    });

    test('浏览器的跨域拦截单独认出来，不能只说「网络不通」', () {
      // Web 端被 CORS 挡住时 http 包只给这一句，用户会以为是 Key 写错了
      final info = describeApiError(
        Exception('ClientException: XMLHttpRequest error., uri=https://api.openai.com/v1/responses'),
      );
      expect(info.message, contains('跨域'));
      expect(info.code, 'CORS');
      expect(info.hint, contains('CORS 代理'));
    });

    test('被包成 BackendException 的跨域错误也能认出来', () {
      final info = describeApiError(
        BackendException('网络请求失败: ClientException: Failed to fetch'),
      );
      expect(info.code, 'CORS');
    });
  });

  group('AppLog 环形缓冲', () {
    setUp(AppLog.instance.clear);

    test('记录后能读回，revision 自增', () {
      final before = AppLog.instance.revision.value;
      AppLog.instance.info('chat', '切换为聊天模式');
      expect(AppLog.instance.entries.length, 1);
      expect(AppLog.instance.entries.first.message, '切换为聊天模式');
      expect(AppLog.instance.revision.value, greaterThan(before));
    });

    test('超过上限时丢最旧的，不是最新的', () {
      for (var i = 0; i < AppLog.maxEntries + 20; i++) {
        AppLog.instance.info('chat', '第 $i 条');
      }
      final entries = AppLog.instance.entries;
      expect(entries.length, AppLog.maxEntries);
      // 最新的那条一定还在
      expect(entries.last.message, '第 ${AppLog.maxEntries + 19} 条');
      expect(entries.any((e) => e.message == '第 0 条'), isFalse);
    });

    test('errorCount 只数 error 级', () {
      AppLog.instance.info('chat', 'a');
      AppLog.instance.warn('chat', 'b');
      AppLog.instance.error('api', 'c');
      AppLog.instance.error('api', 'd');
      expect(AppLog.instance.errorCount, 2);
    });

    test('logError 会返回翻译结果并落一条日志', () {
      final info = AppLog.instance.logError(
        'api',
        BackendException('nope', statusCode: 403),
      );
      expect(info.code, 'HTTP 403');
      final entry = AppLog.instance.entries.last;
      expect(entry.level, LogLevel.error);
      expect(entry.code, 'HTTP 403');
      expect(entry.source, 'api');
      // 原始异常字符串必须在 detail 里，排查时全靠它
      expect(entry.detail, contains('403'));
    });

    test('dump 拼成可复制的文本', () {
      AppLog.instance.info('chat', '第一条', code: 'HTTP 200');
      final text = AppLog.instance.dump();
      expect(text, contains('[信息]'));
      expect(text, contains('chat'));
      expect(text, contains('第一条'));
      expect(text, contains('HTTP 200'));
    });

    test('clear 清空并通知界面', () {
      AppLog.instance.info('chat', 'x');
      final rev = AppLog.instance.revision.value;
      AppLog.instance.clear();
      expect(AppLog.instance.entries, isEmpty);
      expect(AppLog.instance.revision.value, greaterThan(rev));
    });

    test('时间文本是 MM-dd HH:mm:ss', () {
      AppLog.instance.info('chat', 'x');
      expect(
        AppLog.instance.entries.first.timeText,
        matches(RegExp(r'^\d{2}-\d{2} \d{2}:\d{2}:\d{2}$')),
      );
    });
  });
}
