import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/prompt/prompt_builder.dart';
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

    test('没闭合的块也不留在正文里', () {
      // 流结束后仍未闭合，说明模型输出被截断。这种残块不能进对话，
      // 否则下次拼提示词时会被当成正文再发给模型。
      const raw = '我说句话。\n<tool name="web_search">{"query":"x"}';
      final parsed = parseToolCalls(raw);
      expect(parsed.calls, isEmpty);
      expect(parsed.text.contains('<tool'), isFalse);
      expect(parsed.text.contains('我说句话'), isTrue);
    });
  });

  group('流式渲染：工具块不能漏到气泡里', () {
    // 这是「调用工具的 JSON 在对话框闪一下」的直接回归。
    // 模型逐 token 吐字，工具块在被解析之前会经过几十个中间状态，
    // 每一个都不能让用户看到内部 JSON。
    const full = '好的，我查一下。\n'
        '<tool name="web_search">\n'
        '{"query": "巴黎协定 目标", "limit": 3}\n'
        '</tool>\n'
        '稍等。';

    test('完整文本：块被剥掉，前后正文保留', () {
      final shown = stripToolBlocksForDisplay(full);
      expect(shown.contains('<tool'), isFalse);
      expect(shown.contains('query'), isFalse);
      expect(shown.contains('巴黎协定'), isFalse);
      expect(shown.contains('好的，我查一下'), isTrue);
      expect(shown.contains('稍等'), isTrue);
    });

    test('逐字符流式：任何中间状态都不露出内部 JSON', () {
      // 模拟最坏情况——一次只来一个字符
      for (var i = 1; i <= full.length; i++) {
        final shown = stripToolBlocksForDisplay(full.substring(0, i));
        expect(
          shown.contains('<tool'),
          isFalse,
          reason: '第 $i 个字符时露出了标签：${full.substring(0, i)}',
        );
        expect(
          shown.contains('query'),
          isFalse,
          reason: '第 $i 个字符时露出了参数名：${full.substring(0, i)}',
        );
        expect(
          shown.contains('巴黎协定'),
          isFalse,
          reason: '第 $i 个字符时露出了参数值：${full.substring(0, i)}',
        );
      }
    });

    test('半截起始标记也要藏住（`<`、`<to`、`<tool na`）', () {
      for (final tail in <String>['<', '<t', '<to', '<too', '<tool', '<tool ', '<tool na']) {
        expect(
          stripToolBlocksForDisplay('正文$tail').contains('<'),
          isFalse,
          reason: '半截标记 "$tail" 没被藏住',
        );
      }
      // 正文里正常的 `<` 不能误伤（比如数学式或 HTML 片段）
      expect(stripToolBlocksForDisplay('如果 a < b 就成立'), '如果 a < b 就成立');
    });

    test('多个工具块全部剥掉', () {
      const raw = 'A\n<tool name="web_search">{"query":"1"}</tool>\n'
          'B\n<tool name="github_search">{"query":"2"}</tool>\nC';
      final shown = stripToolBlocksForDisplay(raw);
      expect(shown.contains('<tool'), isFalse);
      expect(shown.contains('web_search'), isFalse);
      expect(shown.contains('github_search'), isFalse);
      for (final keep in <String>['A', 'B', 'C']) {
        expect(shown.contains(keep), isTrue);
      }
    });

    test('没有工具块时原样返回（不破坏普通文本）', () {
      const raw = '这是一段普通回复，没有任何工具调用。';
      expect(stripToolBlocksForDisplay(raw), raw);
    });

    test('空串与纯空白不炸', () {
      expect(stripToolBlocksForDisplay(''), '');
      expect(stripToolBlocksForDisplay('   '), '   ');
    });

    test('剥完只剩空白时返回空文本（界面显示「思考中」占位）', () {
      const raw = '<tool name="web_search">{"query":"x"}</tool>';
      expect(stripToolBlocksForDisplay(raw).trim(), isEmpty);
    });

    test('剥完不留多余空行', () {
      const raw = '上面\n\n<tool name="web_search">{"query":"x"}</tool>\n\n下面';
      final shown = stripToolBlocksForDisplay(raw);
      expect(shown.contains('\n\n\n'), isFalse);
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

    test('挑明「工具块不算出戏、优先于角色设定」', () {
      final text = buildToolInstructionsFromSpecs(<ToolSpec>[
        const ToolSpec(name: 'web_search', description: '联网搜索'),
      ]);
      // 模型不调工具，多半不是不会写格式，而是觉得查资料算出戏。
      // 这两句是整块的支点，删掉就退回「你可以调用…」的软弱版本。
      expect(text, contains('不算出戏'));
      expect(text, contains('优先级高于角色设定'));
      expect(text, contains('用户看不到'));
      expect(text, contains('不算一条消息'));
    });

    test('格式示例用真实工具名，不留中文占位符', () {
      final text = buildToolInstructionsFromSpecs(<ToolSpec>[
        const ToolSpec(
          name: 'web_search',
          description: '联网搜索',
          params: <String, String>{'query': '搜索关键词'},
        ),
      ]);
      // 占位符会被原样照抄，而解析器只认 ASCII 工具名——照抄就等于没调。
      expect(text, contains('<tool name="web_search">'));
      expect(text, contains('{"query": "…"}'));
      expect(text, isNot(contains('name="工具名"')));
    });

    test('触发条件写成清单，而不是「需要时」', () {
      final text = buildToolInstructionsFromSpecs(<ToolSpec>[
        const ToolSpec(name: 'web_search', description: '联网搜索'),
      ]);
      expect(text, contains('**必须**调用的情况'));
      expect(text, contains('天气'));
      expect(text, contains('不要用「我不知道」'));
      // 也要写清什么时候别调，否则模型会在每句闲聊后面都查一遍
      expect(text, contains('**不要**调用的情况'));
    });
  });

  group('临门提醒', () {
    test('带格式、带「用户看不见」，长度够短', () {
      final text = buildToolReminderFromSpecs(
        toolName: 'web_search',
        paramName: 'query',
      );
      expect(text, contains('<tool name="web_search">'));
      expect(text, contains('"query"'));
      expect(text, contains('</tool>'));
      expect(text, contains('用户看不见'));
      // 每轮都要发，太长就是纯烧 token
      expect(text.length, lessThan(160));
    });

    test('缺名字时退回占位符，不写半截标签', () {
      final text = buildToolReminderFromSpecs();
      expect(text, contains('<tool name="工具名">'));
      expect(text, contains('{"参数": "值"}'));
    });
  });

  group('注入位置', () {
    BuiltPromptMessage sys(String text, {String source = 's', bool isSystemPrompt = false}) =>
        BuiltPromptMessage(
          role: 'system',
          content: text,
          source: source,
          isSystemPrompt: isSystemPrompt,
        );

    BuiltPromptMessage msg(String role, String text) =>
        BuiltPromptMessage(role: role, content: text, source: 'h');

    test('说明块插在系统段末尾、历史之前', () {
      final out = injectToolMessages(
        messages: <BuiltPromptMessage>[
          sys('角色卡'),
          sys('越狱词'),
          msg('user', '在吗'),
          msg('assistant', '在。'),
        ],
        block: '## 可用工具',
        reminder: '[工具提醒]',
      );
      final blockAt = out.indexWhere((m) => m.content == '## 可用工具');
      final firstHistory = out.indexWhere((m) => m.content == '在吗');
      expect(blockAt, greaterThan(0));
      expect(blockAt, lessThan(firstHistory));
    });

    test('提醒贴在历史之后，而不是紧跟说明块', () {
      final out = injectToolMessages(
        messages: <BuiltPromptMessage>[
          sys('角色卡'),
          msg('user', '在吗'),
          msg('assistant', '在。'),
        ],
        block: '## 可用工具',
        reminder: '[工具提醒]',
      );
      // 关键：说明块离落笔隔着一整段剧情，提醒必须更靠近最后
      expect(out.last.role, 'system');
      expect(out.last.content, '[工具提醒]');
      expect(out.last.source, '工具提醒');
    });

    test('assistant prefill 必须留在最后', () {
      final out = injectToolMessages(
        messages: <BuiltPromptMessage>[
          sys('角色卡'),
          msg('user', '在吗'),
          BuiltPromptMessage(
            role: 'assistant',
            content: '她抬起头，',
            source: kPrefillSource,
          ),
        ],
        block: '## 可用工具',
        reminder: '[工具提醒]',
      );
      expect(out.last.role, 'assistant');
      expect(out.last.content, '她抬起头，');
      expect(out[out.length - 2].content, '[工具提醒]');
    });

    test('历史本来以 assistant 结尾时，提醒仍放最后', () {
      // 重新生成 / 用户还没说话时历史会以 assistant 收尾。这时候如果把
      // 最后那条 assistant 当成 prefill，提醒就插进了历史中间，
      // user 和 assistant 的配对被切开，模型会读成「用户说了句系统提示」。
      final out = injectToolMessages(
        messages: <BuiltPromptMessage>[
          sys('角色卡'),
          msg('user', '在吗'),
          msg('assistant', '在。'),
        ],
        block: '## 可用工具',
        reminder: '[工具提醒]',
      );
      expect(out.last.content, '[工具提醒]');
      expect(out[out.length - 2].content, '在。');
    });

    test('没有工具时一个字都不插', () {
      final input = <BuiltPromptMessage>[
        sys('角色卡'),
        msg('user', '在吗'),
      ];
      final out = injectToolMessages(messages: input, block: '   ', reminder: '');
      expect(out.length, input.length);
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
