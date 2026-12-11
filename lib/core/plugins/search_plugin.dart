import 'plugin_manifest.dart';

/// 内置「联网搜索」插件。
///
/// ## 它解决什么问题
///
/// 角色扮演时模型的知识停在训练截止日，问「昨天那场比赛谁赢了」只会瞎编。
/// 装上这个插件后，模型可以在需要时自己发起搜索，把结果读进上下文再回答。
///
/// ## 为什么 JS 这么薄
///
/// 发请求 + 解析 HTML 都放在宿主的 `search.web` 里（Dart 实现，有单测）。
/// 原因：QuickJS 里没有 DOMParser，用正则啃 HTML 的插件改一次页面就崩一次，
/// 而且插件代码在 `flutter test` 里跑不起来，等于完全没有回归保护。
///
/// 插件保留的职责是产品逻辑：决定搜什么、结果怎么截断、怎么讲给模型听。
///
/// ## 工具调用是异步的
///
/// `search.web` 要发网络请求，而 `callFunction` 是同步求值。所以工具函数
/// 先返回 `{pending: 槽位}`，等回调回来再 `soulforge.tool.resolve(槽位, 值)`，
/// 宿主轮询槽位取结果。这就是 `quickjs_sandbox_io.dart` 里槽位协议的用途。
Map<String, dynamic> buildSearchPluginFiles({String id = 'builtin.web_search'}) {
  final manifest = PluginManifest(
    id: id,
    name: '联网搜索',
    version: '1.3.0',
    author: 'SoulForge',
    description: '让 AI 自己上网查资料：模型在需要时调用 web_search 查网页、'
        '调用 github_search 直接搜 GitHub（走官方 API，不抓网页）。',
    homepage: 'https://tavily.com',
    tags: <String>['内置', '工具', '搜索'],
    source: PluginSource.builtin,
    permissions: <PluginPermission>[
      PluginPermission.network,
      PluginPermission.aiTools,
      PluginPermission.slashCommands,
      PluginPermission.storage,
    ],
    tools: <PluginTool>[
      PluginTool(
        name: 'web_search',
        description: '联网搜索。用于查询实时信息、新闻、事实核查、'
            '你不知道或不确定的内容。闲聊和创作不需要调用。',
        params: <PluginToolParam>[
          PluginToolParam(
            name: 'query',
            description: '搜索关键词。像用搜索引擎一样写，不要写成一句话。',
          ),
          PluginToolParam(
            name: 'limit',
            description: '返回几条结果，1-10，默认 5',
            type: 'number',
            required: false,
          ),
        ],
      ),
      PluginTool(
        name: 'github_search',
        description: '搜索 GitHub 上的仓库 / 代码 / issue / 用户。'
            '问「有没有现成的库」「这个项目怎么用」「谁做过类似的」这类问题时用它，'
            '比网页搜索准：返回星数、语言、更新时间这些硬信息。',
        params: <PluginToolParam>[
          PluginToolParam(
            name: 'query',
            description: '搜索词。可以带 GitHub 限定符，例如 '
                '`language:dart stars:>1000`、`repo:flutter/flutter`。',
          ),
          PluginToolParam(
            name: 'type',
            description: 'repositories（默认）/ code / issues / users',
            required: false,
          ),
          PluginToolParam(
            name: 'limit',
            description: '返回几条结果，1-10，默认 5',
            type: 'number',
            required: false,
          ),
        ],
      ),
    ],
    commands: <PluginCommand>[
      PluginCommand(
        name: 'search',
        description: '手动搜一条看看效果',
        usage: '/$id:search 关键词',
      ),
      PluginCommand(
        name: 'gh',
        description: '手动搜一次 GitHub',
        usage: '/$id:gh 关键词',
      ),
      PluginCommand(
        name: 'last',
        description: '查看上一次搜索结果',
        usage: '/$id:last',
      ),
    ],
  );

  final mainJs = r'''
// 联网搜索插件
//
// 依赖宿主 API：
//   search.web   —— 真正发请求 + 解析（Dart 侧实现，有单测）
//   storage.*    —— 记住上一次搜索结果
//
// 工具函数必须能「异步返回」：先 return {pending: 槽位}，
// 回调里 soulforge.tool.resolve(槽位, 结果)。

var lastResult = '';

function onLoad() {
  soulforge.api.call('tools.register', {
    name: 'web_search',
    description: '联网搜索。用于查询实时信息、新闻、事实核查、你不知道或不确定的内容。闲聊和创作不需要调用。',
    params: [
      { name: 'query', description: '搜索关键词，像用搜索引擎一样写', type: 'string', required: true },
      { name: 'limit', description: '返回几条结果，1-10，默认 5', type: 'number', required: false }
    ],
    fn: 'tool_web_search'
  });
  soulforge.api.call('tools.register', {
    name: 'github_search',
    description: '搜索 GitHub 上的仓库、代码、issue、用户。问「有没有现成的库」「这个项目怎么用」「谁做过类似的」时用它，比网页搜索准。',
    params: [
      { name: 'query', description: '搜索词，可以带 language:dart、stars:>1000、repo:owner/name 这类限定符', type: 'string', required: true },
      { name: 'type', description: 'repositories（默认）/ code / issues / users', type: 'string', required: false },
      { name: 'limit', description: '返回几条，1-10，默认 5', type: 'number', required: false }
    ],
    fn: 'tool_github_search'
  });
  soulforge.log('联网搜索工具已注册（web_search / github_search）');
}

function onUnload() {
  soulforge.log('联网搜索已卸载');
}

// 参数归一化：模型有时写 {query:...}，有时写 {input:...} 或直接给字符串
function pickQuery(args) {
  if (!args) return '';
  if (typeof args === 'string') return args.trim();
  var q = args.query || args.q || args.keyword || args.input || '';
  return ('' + q).trim();
}

function pickLimit(args) {
  var n = parseInt((args && args.limit) || 0, 10);
  if (!n || n < 1) return 5;
  if (n > 10) return 10;
  return n;
}

function formatResponse(res, query, title) {
  var head = title || '搜索';
  if (!res) return head + '失败：宿主没有返回结果';
  if (res.ok === false) return head + '失败：' + (res.error || '未知错误');
  var list = res.results || [];
  if (!list.length) return '没有找到与「' + query + '」相关的结果。';

  var out = [head + '「' + query + '」的结果：'];
  for (var i = 0; i < list.length; i++) {
    var r = list[i];
    out.push((i + 1) + '. ' + r.title);
    out.push('   ' + r.url);
    if (r.snippet) {
      var s = r.snippet;
      if (s.length > 400) s = s.substring(0, 400) + '…';
      out.push('   ' + s);
    }
  }
  return out.join('\n');
}

// ---------- AI 工具入口 ----------

function tool_web_search(args) {
  var query = pickQuery(args);
  if (!query) {
    return { text: '调用 web_search 时必须提供 query 参数。' };
  }
  var limit = pickLimit(args);
  var slot = soulforge.tool.slot();

  soulforge.api.call('search.web', { query: query, limit: limit }, function (res) {
    var text = formatResponse(res, query);
    lastResult = text;
    // 顺带存一份，方便 /last 命令和下次启动查看
    soulforge.api.call('storage.set', { key: 'lastSearch', value: { query: query, text: text } });
    soulforge.tool.resolve(slot, { text: text });
  });

  return { pending: slot };
}

// ---------- GitHub 搜索 ----------

// GitHub 的四种搜索返回字段完全不同，类型写错就是 404，
// 所以这里做一次归一化，别指望模型每次都写对。
function pickType(args) {
  var t = ((args && args.type) || '').toString().toLowerCase();
  if (t.indexOf('code') >= 0) return 'code';
  if (t.indexOf('issue') >= 0) return 'issues';
  if (t.indexOf('user') >= 0) return 'users';
  return 'repositories';
}

function tool_github_search(args) {
  var query = pickQuery(args);
  if (!query) {
    return { text: '调用 github_search 时必须提供 query 参数。' };
  }
  var limit = pickLimit(args);
  var type = pickType(args);
  var slot = soulforge.tool.slot();

  soulforge.api.call('search.github', { query: query, type: type, limit: limit }, function (res) {
    var text = formatResponse(res, query, 'GitHub 搜索');
    lastResult = text;
    soulforge.api.call('storage.set', { key: 'lastSearch', value: { query: query, text: text } });
    soulforge.tool.resolve(slot, { text: text });
  });

  return { pending: slot };
}

// ---------- 斜杠命令 ----------

// 命令函数收到的是**字符串**（工具函数收到的是对象）。
// 这里两种都接一下，免得以后宿主改了传参方式就崩。
function argText(args) {
  if (args === null || args === undefined) return '';
  if (typeof args === 'string') return args.trim();
  if (typeof args === 'object' && typeof args.args === 'string') return args.args.trim();
  return ('' + args).trim();
}

function command_search(args) {
  var query = argText(args);
  if (!query) return { text: '用法：/search 关键词' };
  var slot = soulforge.tool.slot();

  soulforge.api.call('search.web', { query: query, limit: 5 }, function (res) {
    var text = formatResponse(res, query);
    lastResult = text;
    soulforge.api.call('storage.set', { key: 'lastSearch', value: { query: query, text: text } });
    soulforge.tool.resolve(slot, { text: text });
  });

  return { pending: slot };
}

function command_gh(args) {
  var query = argText(args);
  if (!query) return { text: '用法：/gh 关键词' };
  var slot = soulforge.tool.slot();

  soulforge.api.call('search.github', { query: query, type: 'repositories', limit: 5 }, function (res) {
    var text = formatResponse(res, query, 'GitHub 搜索');
    lastResult = text;
    soulforge.api.call('storage.set', { key: 'lastSearch', value: { query: query, text: text } });
    soulforge.tool.resolve(slot, { text: text });
  });

  return { pending: slot };
}

function command_last(args) {
  return { text: lastResult || '还没有搜索过。试试 /search 关键词' };
}
''';

  return <String, dynamic>{
    'plugin.json': manifest.toJsonString(),
    'main.js': mainJs,
  };
}
