import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/prompt/tool_calls.dart';

void main() {
  group('解析工具调用', () {
    test('单个调用：解析出名字与参数，正文里不留块', () {
      const raw = '我先查一下。\n\n'
          '<tool name="web_search">\n{"query": "巴黎协定 目标"}\n</tool>\n\n'
          '然后我再回答你。';

      final parsed = parseToolCalls(raw);

      expect(parsed.calls, hasLength(1));
      expect(parsed.calls.first.name, 'web_search');
      expect(parsed.calls.first.args['query'], '巴黎协定 目标');
      expect(parsed.calls.first.parseError, isEmpty);
      expect(parsed.text.contains('<tool'), isFalse);
      expect(parsed.text.contains('我先查一下'), isTrue);
      expect(parsed.text.contains('然后我再回答你'), isTrue);
    });

    test('没有工具块时原样返回', () {
      const raw = '就是一段普通回复，没有任何工具。';
      final parsed = parseToolCalls(raw);
      expect(parsed.calls, isEmpty);
      expect(parsed.hasCalls, isFalse);
      expect(parsed.text, raw);
    });

    test('一次多个调用按出现顺序返回', () {
      const raw = '<tool name="web_search">{"query":"a"}</tool>'
          '中间的话'
          '<tool name="web_search">{"query":"b"}</tool>';
      final parsed = parseToolCalls(raw);
      expect(parsed.calls, hasLength(2));
      expect(parsed.calls[0].args['query'], 'a');
      expect(parsed.calls[1].args['query'], 'b');
      expect(parsed.text, '中间的话');
    });

    test('单引号 / 无引号 / 大写标签都能认', () {
      final cases = <String>[
        "<tool name='web_search'>{\"query\":\"x\"}</tool>",
        '<tool name=web_search>{"query":"x"}</tool>',
        '<TOOL NAME="web_search">{"query":"x"}</TOOL>',
        '<tool  name = "web_search" >{"query":"x"}</tool >',
      ];
      for (final raw in cases) {
        final parsed = parseToolCalls(raw);
        expect(parsed.calls, hasLength(1), reason: raw);
        expect(parsed.calls.first.name, 'web_search', reason: raw);
        expect(parsed.calls.first.args['query'], 'x', reason: raw);
      }
    });

    test('参数被 markdown 代码围栏包住也能解析', () {
      const raw = '<tool name="web_search">\n```json\n{"query":"围栏"}\n```\n</tool>';
      final parsed = parseToolCalls(raw);
      expect(parsed.calls.first.args['query'], '围栏');
    });

    test('参数不是 JSON 时退化成 key: value 宽松解析', () {
      const raw = '<tool name="web_search">\nquery: 宽松解析\nlimit: 3\n</tool>';
      final parsed = parseToolCalls(raw);
      final call = parsed.calls.first;
      expect(call.args['query'], '宽松解析');
      expect(call.args['limit'], '3');
      expect(call.integer('limit'), 3);
    });

    test('参数完全无法解析时记录 parseError 而不是抛异常', () {
      const raw = '<tool name="web_search">这不是参数</tool>';
      final parsed = parseToolCalls(raw);
      expect(parsed.calls, hasLength(1));
      expect(parsed.calls.first.parseError, isNotEmpty);
    });

    test('空参数体不算错误', () {
      const raw = '<tool name="ping"></tool>';
      final parsed = parseToolCalls(raw);
      expect(parsed.calls.first.parseError, isEmpty);
      expect(parsed.calls.first.hasArgs, isFalse);
    });

    test('没闭合的块不当成调用', () {
      const raw = '<tool name="web_search">{"query":"x"}';
      final parsed = parseToolCalls(raw);
      expect(parsed.calls, isEmpty);
    });
  });

  group('拼装工具说明', () {
    test('没有工具时返回空串', () {
      expect(buildToolInstructionsFromSpecs(<ToolSpec>[]), isEmpty);
    });

    test('包含工具名、说明、参数与调用格式', () {
      final text = buildToolInstructionsFromSpecs(<ToolSpec>[
        const ToolSpec(
          name: 'web_search',
          description: '联网搜索',
          params: <String, String>{'query': '搜索词'},
        ),
      ]);
      expect(text.contains('web_search'), isTrue);
      expect(text.contains('联网搜索'), isTrue);
      expect(text.contains('query'), isTrue);
      expect(text.contains('<tool name='), isTrue);
      expect(text.contains('</tool>'), isTrue);
    });
  });

  group('工具结果格式化', () {
    test('正常结果带标记包裹', () {
      final text = formatToolResultForModel(toolName: 'web_search', result: '三条结果');
      expect(text.contains('web_search'), isTrue);
      expect(text.contains('三条结果'), isTrue);
      expect(text.contains('[/工具结果]'), isTrue);
    });

    test('空结果给出占位而不是空白', () {
      final text = formatToolResultForModel(toolName: 'web_search', result: '   ');
      expect(text.contains('无结果'), isTrue);
    });

    test('超长结果被截断并标注', () {
      final text = formatToolResultForModel(
        toolName: 'web_search',
        result: 'x' * 9000,
        maxChars: 100,
      );
      expect(text.contains('已截断'), isTrue);
      expect(text.length < 400, isTrue);
    });
  });
}
