# SoulForge 任务书

> 这份文档是给「下一个会话的我」看的交接说明。
> 读完这一页就能接着干活，不需要重新摸索项目。

**最后更新**：2026-12-10（搜索轮：Bing 后端 + GitHub API 直搜）
**当前状态**：在第四轮（移动端适配）基础上加了角色形象一键生成（AI 写提示词 +
调生图模型）与 AI 工具调用能力，并内置了联网搜索插件。
包名已统一为 `com.midsancode.soulforge`，旧数据目录自动搬迁。
仓库已推到 https://github.com/MidSanCode/soulforge（public），
GitHub Actions 覆盖 Windows/Linux/macOS/iOS/Android/Web 六平台构建与自动发布。
596 个测试通过（19 个跳过），六平台 CI 构建全部成功。
导入导出已改成「读字节」链路，Web 端可以正常导入角色 / 角色包 / 世界书 / 完整备份。

### 2026-12-10 搜索轮：Bing 后端 + GitHub API 直搜

1. **Bing 走 RSS，不啃 HTML**（`SearchBackend.bing`）
   - `bing.com/search?format=rss` 是它给阅读器用的输出：标准 RSS 2.0，
     没有 JS，也不需要 key。HTML 版整页是壳子，正则啃不出东西。
   - 会按地区 302 到 `cn.bing.com`，`http` 包默认跟随重定向，不用自己处理。
   - 两个坑见下面 82 / 83。

2. **GitHub 走官方 REST，不搜网页**（`SearchService.searchGithub`）
   - `api.github.com/search/{repositories,issues,users,code}` 返回结构化数据
     （星数、语言、更新时间、issue 状态），比网页摘要准，也不怕改版。
   - 四种类型字段完全不同，解析器统一压成 `SearchHit`：标题是「人一眼认得出
     这是什么」（`owner/name`、issue 标题、文件名），摘要塞硬信息
     （`★12.5k · Dart · 更新 2026-12-07 · 描述`）。
   - `type` 由模型给，但模型很爱写 `repo` / `code search` / `Issue`，
     `normalizeGithubType()` 先归一化——直接拼进 URL 就是 404。
   - 代码搜索必须带 token（GitHub 不接受匿名调用）。没填时**在发请求之前**
     就说清楚，而不是让用户对着 401 猜。
   - 403 且 `x-ratelimit-remaining: 0` 时提示「未登录限 10 次/分钟，填 token
     能提高上限」。

3. **枚举里加 `github`，但不进下拉框**
   - `SearchBackend` 多一个 `github`，只为复用 `SearchResponse` 和错误处理；
     `SearchBackendLabel.engines` 把它排除，网页引擎下拉框仍是 DDG / SearXNG / Bing。

4. **内置插件自动升级**（`PluginManager.upgradeBuiltinPlugins`）
   - 插件文件跟着代码走，但磁盘上还留着老版本；用户不会想到「再去插件页点一次
     安装」才能拿到 `github_search`。现在启动时比版本号，不一致就重写文件，
     授权与开关状态由 `installFromFiles` 原样保留。
   - 只升级**已经装过**的：没装说明用户还没要，不能替他装。
   - 顺序不能反：先升级再 `activateAll()`，否则先跑起老版本，新工具要等下次启动。

### 2026-12-10 工具轮：治「太入戏就不调工具」

1. **症状**：装了联网插件，模型却整段整段地编，一次工具都不调。
   - 不是格式问题——它会写 `<tool>`，只是**不觉得该写**。
   - 两个真凶：
     - 角色卡的 `postHistoryInstructions` 常写「禁止 OOC」「永远以角色身份回应」，
       和工具块直接冲突，模型一律听角色卡的；
     - 聊天模式那条「不写旁白、每条不超过 40 字、违反任何一条都算回答失败」
       把工具块也算成违规，模型于是宁可编答案。

2. **三处改动**
   - **说明块重写**（`buildToolInstructionsFromSpecs`）：开头先说「工具块是写给
     系统的命令，用户看不到，调用不算出戏」，再把「必须调用」写成具体清单
     （新闻 / 天气 / 价格 / 时间 / 数字 / 法条…），并挑明「规则优先级高于角色设定」
     「工具块不占字数、不算一条消息」。原来那句「你可以调用下列工具」等于没说。
   - **聊天模式豁免**（`kChatModeToolClause`，只在 `hasTools` 时追加）：工具块不算
     消息、不计 40 字、不违反前面任何一条。没装插件时一个字都不提——否则模型会
     开始瞎写 `<tool>` 标签。
   - **临门提醒**（`buildToolReminderFromSpecs`）：一行贴到历史之后、prefill 之前。
     说明块在系统段末尾，离落笔隔着一整段剧情，十几轮 RP 之后基本失效；这行只有
     几十个字，是模型动笔前看到的最后一条指令。示例用**真实**工具名和参数名——
     写 `工具名` 占位符会被原样照抄，解析器认不出来。

3. **注入逻辑抽成 `injectToolMessages()`**（`prompt_builder.dart`）
   - 原来藏在 `ChatRuntime._injectToolInstructions` 里，测不到。现在位置规则有测试
     兜着：说明块在系统段末尾、提醒在历史之后、prefill 永远最后。
   - prefill 靠 `kPrefillSource` 认，不靠 `role == 'assistant'`：历史本来就可能以
     assistant 结尾（重新生成 / 用户还没说话），只按 role 判断会把提醒塞进历史中间，
     把 user/assistant 的配对切开。

### 2026-12-08 渠道轮：HTTP 代理 / 跳过 SSL 证书

1. **两种「代理」不能合并**（`ConnectionProfile.proxyUrl` vs `httpProxy`）
   - `proxyUrl` 是网页版的**地址改写**：把请求地址换成转发服务的地址，
     治的是 CORS，不是网络。
   - `httpProxy` 才是真代理：走 `HttpClient.findProxy`，HTTPS 目标自动
     发 CONNECT 隧道，支持 `user:pass@host:port` 认证。
   - 字段分开是有意的：填错位置的结果都是「连不上」，但两种连不上的
     原因完全不同，合成一个输入框就没人能排查了。

2. **按渠道建客户端**（`core/api/channel_http.dart`）
   - 代理和证书校验都是 `HttpClient` 级别的设置，改不了单个请求，
     所以 `LlmClient` 按 `代理|跳过证书` 组合缓存客户端（最多留 4 个），
     同一个渠道反复对话不会反复建连接池。
   - 条件导入分平台：`channel_http_io.dart` 用 `IOClient` 包一层配好的
     `HttpClient`；`channel_http_web.dart` 直接返回默认客户端——浏览器里
     代理由系统接管、证书校验绕不过，界面上明说，而不是让人填完发现没用。
   - 两样都没配时返回最普通的 `http.Client()`，不额外建连接池。

3. **跳过证书校验**（`skipSslVerify`）
   - `badCertificateCallback => true`，给自签证书 / 公司 MITM 代理用，
     副标题写清楚「打开后不再能防中间人」。
   - 顺手把 `requestTimeoutSeconds` 搬进高级设置：这个字段一直在、也一直
     生效，但**没有界面**，而报错提示让人「去设置里把超时调大」——死循环。

4. **报错点名代理**（`ChatRuntime._fail`）
   - 配了代理还连不上，多半是代理没起 / 端口写错。网络类错误后面追加
     「当前渠道走了代理 x.x.x.x:port」，用户不用自己回忆配过什么。
   - 地址解析失败、或填了 SOCKS，编辑页当场给一行黄字，不等连接时才报。

### 2026-12-07 表现轮：Markdown / 分条发送 / 插件计数

1. **Markdown 渲染**（`ui/widgets/markdown_text.dart`，用已有的 `flutter_markdown`）
   - 两个必踩的点：`softLineBreak: true`（否则单换行被当空格，角色扮演的
     每行停顿全没了）；流式期间走纯文本（每来一个 token 重解析一次既卡、
     又会让 `**` 这种半截标记一闪一闪）。
   - 留了「无标记快路径」：`_looksLikeMarkdown()` 判断，普通消息直接
     `SelectableText`，不建整棵 Markdown 树。判断写得保守——
     `2 * 3 * 4`、`snake_case` 都不能误判成语法。
   - 点链接没有 `url_launcher`，弹窗摊开地址让用户复制：角色卡里的链接
     来源不可信，不该悄悄打开浏览器。

2. **分条发送**（`core/models/message_split.dart`）
   - 聊天模式以前把总量压到 40 字，模型只能挤出一句干巴巴的话。
     现在允许一次回 1~3 条，用 `<|split|>` 分隔，单条仍短。
   - **只做展示层拆分**：存储里还是一条 `ChatMessage`。拆成多条真消息会
     把 swipe / 重新生成 / 删除 / 压缩 / 导出全部搞乱（「删掉这一条」
     到底是哪条？swipe 归谁？）。
   - 气泡拆分在 `chat_screen` 的 itemBuilder 里做：第一条带名字和附件、
     最后一条才挂操作行。流式过程中也按分隔符切，于是「连发几条」的
     节奏在打字时就能看出来。
   - `max_tokens` 上限从 320 放宽到 640（单条仍短，总量够用）。
   - 编辑消息时原文里能看到 `<|split|>`，编辑框下面有一句解释。

3. **插件计数**（`PluginStore.scan()` / `PluginManager.installedCount`）
   - 以前 `loadAll()` 遇到坏清单只是 `continue`：磁盘上 3 个、界面显示 2 个，
     还没有任何解释。现在返回 `PluginScanResult{plugins, problems}`，
     坏目录连同原因一起报出来，插件页顶部有一张红卡片可以逐个删掉。
   - 顺手修了一个真 bug：两个目录声明**同一个 id**（旧版本用时间戳后缀
     装插件留下的）会被算成两个，界面出现两张一模一样的卡片。
     现在按 id 去重，多的那个报「重复」。
   - 计数口径统一到 `installedCount` / `enabledCount`；设置页副标题改成
     「N 个已安装 · M 个已启用（· K 个运行中）」。以前只显示「运行中」，
     开关全开却是 0 个运行中（Web 端没有 QuickJS），看着就像数目错了。
   - 两个页面都包了 `ListenableBuilder(app)`：插件可能在别处装/删，
     不监听的话回到这一页数字还是打开时的旧值。

### 2026-12-07 协议轮：Responses API / 自定义请求头 / Web 跨域代理

1. **`/v1/responses`**（`ApiBackend.openaiResponses` → `ResponsesAdapter`）
   - 不是「换个路径」那么简单：历史字段叫 `input`（没有 `messages`）、
     上限叫 `max_output_tokens`、不支持 `stop` / `frequency_penalty` /
     `seed`（传了直接 400）、流式事件是 `response.output_text.delta`
     这类长名字而不是 `choices[0].delta.content`。
   - system 消息**留在 input 里**（Responses 接受 `role: system`），
     不像 Claude 那样抽到顶层——抽出去会丢掉「模式指令紧贴历史末尾」的顺序。
   - 文本块类型按角色区分：assistant 用 `output_text`，其余用 `input_text`。
     用反了不报错，但模型会把角色历史当「用户贴的引用」，人设会漂。
   - 非流式取正文只认 `type == 'message'` 里的 `output_text`，
     否则会把 reasoning 条目的思维链当正文显示。

2. **自定义请求头**（`ConnectionProfile.extraHeaders`）
   - 这个字段一直在模型里、也一直在 `baseHeaders()` 里生效，但**没有界面**，
     等于只有改 JSON 才能用。现在连接编辑页有编辑框。
   - 解析走 `parseHeaderLines()`：`名字: 值`、`名字=值`、整段 JSON 三种写法都认
     （OpenRouter 文档给的是等号，从别处抄配置多半是 JSON）。
   - 这里填的 `Authorization` 会覆盖 API Key 生成的默认头（`addAll` 在后）。

3. **Web 跨域代理**（`ConnectionProfile.proxyUrl`）
   - 同样是「有字段、没实现」：`proxyUrl` 从来没被读过。
   - 现在 `BackendAdapter.resolveUrl()` 统一处理，六个适配器的 endpoint 和
     listModels 全部走它。三种写法：`{url}` 占位符（编码后替换）、
     `{raw}` 占位符（原样替换）、纯前缀（直接拼在完整地址前面）。
   - 浏览器被 CORS 挡住时 `http` 包只抛 `ClientException: XMLHttpRequest error.`
     ——没有状态码、没有响应体，用户会以为是 Key 填错。`describeApiError`
     现在单独认这一类，给出「去填 CORS 代理」的建议。

**已知限制**：`http` 包的 BrowserClient 在 Web 上是拿到完整响应体后才吐出流，
所以网页版的「流式输出」其实是一次性刷出来的。代理解决的是「能不能通」，
不是「能不能边生成边看」。

### 2026-12-07 多模态轮：识图 / 表情包 / 文档附件

三个需求一起做，共用一条「附件」链路（`ChatMessage.extra['attachments']`）：

1. **给识图模型发图片**
   - `PromptImage`（`core/prompt/prompt_image.dart`）存「mime + 裸 base64」，
     每个适配器各取所需：OpenAI 要 data URL、Claude 要 base64 source、
     Gemini 要 `inline_data`、Ollama 要裸 base64 数组。
   - `BuiltPromptMessage` 增加 `images`，`PromptBuilder.build(visionImages:)`
     按消息 id 挂图。图片在 build 之前读成字节（builder 是同步的），
     只取最近 4 张——一张按 800 token 估，发多了直接超窗。
   - 连接设置里加了「支持图片输入」开关（`ConnectionProfile.supportsVision`，
     claude/gemini 默认开）。**只是提示**：关掉也照发，界面给一句提醒，
     不做硬拦截——模型支持视觉但忘了勾的人比反过来的多得多。

2. **表情包**
   - `StickerService`：按「角色名 + 表情 + 外貌」写提示词调生图接口，
     配文用 `dart:ui` 的 `TextPainter` 画到图片底部（描边 + 填充），
     存到 `images/stickers/`。
   - 面板（`ui/widgets/sticker_panel.dart`）底部弹出：表情 chip 选择 +
     配文输入 + 生成按钮，下面是已生成表情的网格，点一下发出去，
     长按删除。
   - 纯表情消息**不套气泡**（表情自己有底色，再包一层像贴了张邮票）。

3. **文档附件**
   - `DocumentExtractor`：文本类（txt/md/json/csv/代码）直接 UTF-8 解码；
     docx 用 `archive` 解 `word/document.xml` 去标签；PDF 明确拒绝
     （要完整解析器，硬上只会得到乱码）；非 UTF-8 的 GBK 给
     「另存为 UTF-8」的提示而不是硬解。
   - 正文截断到 8000 字，存进 `extra['attachments'][i]['text']`，
     `PromptBuilder` 拼成 `[文档附件：名字]…[文档结束]`。
   - 气泡里是卡片（文件名 + 大小 + 行数 + 「已交给模型」），点开才看全文。

顺带修的：`PromptBuilder` 原来按「正文非空」过滤历史，纯图片消息会被整条
丢掉；`totalTokens` 原来不算图片，界面显示的上下文用量会少算几千。

### 2026-12-06 功能轮：聊天模式 / 聊天式气泡 / 日志 / 压缩上下文

四个需求一起做的，彼此有耦合（错误文案要进日志、压缩要调模型所以会失败）：

1. **聊天模式**（`ChatMode { roleplay, chat }`）
   - 存在 `chat.metadata['mode']`，**没有**加数据库列——SQLite 是显式列映射，
     加字段要写迁移，而这种「开关」类状态塞 metadata 就够（陷阱 57）。
   - 双约束：提示词里插 `kChatModeInstruction`（5 条硬规则）+ `max_tokens`
     封顶 320。**只靠提示词不行**，模型照样能吐三百字。
   - 指令插在「历史之前、system 段末尾」，不是最前面——放最前面会被几十条
     角色设定冲淡，放历史后面又会变成「事后补充」。
   - 预设里删掉 `Chat History` 条目时走兜底分支也要插（否则静默失效）。
2. **聊天工具式气泡**：左边/右边头像 + 「名字 · 时间」+ 气泡。时间每条都给
   （`formatMessageTime`：今天 `HH:mm`，今年 `MM-DD HH:mm`，往年带年份）。
   头像字节在 `ChatScreen.initState` 读一次，所有气泡共用，避免滚动时闪转圈。
3. **运行日志 + 错误通俗化**：`AppLog`（内存环形缓冲 400 条）+ `describeApiError`
   （把 `BackendException [401]` 翻成「API Key 不对或已失效（HTTP 401）」+ 建议）。
   聊天页错误条现在是「一句话 + 建议 + 详情（原始响应体）/ 查看日志」。
4. **手动压缩上下文**：`ContextCompressor` 把较早消息交给模型总结，
   原文 `hidden = true`（**不删**）+ 原位插一条 `【前情摘要】` system 消息。
   可撤销（`undo`）。摘要用独立卡片渲染，绝不能用系统消息的分割线样式。

| 检查项 | 结果 |
|---|---|
| `flutter analyze` | **No issues found**（135s，全项目） |
| `flutter test` | 459 passed, 18 skipped（本轮新增 52 个用例） |
| `flutter build web --release` | √ Built build\web（360s） |

### 2026-12-06 修复轮：角色形象设置了不显示

两个独立问题，详见陷阱 52~55：

1. **头像不刷新**（真 bug）：`CharacterAvatar` 只在名字变化时重读图片，
   换头像不刷新。现在 `bytes` / `revision` / `name` 任一变化都重载，
   列表页靠 `AppState.avatarRevisionOf(id)`（按 id 计数 + 整表代数）。
2. **非 PNG 头像保存直接抛异常**（真 bug）：`PngCardCodec.encode` 只吃 PNG，
   而选择器允许 jpg/webp、生图接口也会返回 jpg/webp。新增
   `ensurePngAvatar()` 统一转码，`_save` 补了 try/catch 与失败提示。
3. **`Failed to update ui::AXTree`**（引擎 bug）：`ReorderableListView`
   注册的自定义无障碍动作让引擎的 Windows 无障碍桥状态走岔
   （flutter#103808），之后每次语义树更新都失败。两处可拖拽列表包了
   `ExcludeSemantics` 规避。

| 检查项 | 结果 |
|---|---|
| `flutter analyze` | **No issues found** |
| `flutter test` | 407 passed, 18 skipped（新增 9 个头像用例） |

### 最终验证记录（2026-11-27 第五轮）

| 检查项 | 结果 |
|---|---|
| `flutter analyze` | **No issues found**（67s，全项目） |
| `flutter test` | 398 passed, 18 skipped（本轮新增 76 个） |
| `flutter build windows --release` | √ Built soulforge.exe（240s） |
| `flutter build web --release` | √ Built build\web（210s） |
| exe 版本信息 | CompanyName `com.midsancode` · ProductName `soulforge` |
| 工具调用解析 | 14 用例：单/多调用、围栏、坏参数、未闭合块 |
| 搜索解析 | 24 用例：DDG html/lite、uddg 解包、SearXNG、失败回退 |
| 形象提示词 | 16 用例：外貌句提取、顺序、截断、风格、负向词 |
| 命令名归一化 | 3 用例：前导斜杠、带插件前缀、空串 |
| 旧数据搬迁 | 7 用例：路径推导 4 个 + 真实文件系统搬迁 3 个 |
| 完整备份往返 | 8 用例：头像/id/对话/世界书恢复、按 id 合并、坏 JSON、中文编码 |
| 角色页布局 | 4 用例：角色库与详情弹窗在 320/360dp 不溢出 |
| CI 六平台构建 | Windows/Linux/macOS/iOS/Android/Web 全部 success |
| CI 自动发布 | Release `v1.0.0-build.7` 收齐 6 个产物（apk/zip/tar.gz/ipa） |
| `dart run tool/check_workflow.dart` | 全部通过（8 个 job） |

### 最终验证记录（2026-11-27 第四轮）

| 检查项 | 结果 |
|---|---|
| `flutter analyze` | **No issues found** |
| `flutter test` | 320 passed, 18 skipped（当轮新增 31 个） |
| `flutter build web --release` | √ Built build\web |
| `flutter build windows --release` | √ Built soulforge.exe |
| `dart run tool/probe_sqlite.dart` | sqlite 3.43.2 · WAL 生效 · 追加 1 条 3ms |
| 320dp / 360dp / 横屏 / 1280dp | 33 个布局用例全绿，无 `RenderFlex overflowed` |

---

## 1. 项目是什么

Flutter 编写的 AI 角色扮演客户端，兼容 SillyTavern 生态（角色卡 PNG/JSON、世界书、预设、正则、聊天记录）。
纯本地存储，不依赖服务端。

```
F:\exeliang\SoulForge
```

### 环境

| 项 | 值 |
|---|---|
| Flutter | 3.44.4（`F:\flutter_sdk\flutter\bin`） |
| Dart | 3.12.2 |
| pub 缓存 | `F:\flutter_pub_cache` |
| 运行目标 | Windows / Web（Android 目录存在但未验证） |

### 常用命令

```powershell
$env:Path = "F:\flutter_sdk\flutter\bin;" + $env:Path
flutter analyze            # 静态分析（应为 0 issue）
flutter test               # 全部测试
flutter build windows --release
flutter build web --release
dart run tool/probe_sqlite.dart   # 数据库自检（版本/WAL/写入耗时）
```

---

## 2. 本轮（第五轮）完成了什么：一键生成形象 + 联网搜索

三件事：角色形象一键生成（AI 写提示词 + 调生图模型）、让 AI 能调用工具、
内置一个联网搜索插件。前两件是产品功能，第三件是架构能力——
工具调用这套机制一旦立住，后面加「查天气」「读文件」都只是写个插件。

### 2.1 一键生成角色形象

入口两处，共用同一个弹窗：

- 角色编辑页头像区：`AI 生成形象` / `从文件选`
- 角色锻造页（AI 造卡）：`生成形象` / `已生成形象`

流程刻意拆成两步（提示词 → 出图），不是一键直出：

1. 打开弹窗时先用**本地规则**拼一条提示词并填进输入框；
2. 用户可以点 `AI 写提示词` 让模型读角色设定重写一遍，也可以自己改；
3. 点生成，调生图模型，拿到图后回填头像。

为什么不做成一键直出：生图按张计费，用户看不到提示词就烧钱最容易被骂；
而且模型写的第一版提示词经常需要微调（比如「不要画成小孩」）。
提示词还会存进 `card.extensions['avatarPrompt']`，风格存 `avatarStyle`，
下次打开弹窗能接着改。

生成的头像以 `forceSave: false` 落盘——头像本身就是 PNG 角色卡，
再往 `images/generated/` 存一份就是永远没人看的孤儿文件。

### 2.2 AI 写提示词，但本地有兜底

`AvatarGenerationService.suggestPrompt()` 的契约是**永不抛异常**：

| 情况 | 结果 |
|---|---|
| 没有可用的连接 | 返回本地拼的提示词，`fromModel = false` |
| 模型调用失败 | 同上，`note` 里带原因 |
| 模型返回太短（< 10 字符） | 同上，防止「一只猫」这种糊弄 |
| 正常 | 用模型的，剥掉代码围栏 / `提示词：` 前缀 / 包裹引号，只取第一行 |

本地那版（`buildAvatarPrompt`）不做语义理解，只做一件事：把设定里
**最像外貌描写**的句子挑出来。做法是按 `。！？\n；` 切句，用 60 来个
中英文外貌关键词（发/瞳/肤/裙/甲/hair/eyes/armor…）打分取前三，
保持原文顺序。命中不了就退回前两句——空着不如给点东西。

这一步的意义是**底线**：哪怕完全没配 LLM，用户点生成也总能得到一张
与设定大致相关的图，而不是一句「请先配置模型」。

### 2.3 工具调用：为什么不用原生 function calling

支持五个后端（OpenAI / Claude / Gemini / Ollama / Kobold），其中只有前三个
有 function calling，而且格式互不兼容；Ollama 各家模型支持程度不一；
Kobold 完全没有。为每个后端写一套工具协议，等于把维护成本乘五。

所以走**文本协议**：把可用工具写进系统提示词，模型输出

```xml
<tool name="web_search">{"query":"今天的汇率","limit":3}</tool>
```

宿主用正则捞出来执行。优点是一次实现全后端通用；代价是模型得「学会」
这个格式——实测大模型都能照做，小模型会漏，所以解析器要宽容：

- 单引号 / 不带引号 / 大写 `<TOOL>` 都认；
- 参数被 ` ```json ` 围栏包住也认；
- 参数不是合法 JSON 时退化成 `key: value` 逐行解析；
- 完全解析不出来就记 `parseError`，把错误喂回模型让它重试，不抛异常。

工具轮次上限 `kMaxToolRounds = 3`。再多基本是模型在绕圈。

### 2.4 异步槽位协议（这块最反直觉）

QuickJS 的 `callFunction` 是**同步求值**的，但搜索要发网络请求。
直接 `return await` 不可能，所以做了个槽位：

```js
function tool_web_search(args) {
  var slot = soulforge.tool.slot();          // 领一个号
  soulforge.api.call('search.web', {...}, function (res) {
    soulforge.tool.resolve(slot, { text: format(res) });   // 回调里填值
  });
  return { pending: slot };                  // 立刻返回，带号
}
```

宿主拿到 `{pending: slot}` 后每 50ms 轮询 `__sf_slot_take(slot)`，
拿到值或超时（30s）就结束。这套东西同时被 `invokeCommand` 和
`invokeTool` 复用（`_awaitSlotIfPending`），所以斜杠命令也能发网络请求。

返回值统一是 `{ text: '...' }`——工具的输出直接进上下文，
所以「讲给模型听」这件事在插件里就要做完，不要返回原始 JSON。

### 2.5 联网搜索：解析放在 Dart 侧

`SearchService` 支持四种网页后端：

| 后端 | 需要什么 | 说明 |
|---|---|---|
| **Bing**（默认） | 无 | 走 RSS 端点，实测可达性最好 |
| **Tavily** | 无（可选 key） | 免密钥即用；带 key 1000 次/月。返回完整正文 + 相关性评分 |
| DuckDuckGo | 无 | 部分网络环境**连 TCP 都建不起来**，所以不是默认值 |
| SearXNG | 实例地址 | 自己填，走 `/search?format=json` |

**为什么默认是 Bing 而不是 DuckDuckGo**：实测（TCP 探测 + 真实请求）
`html.duckduckgo.com` 与 `api.duckduckgo.com` 在部分网络环境下完全不可达，
表现成「搜索一直失败」，用户会以为功能坏了。

**Tavily 为什么值得加**：`POST /search` + `X-Tavily-Access-Mode: keyless`
就能用，不注册不填 key；填了 key 自动走 `Bearer`，两种模式响应结构一致，
解析只有一份代码。它返回的是**完整正文**而非摘要（按配置截断，默认 400 字），
还带 `score` 相关性评分。用 `search_depth: basic`（1 credit）而非
`advanced`（2 credit）——搜索场景没必要花双倍额度。

发请求和解析 HTML **故意放在 Dart 而不是插件 JS 里**，两个理由：

1. QuickJS 没有 `DOMParser`，用正则啃 HTML 的插件页面一改就崩；
2. 插件代码在 `flutter test` 里跑不起来（缺 QuickJS 原生库），
   放 JS 里等于零回归保护。现在各解析器都是纯函数，有 60+ 用例盯着。

DDG 的真实地址藏在 `?uddg=` 参数里，必须二次解码，否则拿到的是
`duckduckgo.com/l/?uddg=...` 这种跳转链。而且 **html 版和 lite 版的
结构不一样**：html 版类名在 `<a>` 上，lite 版类名在外层 `<td>` 上、
锚点是里层裸 `<a href>`——只写一个正则的话 lite 端点会解析出零条，
「兜底」等于没有。

插件保留的职责是产品逻辑：决定搜什么、截断多少字、怎么组织给模型看。
工具调用会作为**系统消息**落在对话里（`extra['tool'] = 'call' | 'result'`），
由 `ToolMessageCard` 渲染成可折叠的卡片，用户能看见 AI 到底查了什么。

### 2.6 配置与开关

- 设置 → 联网搜索：后端选择（每个后端带一句 `requirementHint` 说明要配什么）、
  SearXNG 地址、Tavily key 与正文截断长度、结果条数、`测试搜索` 按钮。
  测试按钮用**草稿**配置探测，切了后端立刻能验证，不必先保存。
- 插件页 → `安装联网搜索`：装完自动授权（network / ai:tools / slashCommands /
  storage）并启用，不需要用户再去点开关。
- 内置插件用**固定 id** `builtin.web_search`。重复点击**不是**简单返回：
  `installFromFiles` 对同 id 会覆盖文件、保留授权与开关状态，紧接着
  `enable()` 会先 `_deactivate` 再重建运行时。所以这个按钮同时是
  **内置插件升级入口**——改完 `search_plugin.dart` 再点一次，
  磁盘上的 `main.js` 就被换成新的（改完记得顺手升 `version`）。
- 命令两种写法都能用：`/search 关键词` 和
  `/builtin.web_search:search 关键词`。

插件不装就没有工具，`_canUseTools` 为 false 时整条工具链路完全不执行，
行为和以前一模一样（提示词里也不会多一段工具说明）。

### 2.7 包名统一为 `com.midsancode.soulforge`

改动点：

| 位置 | 改动 |
|---|---|
| `android/app/build.gradle.kts` | `namespace` 与 `applicationId` → `com.midsancode.soulforge` |
| `android/app/src/main/kotlin/...` | `MainActivity.kt` 移到 `com/midsancode/soulforge/`，`package` 同步 |
| `windows/runner/Runner.rc` | `CompanyName` → `com.midsancode`（`ProductName` 仍是 `soulforge`） |
| `README.md` | 数据目录路径说明 |

**`pubspec.yaml` 的 `name: soulforge` 不要动** —— 那是 Dart 包名，
不能带点，改成 `com.midsancode.soulforge` 会直接编译失败。
应用显示名（`android:label`、窗口标题、`BINARY_NAME`）也保持 `soulforge`，
包名和产品名是两回事。

#### 最容易被忽略的副作用：数据目录跟着变了

Windows 上 `getApplicationSupportDirectory()` 返回的是
`%APPDATA%\<CompanyName>\<ProductName>`，**取自 exe 的版本信息**。
CompanyName 一改，目录就从

```
%APPDATA%\com.soulforge\soulforge\SoulForge        ← 老数据在这
%APPDATA%\com.midsancode\soulforge\SoulForge       ← 新版本会去这
```

角色卡、聊天记录、插件会全部「消失」——不是丢了，是找错地方了。

所以 `store_factory_io.dart` 里加了 `migrateLegacyDataRoot()`：

- 只在**新目录还不存在**时执行，最多跑一次；
- 先复制到 `<root>.migrating`，成功后再整体 `rename`，中途失败不留半套数据；
- **只复制不删除**旧目录，出错时用户还能手工搬；
- 只处理 Windows（其它平台 path_provider 目录结构不同，且 Android 从未发过旧包名版本）。

路径推导抽成了纯函数 `computeLegacyDataRoot(newRoot)`，`test/legacy_path_test.dart`
里 4 个用例覆盖路径推导、3 个用例在真实文件系统上跑搬迁。

### 2.8 CI：六平台构建与自动发布

仓库：https://github.com/MidSanCode/soulforge（public，默认分支 `main`）

`.github/workflows/build.yml`，8 个 job：`prepare` + 六个平台 + `release`。

- **手动多选**：`workflow_dispatch` 用六个 `type: boolean` 输入当复选框，
  每个平台 job 的 `if: github.event_name == 'push' || inputs.<平台>`
- **tag 发版**：推 `v*` tag 全平台构建 + 自动建 Release
- **版本号**：`prepare` 从 `pubspec.yaml` 的 `version:` 拆出 `1.0.0` 与 `+1`，
  手动触发的 tag 用 `v<semver>-build.<run_number>` 避免撞车
- **部分失败不阻塞发布**：`release` 用
  `if: ${{ always() && !cancelled() && (...) }}`，某平台挂了也把其它产物发出去
- **产物命名**：`soulforge-<版本>-<平台>.<ext>`

各平台的关键参数：

| 平台 | runner | 关键点 |
|---|---|---|
| Android | ubuntu + JDK 17 | `flutter build apk --release`，debug keystore 签名可直接装 |
| Windows | windows-latest | `Compress-Archive` 打 zip |
| Linux | ubuntu + GTK 依赖 | 需要 `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev` |
| macOS | macos-latest | `CODE_SIGNING_ALLOWED=NO`，用 `ditto` 打包（`.app` 里有符号链接，`zip` 会破坏） |
| iOS | macos-latest | `flutter build ios --release --no-codesign`，再拼 `Payload/` 打成未签名 ipa |
| Web | ubuntu | `--base-href=/`（Flutter 拒绝 `./`） |

**iOS/macOS 都是无签名**：macOS 产物首次打开要右键→打开；iOS 的 ipa 不能直接装，
需要 AltStore 侧载或自行重签。

本地改完工作流先跑 `dart run tool/check_workflow.dart`——它只校验结构与必需字段，
action 的入参对不对只有真跑一次才知道。

### 2.9 测试

| 文件 | 数量 | 覆盖 |
|---|---|---|
| `test/tool_calls_test.dart` | 14 | 单/多调用、引号大小写宽容、围栏、宽松 key:value、坏参数、未闭合块 |
| `test/search_service_test.dart` | 24 | DDG html/lite 解析、uddg 解包、实体解码、SearXNG JSON、失败回退、UA 头 |
| `test/avatar_prompt_test.dart` | 16 | 外貌句提取、顺序保持、截断、宏清理、风格片段、负向提示词 |
| `test/backup_test.dart` | 8 | 备份往返：头像、id、对话、世界书、按 id 合并、坏 JSON、中文 |
| `test/mobile_layout_test.dart` | +4 | 角色库与详情弹窗在 320/360dp 不溢出 |

### 2.10 导入导出：Web 上「选不了文件」的根因

现象：网页版点「导入角色」→ 选 PNG → 没有任何反应，或者提示文件不存在。

根因是**用路径读文件**。`PlatformFile.path` 在浏览器里不是文件系统路径：
- `withData: false` 时是 `data:` URL
- `withData: true` 时是 `blob:` 临时地址
- 某些浏览器直接给 `null`

而导入链路是 `pickFilePaths()` → `importCharacterFile(path)` →
`JsonStore.readBytes(path)`，拿 `blob:` 去按路径查 localStorage / 文件系统，
必然拿不到，于是走 `ImportResult.failure('文件不存在')`。

现在统一改成**读字节**：

| 入口 | 旧 | 新 |
|---|---|---|
| 角色 PNG/JSON | `pickFilePaths` + `importCharacterFile` | `pickFileBytesList` + `importCharacterBytes` |
| 角色包 `.sfpack` | `pickFilePath` + `validateFile/importFromFile` | `pickFileBytes` + `validateBytes/importFromBytes` |
| 世界书 JSON | `pickFilePath` + `importWorld` | `pickFileBytes` + `importWorldBytes` |
| 完整备份 | 无 | `pickFileBytesList` + `importBackup` |

另外三件事：
- **选择失败不再静默**。`lastFilePickerError` 记录原因，界面弹出来。
  以前 `catch (_) { return null; }` 把异常吞了，用户只看到「点了没反应」。
- **Web 上隐藏「角色文件夹」**：浏览器没有目录概念，`getDirectoryPath` 无效。
- **单个角色导出**从「详情弹窗 → 导出」挪到了卡片右下角的 `⋮` 菜单，
  不用先点进详情。详情弹窗底部 5 个按钮也从 `Row` 改成 `Wrap`（320dp 溢出 200+px）。

### 2.11 完整备份的导入

`AppState.exportBackup()` / `importBackup()` 是配对的，**version 2**：

- 角色额外带 `soulforge_id`（对话靠它找归属）和 `soulforge_avatar`（base64 PNG）。
  V2 规范里没有 id 也没有图，只备份 JSON 的话恢复出来全是占位图、对话全失联。
- 恢复语义是**按 id 覆盖合并**：同 id 被备份覆盖，本地独有的保留。
  比「先清空再导入」安全，代价是备份里删掉的条目不会被删掉。
- 恢复完 `loadAll()` 重读磁盘，不做增量维护（少一类 bug）。
- 导出用 `utf8.encode(json)` 而不是 `json.codeUnits`：后者遇到中文时
  每个字符 > 255，`Uint8List.fromList` 会截断成乱码。

---

## 3. 第四轮完成了什么（移动端适配）

起点是一个线上崩溃：`RenderFlex children have non-zero flex but incoming
width constraints are unbounded`，报错位置 `Row ← Padding ← SectionHeader`
（`lib/ui/widgets/common.dart`）。

顺着这个线索把「手机窄屏」整体过了一遍，做了两类事：
**修崩**（溢出 / 无界约束）和**修手感**（点击区、信息密度、桌面文案）。

### 3.1 SectionHeader 的无界宽度崩溃

`SectionHeader` 内部有 `Expanded(child: Divider())`。它被塞进一个裸 `Row`
当子项时，父 `Row` 给非 flex 子项的是**无界宽度**，`Expanded` 立刻抛异常。

两层修：

1. `SectionHeader` 自己用 `LayoutBuilder` 判断 `constraints.hasBoundedWidth`。
   无界时退化成「只有标题 + trailing」，一个 flex 组件都不放。
2. 删掉 `character_forge_screen.dart` 里包住 `SectionHeader` 的那个多余 `Row`。

顺带把 trailing 限制在六成宽度以内，否则一句长说明（比如
`'支持 {{char}} {{user}} 等宏'`）照样能把 Row 顶爆。

### 3.2 弹窗尺寸自适应

26 处 `width: 400~700` 改成 `dialogWidth(context, N)`，
6 处 `height: 380~520` 改成 `dialogHeight(context, N)`。
后者还要扣掉 `MediaQuery.viewInsets.bottom`，不然键盘弹起时对话框会被顶出屏幕。

### 3.3 横排控件改 Wrap

- 插件页工具条：三个按钮一行，320dp 溢出 141px、360dp 溢出 101px（差值正好是屏宽差）。
  改成 `Wrap(spacing: 10, runSpacing: 8)`。
- `LabeledField` 的「标签 + 提示语」行：同样改 `Wrap`。

### 3.4 下拉框统一加 isExpanded

15 个 `DropdownButtonFormField` 全部补 `isExpanded: true`。
不加的话下拉框内部那个 `Row` 会用子项固有宽度，长选项直接溢出。

### 3.5 角色网格按屏宽定列数

原来 `SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 300)`，
在 360dp 上会切两列、每列 158dp，卡片里「头像 + 三个按钮」放不下。

改成 `SliverGridDelegateWithFixedCrossAxisCount` + `_gridColumns(context)`：
`>=1100 → 4 列`、`>=820 → 3`、`>=560 → 2`、否则 `1`。
单列时卡片很宽、描述用不满三行，`mainAxisExtent` 从 168 压到 150。

### 3.6 列表行尾操作在窄屏折叠

窄屏上并排三个 48dp 图标按钮会把标题挤成省略号。
新增 `RowActions` / `RowAction`（`common.dart`）：宽度 `< 520` 时折叠成
一个「更多」`PopupMenuButton`，宽屏保持并排。`connections_screen.dart` 已改用它。

### 3.7 消息操作行

一条消息最多有八九个操作图标，原来每个只有 24dp 点击区（padding 5 + icon 14），
手机上根本戳不准。

- 点击区放大到 32dp；
- 窄屏只留「复制 / 重新生成 / 更多」，其余（朗读、编辑、新候选、分叉、隐藏、删除）
  进 `_OverflowActions` 菜单。

角色卡的三个 `_MiniIcon` 同理，24dp → 40dp。

### 3.8 桌面专属文案

聊天输入框占位原来固定是
`对 xxx 说点什么…（Ctrl+Enter 发送，/help 查看命令）`，
390dp 上光提示就占满一整行，而且手机上根本没有 Ctrl 键。
现在按 `Theme.of(context).platform` 判断，只有桌面端才追加快捷键提示。

### 3.9 测试

新增两个文件：

- `test/mobile_layout_test.dart` —— **回归闸门**。33 个用例：
  320dp / 360dp 下六个 tab 逐个切换、13 个独立页面各跑两遍、
  横屏（640×360）不竖向溢出、宽屏（1280×800）不回归。
  任何一个 `RenderFlex overflowed` 都会让用例失败。
- `test/mobile_screenshot_test.dart` —— **看图的工具**，不是回归基线。
  把主要页面按 390×844 渲染成 PNG 到 `test/goldens/`。
  默认 `skip`，要看时手动开：

  ```bash
  SOULFORGE_SHOTS=1 flutter test test/mobile_screenshot_test.dart --update-goldens
  ```

  为什么默认跳过：字体抗锯齿在机器之间会差几十个像素，当断言用只会天天红。
  另外必须设 `EditableText.debugDeterministicCursor = true`，
  否则光标闪烁会让每张图差 25~50 像素。

---

## 4. 第三轮完成了什么（摘要）

四件事：把聊天记录从 JSON 文件迁到数据库、加用量统计、加额度限制、接本地化。

### 4.1 聊天记录迁到 SQLite / IndexedDB

**为什么必须迁**：原来一段对话 = 一个 JSON 文件，每次保存都重写整个文件。
5000 条消息的对话追加一条，就要序列化几 MB 再写盘。更致命的是 Web 端
localStorage 只有 5MB，生图一张 1024×1024 PNG 存 base64 就 1.5MB。

**现在的分层**：

```
ChatRepository（接口不变，AppState 完全无感）
  └─ ChatStore（抽象）
       ├─ SqliteChatStore      桌面：<数据目录>/soulforge.db
       ├─ IdbChatStore         Web：IndexedDB('soulforge')
       └─ JsonChatStore        兜底：数据库打不开时退回原 JSON 逻辑
```

**SQLite 的关键设计**：

- 消息按行存（`messages` 表，主键 `(chat_id, id)`），`seq` 记顺序
- 保存时用「内容指纹」比出真正变化的行，只写那几行：
  `Object.hash(seq, role, content, swipes.length, swipeIndex, name, sendDate, isEdited, hidden, extra)`
- 指纹缓存在内存 `_prints[chatId][messageId]`，进程重启后为空，首次保存全量写一遍
- WAL 模式 + `synchronous=NORMAL`：写入不阻塞读取
- 5000 条对话追加一条实测 **3ms**（原来要重写整个文件）

**为什么用系统自带的 sqlite**：`sqlite3` 3.x 默认在**构建时**从 GitHub 下载
预编译库，离线环境直接构建失败。改用 `pubspec.yaml` 的 hooks 配置加载系统库：

```yaml
hooks:
  user_defines:
    sqlite3:
      source: system
      name_windows: winsqlite3   # Win10 1703+ 自带
      name: sqlite3              # Linux/macOS
```

好处：不需要 `sqlite3_flutter_libs`、不需要 MSVC、零原生编译。
代价：老 Windows 没有 `winsqlite3.dll` 时加载失败——所以有 `JsonChatStore` 兜底，
`ChatStoreFactory.lastFallbackReason` 会记下原因。

**迁移**：首次打开数据库时，把 `chats/**/*.json` 全部导入，然后写
`chats/.migrated` 标记。**原始 JSON 文件保留不删**（用户可能想回退或手工查看）。
迁移用 `save(touch: false)` 保留原始 `updatedAt`，否则所有历史对话的排序时间
都会变成启动那一刻。

**IndexedDB 的结构**：

- `chats`：keyPath `id`，index `by_character` / `by_updated`
- `messages`：keyPath `key` = `"<chatId>\u0001<messageId>"`。
  用这个前缀拼法是为了 `IDBKeyRange.bound(prefix, prefix + '\uffff')`
  能一次性删掉整段对话的消息。
- `usage`：见 4.2

**角色卡和世界书没有动**——它们是「少而大」的对象，留在 JSON 里反而好导入导出。

### 4.2 用量统计

**为什么记明细而不是累加计数**：累加会丢掉「哪个模型花得多」「今天是不是异常飙升」
这类信息，而排查额度失控恰恰需要这些。

表结构 `usage_log`：`ts / day / month / provider / model / prompt_tokens /
completion_tokens / total_tokens / cost_micros / duration_ms / kind / ok`

- `day` = 本地时区 `yyyy-MM-dd`，`month` = `yyyy-MM`
- `cost_micros` 是**微美元整数**，避免浮点累加误差
- `kind` 区分 `chat` / `iteration` / `image` / `tts`

费用需要单价才能算。单价让用户自己填（`settings.modelPrices`），
理由：各家价格变得比版本还快，写死必然过期并给出错误数字。没填就只统计 token。

界面：设置 → 用量与额度 → 用量统计。今日/本月/全部切换、三张汇总卡、
近 14 天柱状图、按模型分布、最近 50 条明细。

### 4.3 额度与分模型限额

**判定逻辑是纯函数** `evaluateQuota()`（`core/usage/quota.dart`），可以脱离
Flutter 和存储单测。规则：

1. 策略没启用 → 放行
2. `该模型已用 + 预估 > 模型上限` → 拒绝（报错更具体，所以先判）
3. `全部已用 + 预估 > 全局上限` → 拒绝
4. 放行但 `已用/上限 >= 告警比例` → 带 warning

**一个容易写错的边界**：已用量正好等于上限时应该拒绝（一点余量都没有了）。
所以代码里用 `need = estimate > 0 ? estimate : 1`——没预估时按「至少还要 1 个
token」算，等价于 `used >= limit` 时拒绝。

**预估必须计入**：只比「已用」的话，一次超大请求能把额度冲爆。

检查点在 `ChatRuntime.generate()` 里、发请求之前。检查本身出错时**放行**——
额度是辅助功能，不能因为查不到用量就把人挡在门外。

配置入口：设置 → 额度限制。全局上限 + 分模型上限 + 周期（天/月）+ 告警比例。

**已知缺口**：自迭代（`IterationService`）不记用量。原因是
`LlmClient.complete()` 只返回文本、不返回 usage，估算会污染统计。
它有独立的天数上限（`autoIterationMaxPerDay`）兜底，所以暂不改。

### 4.4 easy_localization 本地化

- `assets/translations/zh-CN.json` / `en.json`
- `main.dart` 用 `EasyLocalization` 包裹，`startLocale` 直接取
  `settings.language`，避免启动时先闪一下英文
- 设置 → 核心 → 界面语言，切换后立刻生效并写回设置

**迁移范围（重要）**：本轮只迁了**主导航、设置页的用量/额度区块、统计页、
额度提示**。聊天页、角色页、世界书页等仍是硬编码中文。

原因：全站有上千条文案，一次性替换的回归风险远大于收益。
**新增界面请一律用 `'key'.tr()`**，旧的可以按模块逐步迁。

`tr()` 在没被 `EasyLocalization` 包裹时返回 key 本身（并打 warning），不会崩。
但用到 `context.locale` 的地方会 NPE——所以设置页显示当前语言时用的是
`AppLocale.forCode(app.settings.language)` 而不是 `context.locale`。

---

## 5. 第二轮完成了什么（摘要）

- **插件拦截器接入对话流**：补了 `intercept.prompt` / `intercept.output` /
  `commands.register` 三个 JS 桥接 case（原来压根没有，JS 侧无法注册）
- **自动迭代触发**：判定抽成 `iteration_scheduler.dart` 纯函数，
  轮数存 `chat.metadata`，额度存 settings 的日期键
- **TTS**：Engine（文本→字节）+ Sink（字节→声音）两层，
  桌面走 PowerShell + WPF MediaPlayer，Web 走 HTMLAudioElement
- **生图**：OpenAI 兼容 `/images/generations` + 自定义模板，
  落盘 `images/generated/`，聊天内展示、点击全屏

细节见 git 历史；这里只留结论，避免文档无限膨胀。

---

## 6. 架构关键决策（改代码前先看）

### 6.1 存储分两层，别混

| 数据 | 存储 | 理由 |
|---|---|---|
| 聊天记录 | SQLite / IndexedDB | 多、频繁追加、要查询 |
| 用量统计 | 同上（同库不同表） | 只追加、要聚合 |
| 角色卡 / 世界书 / 预设 / 人格 / 正则 / 快捷回复 | JSON 文件 | 少而大，要导入导出 |
| 设置 | `settings.json` | 单例小对象 |
| 插件 | `plugins/<id>/` 目录 | 有 assets，是「包」不是「记录」 |

`FileStore`（`core/io/file_store.dart`）仍然存在，负责 JSON 那一半：
`io_file_store.dart`（真实文件系统）/ `web_file_store.dart`（localStorage），
`store_factory.dart` 条件导入。

**路径约定**：统一用 `/` 分隔符。Windows 的 dart:io 同样接受 `/`。

### 6.2 数据库连接必须共享

聊天库和用量库是同一个 `soulforge.db`。如果各自 `openDatabase`，
sqflite 的 singleInstance 会返回同一个句柄，但**任意一方 `close()` 都会把
另一方正在用的连接关掉**。

所以统一走 `SoulForgeDatabase.forPath(path)`（`core/io/sqlite_database.dart`），
按路径缓存连接，谁也不负责关闭。Web 端同理走 `IdbDatabase.open()`。

### 6.3 分层原则（必须保持）

```
core/  纯 Dart，零 Flutter 依赖（media/、plugins/、i18n/ 有少量 flutter 依赖，可接受）
state/ 只依赖 core/
ui/    只依赖 state/ 与自身
```

`core/` 里出现 `package:flutter/material.dart` 就是违规。

平台相关文件必须走条件导入，否则 Web 构建立刻失败：

```dart
import 'xxx_io.dart' if (dart.library.js_interop) 'xxx_web.dart' as impl;
```

现有例子：`store_factory.dart` / `chat_store.dart` / `usage_store.dart` /
`audio_sink.dart` / `quickjs_sandbox.dart`。

### 6.4 全局注册表模式

| 注册表 | 位置 | 谁注册 |
|---|---|---|
| `SpeechServiceRegistry` | `core/media/speech_service.dart` | `main.dart` |
| `ImageGenRegistry` | `core/media/imagegen/image_gen_service.dart` | `main.dart` |
| `PluginManagerRegistry` | `core/plugins/plugin_registry.dart` | `main.dart` |

默认值都是空实现，所以测试里不注册也不会崩。

### 6.5 媒体配置放在 extensionSettings 里

TTS / 生图的配置项多且会继续长，塞进 `AppSettings` 会让那个类变成杂物间。
存成 `extensionSettings['ttsConfig']` / `['imageGenConfig']` 两个 JSON 对象，
读写统一走 `core/media/media_config.dart`。

**配置用 resolver 传而不是快照**：每次调用重新读设置，改完立刻生效。

### 6.6 额度与统计的职责划分

| | 统计 | 额度 |
|---|---|---|
| 是什么 | 结果（花了多少） | 策略（还能花多少） |
| 位置 | `usage_store*.dart` | `quota.dart` |
| 界面 | 统计页 | 设置页的额度弹窗 |

刻意分开：混在一起用户会搞不清改哪个才会真的拦住请求。

### 6.7 本地化约定

- 资源放 `assets/translations/{zh-CN,en}.json`，**嵌套结构**，用 `a.b.c` 访问
- 占位符用 `{}`，`'key'.tr(args: ['a', 'b'])`
- 语言码在设置里只存 `zh` / `en`，到界面层才映射成 `Locale`（`AppLocale`）
- **新界面必须用 key，不要写死中文**

---

## 7. TODO（下一步该做什么）

### P1 — 把剩余界面文案迁到 i18n

聊天页、角色页、世界书页、预设编辑器、插件页仍是硬编码中文。
按模块迁，每迁一个模块跑一次 `flutter test`。

### P1 — 自迭代也记用量

需要给 `LlmClient.complete()` 加一个返回 usage 的重载（内部走 stream 收集即可），
然后 `IterationService` 记一条 `kind: iteration`。同时让额度检查覆盖它。

### P1 — 工具调用要照顾小模型

文本协议在 GPT/Claude/Gemini 上很稳，7B 以下的模型会漏掉工具块、
或者把 `<tool>` 当成正文写出来。可以做两件事：
提示词里加一个 one-shot 示例；解析器容忍「只输出 JSON 没有标签」的情况
（现在必须有标签才认）。

### P1 — 形象生成的批量与队列

现在一次只能生成一张，角色多的时候要点很多次。加一个「批量补图」：
列出没有头像的角色，串行跑（并发生图容易被服务商限流）。

### P2 — 工具结果引用标注

搜索结果的编号现在只是文字。如果回答里能标 `[1][2]` 并跳到来源，
可信度会高很多。需要工具结果带上 `sources: [{index, title, url}]`，
由气泡渲染成可点击列表。

### P2 — 给插件加「查天气」示例

工具链已经通了，缺一个不依赖网络服务的演示插件，
方便用户照着改。用一个免费的天气 API 或直接读本地文件都行。

### P2 — Web 端生图改用 Blob

现在生图存 base64 进 IndexedDB，体积是原图的 1.33 倍。改成存 `Blob` 能省 25%，
而且可以直接喂给 `URL.createObjectURL` 显示。

### P2 — 数据库 schema 版本迁移

现在 `kSchemaVersion = 1`，`onUpgrade` 只是 `ensureSchema`（幂等建表）。
真正加字段时要写 `ALTER TABLE` 分支。已预留位置（`sqlite_schema.dart`）。

### P2 — 聊天全文搜索

有 SQLite 了就该做搜索。注意 `winsqlite3.dll` **可能没有 FTS5**，
先探测 `PRAGMA compile_options`，没有就退回 `LIKE`。

### P3 — 用量统计的导出

统计页加「导出 CSV」，方便自己算账。

### P3 — 桌面端播放换成原生实现

现在走 PowerShell + WPF MediaPlayer（避免原生编译链）。要彻底无控制台闪烁
得用 ffi 调 `mciSendString` 或引入 `just_audio`（需要 Windows 插件）。

---

## 8. 测试现状

```
test/core_test.dart               模型、编解码、宏、世界书、提示词
test/iteration_test.dart          迭代引擎、锻造分析、记录持久化、diff、导出
test/plugin_test.dart             权限、清单校验、守卫、沙箱、管理器、安装、命令名归一化
test/auto_iteration_test.dart     自动迭代判定矩阵、额度计数器
test/media_test.dart              TTS/生图引擎、请求拼装、响应解析、配置读写
test/chat_store_test.dart         SQLite CRUD、增量写、顺序、迁移        ← 本轮新增 12 个
test/usage_store_test.dart        用量记录、聚合、趋势、跨月            ← 本轮新增 11 个
test/quota_test.dart              额度判定矩阵、边界、告警             ← 本轮新增 12 个
test/pack_service_test.dart       sfpack 导入导出
test/sfpack_test.dart             编解码与校验器
test/rsa_signature_test.dart      RSA 签名
test/openssl_interop_test.dart    与 OpenSSL 互操作
test/app_flow_test.dart           应用级集成（含 EasyLocalization 包裹）
test/group_scheduler_test.dart    群聊调度
test/widget_test.dart             组件渲染
test/mobile_layout_test.dart      320/360/横屏/宽屏 布局溢出闸门（33 个）
test/mobile_screenshot_test.dart  手机尺寸截图（默认 skip，看图用）
test/tool_calls_test.dart         文本工具协议解析与拼装              ← 本轮新增 14 个
test/search_service_test.dart     搜索解析、请求层、配置              ← 本轮新增 24 个
test/avatar_prompt_test.dart      形象提示词构造与外貌句提取          ← 本轮新增 16 个
test/legacy_path_test.dart         旧包名数据目录推导 + 真实搬迁      ← 本轮新增 7 个
test/slash_commands_test.dart     命令解析、过滤排序、插件命令合并   ← 补全轮新增 19 个
test/slash_command_menu_test.dart 菜单弹出、点击补全、普通文本不弹    ← 补全轮新增 3 个
test/chat_enter_send_test.dart    回车发送 / 只补全 / 关掉设置后不发     ← 回车轮新增 3 个
```

**结果**：628 通过，20 跳过（其中 7 个是截图用例，默认 skip）。

**13 个跳过是 QuickJS 相关**：`flutter test` 的 VM 环境没有 `quickjs_c_bridge.dll`。
插件真实执行逻辑（含拦截器桥接）**没有被自动化测试覆盖**，要手工验证。

**测试默认走 JSON 存储**：`test/helpers/repo_factory.dart` 里
`ChatRepository(paths, storeOverride: JsonChatStore(paths))`。
原因：sqlite 文件句柄在 Windows 上释放有延迟，`tearDown` 删临时目录会失败。
SQLite 的真实行为由 `chat_store_test.dart` 专门覆盖（那里会 `closePath`）。

**IndexedDB 没有自动化测试**——它只在浏览器里跑。
验证方式是 `flutter build web` 编译通过 + 手工在浏览器里操作。

---

## 9. 验证清单（改完代码跑一遍）

```powershell
$env:Path = "F:\flutter_sdk\flutter\bin;" + $env:Path
Set-Location F:\exeliang\SoulForge

flutter analyze              # 期望：No issues found
flutter test                 # 期望：All tests passed

# 动过 UI / 布局时单独跑这一条，它会在 320dp、360dp、横屏、1280dp
# 四种尺寸下把页面全渲染一遍，溢出会直接失败
flutter test test/mobile_layout_test.dart

# 动过工具调用 / 搜索 / 形象提示词时单独跑这三条（秒级，不用等全量）
flutter test test/tool_calls_test.dart
flutter test test/search_service_test.dart
flutter test test/avatar_prompt_test.dart

flutter build windows --release
flutter build web --release  # 期望：√ Built build\web

# 动过 .github/workflows/ 之后先跑这个，别等推上去才发现无效
dart run tool/check_workflow.dart
```

**Web 构建是最容易破的**：任何新增的 `dart:io` / `dart:ffi` 依赖都会让它失败。
新增涉及文件系统或原生库的代码时，必须走条件导入。

**工具调用无法自动化验证**：QuickJS 原生库在 `flutter test` 里不存在，
所以「模型真的调到了工具」只能手工看。自检步骤：

1. 插件页点 `安装联网搜索`（应提示已安装并启用）；
2. 设置 → 联网搜索 → `测试搜索` 填个词，应显示成功与条数；
3. 聊天里问一句时效性内容（例如「最近有什么新闻」），
   应出现一张工具卡片，展开能看到搜索词与结果；
4. 再试 `/search 关键词`，应弹出结果文本。

**改过插件 JS 但 QuickJS 跑不起来时**，可以用 Node 做两件事（比纯靠肉眼靠谱）：

```bash
# 1. 语法检查：把 search_plugin.dart 里 mainJs 的 r'''...''' 抽出来
python -c "import io,re;s=io.open('lib/core/plugins/search_plugin.dart',encoding='utf-8').read();\
open('build/_check.js','w',encoding='utf-8').write(re.search(r\"mainJs = r'''(.*?)''';\\\",s,re.S).group(1))"
node --check build/_check.js

# 2. 行为验证：写个假 soulforge（tool.slot/resolve + api.call 直接回调），
#    用 require('vm').runInThisContext(js) 求值后直接调 command_search('x')，
#    断言返回 {pending: ...} 且槽位里是格式化好的文本。
```

注意 `new Function(js)()` 不行——函数声明落在那个函数的局部作用域里，
外部调不到；要用 `vm.runInThisContext`。

---

## 10. 已知陷阱

1. **`flutter_js` 与 Web 不兼容** —— 已在 `quickjs_sandbox.dart` 用条件导入隔离。

2. **`AppPaths` 是单例** —— `JsonStore` 依赖 `AppPaths._instance` 不为空。
   测试里必须先 `buildAppState()` 或 `AppPaths.override()` 再读写。

3. **`WebFileStore` 的目录是虚拟的** —— `ensureDir` 写 `.keep` 占位。

4. **`saveFileWithDialog` 在 Web 上是下载** —— 返回文件名而非路径。

5. **迭代记录的 `batchId` 是文件名** —— 改 `batchId` 会导致找不到记录。

6. **插件泵在 UI 定时器里跑** —— `HomeShell` 每 300ms 调 `pumpAll()`，
   内部有 32 个/次的上限保护。

7. **`AppSettings.extensionSettings` 不能是 const 空 Map** ——
   默认构造出来的实例改不动（`Cannot modify unmodifiable map`）。

8. **`String.replaceAll` 不解析 `$1`** —— 想用分组必须 `replaceAllMapped`。

9. **`SpeechSynthesisService.speak(rate:)` 的 0 是特殊值** ——
   `0` 表示「用配置里的语速」，不是「静音」。

10. **`gpt-image-1` 不接受 `response_format`** —— 传了直接 400。

11. **图片消息的 `content` 是空的** —— 有意为之，遍历消息的新代码要处理空 content。

12. **Web 端自动播放可能被拦** —— 需要用户手势，被拦时给 error 事件。

13. **PowerShell 播放会闪一下控制台** —— `-WindowStyle Hidden` 只隐藏内容。

14. **`sqlite3` 3.x 默认构建时下载预编译库** ——
    离线环境会报 `Building assets for package:sqlite3 failed`。
    必须保留 `pubspec.yaml` 里的 `hooks.user_defines.sqlite3` 配置。

15. **`winsqlite3.dll` 是精简版 SQLite** —— 版本 3.43.2，
    没有 FTS5 之类的扩展。写 SQL 时只用基础语法（实测 `UPSERT`、`GROUP BY`、
    `WAL`、批量事务都正常；`RETURNING` 未验证，别用）。

16. **`INSERT OR REPLACE` 会删行再插行** —— 如果将来加外键，注意级联删除。
    目前没有外键，所以安全。

17. **sqflite 的连接不能各自 close** —— 见 6.2，统一走 `SoulForgeDatabase`。

18. **迁移只做一次，且不删原文件** —— 标记文件是 `chats/.migrated`。
    如果用户手工删了标记，会把 JSON 再导入一遍（重复对话）。

19. **`ChatSession.messages` 在 `listAll()` 里是完整的** ——
    IndexedDB 版曾经只返回元数据，导致列表页 `lastMessage` 预览为空、
    点进去聊天记录空白。已改成和 SQLite 一致的全量加载。

20. **`tr()` 在没有 EasyLocalization 包裹时返回 key** —— 不崩，但会打 warning。
    `context.locale` 在那种情况下是 null，会 NPE。

21. **测试里包 EasyLocalization 要用同步 AssetLoader** ——
    `app_flow_test.dart` 的 `_FileAssetLoader` 直接读磁盘，
    绕开 rootBundle 的异步加载（FakeAsync 下 Future 不会自己完成）。

22. **`withOpacity` 已废弃** —— 用 `withValues(alpha: x)`。

23. **`Expanded` / `Flexible` 不能出现在无界宽度的 `Row` 里** ——
    `Row` 给非 flex 子项的是**无界宽度**，子项内部再放 `Expanded` 就直接抛
    `RenderFlex children have non-zero flex but incoming width constraints are unbounded`。
    这就是第四轮那个崩溃的根因：`Row(child: SectionHeader(...))`。
    需要「自己判断有没有界」的组件用 `LayoutBuilder` + `constraints.hasBoundedWidth`。

24. **弹窗里不要写死 `width` / `height`** ——
    一律用 `dialogWidth(context, N)` / `dialogHeight(context, N)`。
    后者还会扣掉 `viewInsets.bottom`，否则键盘弹起时对话框会被顶出屏幕。

25. **一行放多个按钮的工具栏用 `Wrap`，不要用 `Row`** ——
    桌面窗口宽所以永远看不出问题，320dp 上会溢出 100+ 像素。

26. **`DropdownButtonFormField` 一律加 `isExpanded: true`** ——
    不加的话它内部那个 `Row` 按子项固有宽度排版，长选项直接溢出。

27. **手机上的点击区下限是 40dp** —— 24dp（padding 5 + icon 14）在真机上
    基本点不中。图标多的时候不要硬挤，折叠进 `PopupMenuButton`。

28. **`matchesGoldenFile` 不能当回归闸门** —— 字体抗锯齿在机器之间差几十像素，
    而且 `TextField` 光标闪烁每次还会再差 25~50 像素。
    要么设 `EditableText.debugDeterministicCursor = true`，要么像
    `mobile_screenshot_test.dart` 一样默认 `skip`，只当看图工具用。

29. **`flutter test` 里默认字体是 Ahem（全是方块）** ——
    想看真实排版必须用 `FontLoader` 注册本机字体（截图测试里注册成 `Roboto`）。

30. **`http.Response(String, 200)` 默认按 latin1 编码 body** ——
    只要 fixture 里有中文，构造响应时就直接抛
    `Invalid argument (string): Contains invalid characters`。
    测试里统一走带 `charset=utf-8` 的辅助函数（`search_service_test.dart`
    的 `_html()`），否则真实报错会被 `try/catch` 吞成「搜索失败」，
    查半天以为是解析逻辑错了。

31. **DDG 的 html 版和 lite 版结构不一样** ——
    html 版类名在 `<a>` 上（`<a class="result__a" href=...>`），
    lite 版类名在外层 `<td>` 上、锚点是里层裸 `<a href>`。
    只写「class 在 a 上」那一个正则，lite 端点会整页解析出零条，
    看似有兜底实际没有。现在按版式排了三条正则，命中地址去重。

32. **插件里的工具函数不能「等」异步结果** ——
    QuickJS 的 `callFunction` 是同步求值，`return await` 不存在。
    要发网络请求的工具必须：领槽位 → `return {pending: slot}` →
    回调里 `soulforge.tool.resolve(slot, 值)`，宿主轮询 `__sf_slot_take`。
    返回值统一 `{ text: '...' }`，因为工具输出会直接进上下文，
    「讲给模型听」要在插件里做完，别返回原始 JSON。

33. **工具块必须在后处理之前解析** ——
    输出拦截器和正则替换会把模型写的 `<tool ...>` 块改坏（尤其是模型
    把它包在 ` ``` ` 里的时候）。顺序：拿原始输出 → `parseToolCalls` →
    有调用就先执行 → 剩下的正文再走后处理。

34. **头像生图不要 `forceSave: true`** ——
    头像本身是 PNG 角色卡，再往 `images/generated/` 存一份就是永远
    没人看的孤儿文件。`AvatarGenerationService.generate()` 传 `false`。

35. **内置插件用固定 id，别拼时间戳** ——
    早先 `builtin.web_search${millis % 1000}` 会导致连点两次装出两个
    同名插件，AI 侧看到两个 `web_search` 工具。现在固定
    `builtin.web_search`，已存在就只补授权 + 启用（幂等）。

36. **`AvatarStyle.parse` 挂在扩展上，不在 enum 上** ——
    要写 `AvatarStyleInfo.parse(x)`。写 `AvatarStyle.parse(x)` 会报
    「isn't defined」，因为静态成员写在 `extension ... on AvatarStyle` 里。

37. **顶层函数别和 `PluginManager` 的方法重名** ——
    工具说明拼装最终命名为 `buildToolInstructionsFromSpecs()`，
    就是为了避开 `PluginManager.buildToolInstructions()`。
    同名时不会报错，但 import 之后很容易调错那个。

38. **插件命令名不带斜杠，聊天页给的命令名带斜杠** ——
    聊天页 `command = parts.first.toLowerCase()` 得到的是 `/search`，
    而清单里存的是 `search`。第五轮刚接上插件命令时直接拿 `/search`
    去比对，永远匹配不上，表现就是「插件装了却提示未知命令」。
    现在统一由 `PluginManager.stripCommandPrefix()` 剥掉前导斜杠，
    `runCommand` / `runCommandByQualifiedName` / `runCommandByName` 三个入口都过一遍。
    `test/plugin_test.dart` 里有 3 个用例盯着。

39. **`callFunction` 给命令传字符串、给工具传对象** ——
    斜杠命令的处理函数按惯例收字符串（`function command_search(q)`），
    工具的处理函数收对象（`function tool_web_search(args)`）。
    以前 `invokeCommand` 传的是 `{args: "..."}`，插件里写 `args.trim()`
    直接 TypeError。现在 `callFunction` 的形参是 `Object?`，
    命令传字符串、工具传 Map。插件侧仍建议写个 `argText()` 两种都接。

40. **改 `CompanyName` 会改掉 Windows 的数据目录** ——
    `getApplicationSupportDirectory()` 在 Windows 上返回
    `%APPDATA%\<CompanyName>\<ProductName>`，两者都来自 exe 的版本信息
    （`windows/runner/Runner.rc`）。包名/公司名一改，用户原有数据就「消失」
    在新的空目录里。改这里必须同时考虑 `migrateLegacyDataRoot()`，
    否则就是静默的数据丢失（文件还在，只是没人去读）。
    验证方法：`flutter build windows --release` 之后用
    `(Get-Item soulforge.exe).VersionInfo.CompanyName` 确认真的换了。

41. **`pubspec.yaml` 的 `name` 不是包名** ——
    它是 Dart 包名，只能用小写字母数字下划线，**不能带点**。
    把 `name: soulforge` 改成 `com.midsancode.soulforge` 会直接编译失败，
    而且所有 `package:soulforge/...` 的 import 全要跟着改。
    要改的是 Android 的 `applicationId` / `namespace` 和 Windows 的
    `CompanyName`，不是这个。

42. **job 级 `if` 不能用 `|` 块标量** ——
    ```yaml
    if: |
      always() && !cancelled() &&
      (github.event_name == 'push' || inputs.release)
    ```
    块标量会带上换行，Actions 解析表达式时直接判**整个工作流无效**：
    推上去之后 `gh api .../actions/workflows` 返回 `total_count: 0`，
    Actions 页面根本看不到这个 workflow，也没有任何报错提示。
    必须写成单行（可加 `${{ }}` 包裹）。
    排查手法：`gh api repos/<owner>/<repo>/actions/workflows --jq '.total_count'`。

43. **`run: |` 里的 heredoc 结束符不能带缩进** ——
    YAML 块标量保留缩进，`<<EOF` 的 `EOF` 必须顶格，否则 bash 找不到
    终止行，整个脚本语法错误。要么用 `<<-EOF` + tab，要么干脆别用 heredoc
    （用 `printf` 拼多行字符串，或者 `--notes-file`）。

44. **`flutter build web` 的 `--base-href` 必须是 `/` 开头结尾** ——
    传 `./` 会被直接拒绝：`Received a --base-href value of "./"`。
    要相对路径就没办法，只能选一个固定前缀；部署到子路径时改这一处。

45. **`flutter_js` 在 AGP 9 上会因 Kotlin/Java target 不一致失败** ——
    报 `Inconsistent JVM-target compatibility ... 'compileReleaseJavaWithJavac' (11)
    and 'compileReleaseKotlin' (1.8)`。改不了 pub cache 里的插件，
    在 `android/gradle.properties` 加一行
    `kotlin.jvm.target.validation.mode=warning` 降级即可（两者都 ≥ Java 8，
    dex 层兼容）。同一行也能兜住以后别的老插件。

46. **CI 上 Android 偶尔 `Could not resolve kotlin-stdlib`** ——
    Maven 网络抖动，重跑即可，不要改依赖版本。

47. **Web 端 `PlatformFile.path` 不是文件路径** ——
    它是 `blob:` / `data:` 临时地址或 `null`。任何「拿到 path 再
    `File(path).readAsBytes()`」的导入逻辑在浏览器里都必然失败。
    跨平台导入一律用 `pickFileBytes` / `pickFileBytesList`（`withData: true`）。

48. **`json.codeUnits` 写文件会毁掉中文** ——
    `codeUnits` 是 UTF-16 码元，中文都 > 255，`Uint8List.fromList` 会截断。
    写文件前先 `utf8.encode(text)`。之前备份导出就是这么坏的。

49. **弹窗底部的 `Row` 里放 4 个以上按钮必炸** ——
    角色详情弹窗 5 个按钮在 320dp 上溢出 200+px。要么 `Wrap`，
    要么把次要操作收进 `PopupMenuButton`。

50. **别并发跑 `flutter` 命令** ——
    两个 `flutter analyze` 同时跑会把 `bin/cache/engine.stamp` 卡成
    delete-pending 状态，之后每次启动都报
    `Move-Item: 当文件已存在时，无法创建该文件` /
    `Error: Unable to determine engine version`。
    解法：删掉 `bin/cache/engine.stamp` 再跑一次。

51. **Git Bash 会把 `--base-href=/` 改写成本地路径** ——
    裸 `/` 会被 MSYS 路径转换吃掉，传给 Flutter 的是
    `F:/WorkBuddyAI/resources/vendor/PortableGit/`。
    本地构建 Web 用 `MSYS_NO_PATHCONV=1 flutter build web --base-href=/`。

52. **头像组件只比 `name` 会漏刷新** ——
    `CharacterAvatar` 原来在 `didUpdateWidget` 里只判断名字变没变，
    于是「改名字」刷新、「换头像」不刷新：用户选了图、生成了图，
    预览还是老样子，列表页也一直是首字母。这就是「设置角色形象无效」。
    现在三种图源都能触发重载：`bytes` 变了（编辑页直接给字节）、
    `revision` 变了（列表页传 `appState.avatarRevisionOf(id)`）、
    `name` 变了。版本号按角色 id 分开记 + 一个整表代数（`loadAll()`
    之后自增），不要用全局一个计数器——那会让保存一个角色就把整页
    PNG 重新读一遍（角色卡里塞着完整 JSON，一张好几 MB）。

53. **头像字节不一定是 PNG** ——
    角色卡要往 PNG 的 tEXt 块里写 JSON，`PngCardCodec.encode` 收到
    jpg/webp 直接抛 `输入不是有效的 PNG 文件`。而文件选择器允许
    jpg/jpeg/webp、生图接口（尤其自定义模板）也可能返回 jpg/webp。
    现在统一先过 `ensurePngAvatar()`（`core/media/image_transcode.dart`，
    用 `dart:ui` 解码再编码成 PNG，已是 PNG 的原样返回）；
    仓库层再挡一次并给中文错误。编辑页的 `_save` 也包了 try/catch，
    失败留在本页提示，而不是静默什么都不发生。

54. **`testWidgets` 里 initState 发起的文件 IO 永远不会完成** ——
    想测「打开编辑页能看到头像」会直接挂住（不是死循环，是 Future 的
    续体落在 FakeAsync 区里没人调度）。`runAsync` 也救不了：把
    `pumpWidget` 放进 `runAsync` 会卡住，把 `Future.delayed` 放进去
    也不会让 FakeAsync 里排队的续体跑起来。这类页面只测组件契约
    （`test/avatar_flow_test.dart`），要测整页就在 `setUp`（真实 Zone）
    里把数据准备好，或者干脆用 `isNew: true` 绕开 IO。

55. **`Failed to update ui::AXTree, error: 50 ... Nodes left pending` 是引擎 bug** ——
    不是本项目的代码问题。触发源是 `ReorderableListView`（它给每个
    条目注册**自定义无障碍动作**），引擎在
    `accessibility_bridge.cc` 里对这类动作的状态表会走岔
    （flutter#103808），走岔之后**后续每一次**语义树更新都会失败，
    于是关弹窗、切页面时成串打印。当前处理：`quick_replies_screen` /
    `preset_editor_screen` 里的 `ReorderableListView` 包了
    `ExcludeSemantics`（代价是这两页对屏幕阅读器不可见）。
    别再花时间在这上面找「业务代码 bug」；引擎修好后把那两层删掉。

56. **`ChatMessage.extra` 的默认值曾经是 `const {}`** ——
    压缩要往 `extra['compressedInto']` 写、工具调用要写 `tool`，
    拿到不可变 map 就在运行时抛 `Cannot modify unmodifiable map`。
    只有「显式传了 `extra:` 的调用点」不炸，所以这个 bug 会挑着
    消息类型出现（`sendMessage` 造的、`/sys` 造的会炸，工具消息不炸）。
    现在构造函数里 `extra ?? <String, dynamic>{}`，别再改回 const。

57. **给 `ChatSession` 加字段要写 SQLite 迁移** ——
    `chat_store_sqlite.dart` 是**显式列映射**（`_chatRow` / `_messageRow`），
    新增一个 Dart 字段不会自动落库，老库也不会自动加列。
    所以「模式」这种开关状态存 `chat.metadata['mode']`，
    值用 `ChatMode.id`（`'chat'`），切回对话模式时**删键**而不是写
    `'roleplay'`——留着只是噪音。

58. **只靠提示词压不住长度，必须配 `max_tokens`** ——
    聊天模式里写「不超过 40 字」模型经常不理，还会继续写
    `*（歪头）*`「……」这种旁白。真正起作用的是
    `ChatRuntime._responseBudget()` 把 `max_tokens` 封到 320。
    改提示词前先确认硬约束还在。

59. **压缩上下文不能真删消息** ——
    压缩是有损操作，用户很可能不满意。做法是 `hidden = true` +
    `extra['compressedInto'] = summaryId`，摘要消息带
    `extra['compressedIds']`，`undo()` 据此原样恢复。
    另外摘要消息是 `MessageRole.system`，**不能**走系统消息的分割线
    渲染（几百字塞进居中斜体行里整页都会垮），必须命中
    `MessageBubble` 里 `kind == 'summary'` 的独立卡片分支。

60. **`PromptBuilder` 里插提示词要挑位置** ——
    模式指令插在 `__HISTORY__` 占位之前（system 段末尾），
    不能 `built.add()` 到最前面：几十条角色设定会把几百字的风格指令
    冲淡到没效果。另外预设里没有 `Chat History` 条目时走的是
    「兜底追加 `__HISTORY__`」分支，那里也必须插一次，否则
    「用户删了那条提示词 → 聊天模式静默失效」。

61. **`AppLog.logError(source, error)` 的形参不能叫 `error`** ——
    会把同类里的 `error()` 方法遮住，编译报
    `The expression doesn't evaluate to a function`。

62. **多模态消息的 `content` 类型会变** ——
    OpenAI 兼容后端：纯文本是 `"content": "字符串"`，带图必须变成
    `[{"type":"text"},{"type":"image_url"}]` 数组；Claude 是
    `[{type:image, source:{type:base64,...}}]`；Gemini 是
    `parts: [{inline_data:{mime_type,data}}]`；Ollama 是
    `message.images: [裸 base64]`（不认 data URL）。
    **只在真有图时才切换格式**——给那些只认字符串的老后端/代理
    少添麻烦。另外 Claude 合并相邻同角色消息时原来是
    `'${last['content']}\n\n${m.content}'`，一旦 content 变成 List
    就会拼出 `[Instance of ...]`，必须走 `_mergeInto()` 升级成块数组。

63. **「只发了图、没打字」的消息会被历史过滤掉** ——
    `PromptBuilder` 原来按 `m.content.trim().isNotEmpty` 过滤历史，
    图片消息正文是空的，整条被丢掉，模型只看到「用户什么都没说」。
    现在按 `_hasPayload()` 判断（正文 / 图片 / 文档 / 表情任一即可），
    并且给纯文本后端补一句 `（发送了一张图片）`/`（发了一个表情）`，
    否则它们收到的是一条空消息。

64. **图片不进 tokenizer，必须单独算** ——
    `tokenizer.count()` 只认文字。不额外加 `PromptImage.tokenEstimate`
    （按 800/张估）的话，带四张图的上下文会少算三千多 token：
    界面显示「还有空间」，实际已经超窗，模型开始丢历史。

65. **附件不能直接塞进 `extra` 当 base64** ——
    一条 2MB 的图 base64 后接近 3MB，聊天记录是整段 JSON 存进
    SQLite / IndexedDB 的，存两张就把库撑爆、还会让每次保存都卡。
    图片一律落盘到 `attachments/<msgId>_<i>.<ext>`，`extra` 只存路径；
    文档反过来——存正文（几千字）比存原始 docx 字节便宜得多。

66. **docx 解压时的 `size` 是字节数，不是字符数** ——
    `ArchiveFile(name, size, content)` 里的 size 声明的是**解压后字节数**。
    传 `xml.length`（字符数）会让 archive 认为数据超长直接抛
    `The decoded data is larger than the N bytes allowed`。
    中文一个字 3 字节，这个坑在纯英文文件上根本测不出来。
    读取 `entry.content` 也要包 try/catch——手工改过 / 传输损坏的
    docx 很常见，不能让它把整个发送流程炸掉。

67. **生图模型写不了中文，配文必须本地画** ——
    表情包的配文如果写进 prompt（「图上写：无语」），出来的必然
    是乱码。正确做法：prompt 里明确写「没有文字」，然后
    `StickerService.drawCaption()` 用 `dart:ui` 的 `TextPainter`
    把字叠到图片底部。描边（`Paint..style = stroke` 画一遍再画填充）
    不是装饰——白色背景上纯白字会直接消失。

69. **Responses API 的 `stop` 是硬错误，不是「忽略」** ——
    `/chat/completions` 里多塞几个非标准字段最多被无视，
    `/responses` 会直接 400 `Unsupported parameter`。采样参数只能挑
    两边都认的（temperature / top_p / max_output_tokens）。

70. **assistant 的文本块必须是 `output_text`** ——
    Responses 的 input 内容块按角色分类型：user/system 是 `input_text`，
    assistant 是 `output_text`。全用 `input_text` 不会报错，但模型会把
    自己的历史当成「用户提供的素材」，说话方式会逐渐变成旁白。

72. **Markdown 必须开 `softLineBreak`** ——
    `MarkdownBody` 默认把单个换行当空格。角色扮演的回复是一行一句，
    不开这个，整段会被压成一大坨，比不渲染还难读。

73. **流式期间别渲染 Markdown** ——
    每来一个 token 重新解析一次既卡，又会让 `**`、`` ` `` 这种半截
    标记反复闪（星号时有时无）。先纯文本，定稿再解析。

74. **分条发送不能真拆成多条消息** ——
    拆了之后 swipe / 重新生成 / 删除 / 压缩 / 导出全都要重写：
    「删掉这一条」到底删哪条、swipe 属于谁。展示层拆（一个
    ChatMessage 渲染成多个气泡）才能一行不改地保住这些逻辑。

75. **插件目录读不出来时不能静默跳过** ——
    `loadAll()` 里一个 `continue` 的代价是「装了看不见、数目对不上、
    还没有任何提示」。要连目录名和原因一起报给界面。
    另外两个目录声明同一个 id 时也必须去重——旧版本用时间戳后缀
    装插件，用户机器上真的会留下两份。

82. **Bing 的 RSS 响应头经常不带 charset** ——
    `http` 包这时按 latin1 解码 `response.body`，中文标题全变问号。
    必须 `utf8.decode(response.bodyBytes, allowMalformed: true)`。

83. **搜索接口返回 200 不等于有结果** ——
    Bing 被限流、查询太生僻时都是 200 + 空 RSS。静默返回空列表，模型会理解成
    「网上确实没有」，然后开始编。这种要当失败报出来。

84. **GitHub 的 issue 搜索里混着 PR** ——
    `/search/issues` 会返回 pull request，没有单独的过滤参数（只能自己看
    `pull_request` 字段）。文案别写「N 个 issue」，写「N 条结果」。

79. **「模型不调工具」几乎从来不是格式问题** ——
    它能背出 `<tool name=...>` 的形状，只是判断「现在不该出戏」。要让工具真的
    被调用，得先拆掉三处冲突：角色卡的「禁止 OOC」、聊天模式的字数与旁白禁令、
    以及「查资料会打断沉浸」的默认直觉。光把说明写得更详细没用。

80. **提示词里的示例不能写占位符** ——
    `<tool name="工具名">` 会被模型原样照抄，而解析器只认 `[A-Za-z0-9_.:-]+`，
    中文占位符直接不匹配，等于白提醒。示例必须用真实工具名 + 真实参数名。

81. **「放在历史之后」不等于「放在最后」** ——
    prefill 是 assistant 预填充，提醒插到它后面会让续写接错；反过来，历史以
    assistant 结尾时（重新生成）如果也当成 prefill，提醒就会插进历史中间，
    把 user/assistant 的配对被切开。要按来源标记认，不能只按 role 认。

76. **`dart:io` 的 `HttpClient` 不支持 SOCKS** ——
    `findProxy` 只认 `PROXY host:port` 这种返回串，SOCKS5 得自己做握手。
    所以输入框允许填 `socks5://`，但会当场提示「换成同一个客户端提供的
    HTTP 端口」，不能让它静默退回直连——那会表现成「代理没生效」。

77. **代理是 `HttpClient` 级设置，不能按请求改** ——
    想「A 渠道走代理、B 渠道直连」只能一个渠道一个客户端。共用客户端
    再临时改 `findProxy` 会串台（并发请求时互相覆盖）。

78. **`connectionTimeout` 不是请求超时** ——
    它只管 TCP 建连那一段。流式响应「多久没新数据算超时」还是适配器里的
    `.timeout(...)` 说了算，两者别混着调。

79. **补全菜单不能每敲一个字都 `setState`** ——
    `TextEditingController` 的监听是逐键触发的，而聊天页的 `setState`
    会把整条消息列表重建一遍。现在用「匹配结果的名字串」当 key，
    只有结果集真的变了才重建；普通打字完全不碰 UI。

80. **补全的替换范围按光标算，不是按文本末尾** ——
    用户可能在中间改命令名（`/se|arch`）。`parseSlashQuery` 返回的
    `end` 是光标位置，直接用 `text.length` 会把后面的参数一起吃掉。

81. **`callFunction` 的返回值必须包一层再 stringify** ——
    `evaluate()` 的 `_normalize` 会把以 `{`/`[` 开头的文本直接解成 Dart
    对象。老代码拿到结果后又 `jsonDecode(value.toString())`，而
    `Map.toString()` 是 `{a: 1}`（键没引号），必然解析失败，报
    「函数返回不可序列化」——所有返回对象的插件命令都中招，`/search`
    只是最常被点到的那个。现在 JS 侧统一返回
     `JSON.stringify({__sf_result: ...})`，Dart 侧用 `unwrapCallResult()`
    拆包，字符串/对象/数组/null 都能过。

83. **`drain()` 同样不能对 `List` 再 `jsonDecode`** ——
    和上一条同源：`evaluate('__sf_drain()')` 的返回值已经被 `_normalize`
    解成了 `List`。老代码又 `toString()` 后 `jsonDecode`，而
    `List.toString()` 是 `[{id: 1, method: search.web}]`（键没引号），
    必然解析失败 → 挂起的宿主调用被当成空队列**静默丢掉**。
    后果不报错：`tools.register` 回不到宿主，`hasTools` 恒为 false，
    模型连工具说明都看不到，AI 侧永远不会发起搜索。现在 List 直接用，
    只有 String 才解析。回归见 `test/search_plugin_quickjs_test.dart`。

84. **`invokeTool` 不能给工具参数再包一层 `{args: ...}`** ——
    工具函数的形参就是**模型给的那份参数**（`function tool_web_search(args)`
    直接读 `args.query`）。以前传的是 `{'args': args}`，内置搜索插件的
    `pickQuery()` 读 `args.query` 永远是 undefined，于是每个 web_search
    都在「必须提供 query 参数」处提前返回，一次网络请求都没发出去。
    这个错位被返回值序列化的报错挡在前面，所以一直没被发现。
    现在传扁平参数，并额外留一个 `args` 别名，给早期按 `{args: {...}}`
    写的第三方插件兜底（模型自己传了 `args` 时不覆盖）。

82. **多行 `TextField` 里 `onSubmitted` 不会触发** ——
    `textInputAction: TextInputAction.newline` 时，回车是「插入换行」，
    硬件 Enter 也被 `DefaultTextEditingShortcuts` 当成 `InsertNewlineIntent`，
    根本走不到 `onSubmitted`。要实现回车发送，必须在 TextField **内层**
    再包一个 `Shortcuts`（比 `DefaultTextEditingShortcuts` 更靠近焦点，
    才会先被处理），并且只注册不带修饰键的 `enter`/`numpadEnter`——
    `Shift+Enter` 不在名单里，自然还是换行。

71. **CORS 失败在 Dart 侧长得像「网络不通」** ——
    浏览器拦下请求时 `http` 只抛 `ClientException: XMLHttpRequest error.`，
    没有状态码。之前它被归到「连不上服务器 → 检查网络」，
    而用户改网络是没用的。现在 `_looksLikeCorsError()` 先于网络判断，
    并给出「填 CORS 代理」的建议。

68. **`flutter_test` 里真实文件 IO 必须在 `setUp` 里做完** ——
    `testWidgets` 的 body 跑在 FakeAsync 里，`await JsonStore.writeBytes()`
    或 `await appState.saveChat()` 永远不返回，测试表现是
    「did not complete」然后被超时杀掉（不是断言失败，很容易误判成
    死锁）。想在截图里看到附件图，就在 `setUp`（真实 Zone）里把
    文件写好、聊天存好，body 里只 `pumpWidget`。

85. **「插件日志什么都不显示」是两个 bug 叠出来的** ——
    用户点「日志」看到空白，不是没出错，而是**失败恰好把日志带走了**：
    1. `_activate` 失败后立刻 `runtime.dispose()` 并把引用丢掉，而
       失败原因全在 `runtime.logs` 里 —— 最该看的那次反而最先消失。
       现在 manager 用 `_retired` 保留失败的运行时，`logsFor()` 会退回到它；
    2. 日志只有一条通路：插件自己调 `soulforge.log()`。宿主侧的失败
       （权限拒绝、宿主 API 抛异常、drain 丢队列、槽位超时、返回值解包失败）
       全都只塞进返回值，一个字都不进日志。现在 `_log()` 覆盖这些路径，
       并且同时抄进全局 `AppLog`（设置页的运行日志也能看到）。
    验证：故意写个 `cfg.missing.deep` 炸掉的插件，日志里能看到
    `console.log` 输出 + `TypeError` + 带行号的堆栈。

86. **日志抄送不能抄进 `host.log`** ——
    `host.log` 是插件自己 `soulforge.log()` 的去处，`PluginRuntime.logs`
    又会把它合并进来。`_log()` 如果同时写 `_runLog` 和 `host.log`，
    每条日志在弹窗里会出现两遍。抄送目标是全局 `AppLog`，不是 host。
    另外三处来源（运行期 / 宿主 / 沙箱）要**按时间排序**再显示，
    否则「注册工具」会排在「开始加载」前面。

87. **`registerTool` 曾经根本不接 `requires`** ——
    `tools.register` 的桥接和 `PluginHostImpl.registerTool` 都没有这个参数，
    于是清单里给工具写的额外权限要求（比如搜索工具要 `network`）
    在注册时被静默丢掉，宿主的二次权限校验形同虚设。
    现在两边都接上了，测试见 `test/plugin_log_test.dart`。

88. **`skip:` 里不能读 `setUpAll` 才初始化的变量** ——
    `skip` 在 group 声明阶段就求值，那时 `setUpAll` 还没跑，
    表达式恒为 `!false == true` → **整组测试被静默跳过**，
    报告里显示全绿，其实一条都没执行。要在测试体里早退：
    `if (!await ensureJs()) return;`。

89. **跑在旧构建上的「报错」先核对构建时间** ——
    `build/windows/x64/runner/Debug/data/flutter_assets/kernel_blob.bin`
    的 `LastWriteTime` 就是那次构建的时间。源码里的修复晚于它，
    用户看到的就是老行为（本次「函数返回不可序列化」正是如此：
    修复在 `quickjs_types.dart`，而运行中的 kernel 里连 `__sf_result`
    字符串都搜不到）。先 `flutter build windows` 再复现。

90. **桌面端报「当前平台不支持 QuickJS（Web 端）」是探测时序 bug** ——
    `QuickJsSandbox.isSupported` 的实现是 `_availabilityCache ?? false`：
    **「没探测过」被当成了「不支持」**。两条路径的差别就在这里：
    - `enable()`（点开关）有 `probeRuntime()` 兜底 → 装完能用；
    - `activateAll()`（重启应用）直接调 `_activate()`，**没人探测** →
      缓存是 null → 每个已启用插件全被判成「Web 端不支持」。
    表现是「装好能用，一重启全废」，而 dll 明明就在 exe 旁边。
    修法有两层，缺一不可：
    1. `activateAll()` 先 `await probeRuntime()`；
    2. `PluginRuntime.activate()` 遇到 `!isSupported` 时自己再探一次
       （缓存为 null ≠ 库不存在），真失败才报错。
    同时把文案拆开：`platformSupported == false` 才是「Web 端」，
    否则说「原生库加载失败，缺 flutter_js_plugin.dll / quickjs_c_bridge.dll」。
    回归见 `test/plugin_probe_test.dart`（含变异验证：把探测去掉，
    测试会精确复现这句报错）。

91. **探测失败必须留下底层报错** ——
    `probeAvailability()` 原来 `catch (_) {}` 把异常吞了，只留一个
    `false`。用户看到「原生库不可用」却不知道缺哪个文件。现在
    `QuickJsSandbox.availabilityError` 保存原始异常串
    （dll 缺失时是 `Failed to load dynamic library ...`），
    并拼进日志文案。

92. **流式渲染必须自己剥工具块，不能等解析** ——
    模型调工具时吐的是 `<tool name="web_search">{"query": ...}</tool>`，
    而 `parseToolCalls` 要等**整个流结束**才跑。中间那几十个 token
    会原样进 `streamingText` → 气泡里闪出一段内部 JSON，
    看起来像 AI 把指令说出去了。
    修法：`stripToolBlocksForDisplay()`（纯函数）在**赋值 `streamingText`
    的那一行**就剥掉，两条流式路径（正常生成 / 生成候选）自动都覆盖。
    三个必须处理的中间态，少一个都会闪：
    1. 已闭合的块 → 整段删；
    2. 未闭合的块 → 从 `<tool ...>` 删到末尾（后面的 JSON 还没吐完）；
    3. 末尾半截标记（`<`、`<to`、`<tool na`）→ 也删。
    回归见 `test/tool_calls_test.dart` 的「逐字符流式」用例：
    对完整文本的**每一个前缀**断言不露 `<tool` / `query` / 参数值。

93. **`parseToolCalls` 的 `matches.isEmpty` 早退会漏掉残块** ——
    没有闭合块 ≠ 没有工具块。输出被截断时留下
    `<tool name="x">{"query":` 这种残块，早退直接 `text: raw` 会把它
    当正常回复存下来，下次拼提示词又发给模型。现在空匹配分支也过
    `stripToolBlocksForDisplay`（无残块时返回值不变，行为兼容）。

94. **半截标记的正则别把 `(?:\s[^>]*)?` 挂在外层** ——
    写成 `<t?o?o?l?(?:\s[^>]*)?$` 时，`如果 a < b 就成立` 会被
    匹配成 `< b 就成立` 整段剥掉（正文里的 `<` 被误伤）。
    属性部分只能在前缀完整匹配到 `tool` 之后才允许：
    `<(?:t(?:o(?:o(?:l(?:\s[^>]*)?)?)?)?)?$`。

95. **默认搜索后端不能是 DuckDuckGo** ——
    实测（TCP 端口探测 + 真实 HTTP 请求双验证）：`html.duckduckgo.com`、
    `api.duckduckgo.com` 在部分网络环境（含国内）**连 TCP 都建不起来**，
    表现成「搜索一直失败」，用户会以为功能坏了。默认值改成 Bing
    （`www.bing.com` 实测可达性最好，同样免密钥）。
    连带要改的地方容易漏：
    - `SearchConfig.backend` 默认值；
    - `SearchBackendLabel.parse()` 的兜底；
    - `SearchResponse.backend` 的默认值；
    - `SearchResponse.failure()` 的兜底。
    少改一处，失败响应就会把后端报成 DDG，排查时被误导。
    另外：测试里用 `SearchConfig.new` 当 resolver 的用例会跟着变，
    测 DDG 行为的地方必须**显式**指定 `backend: SearchBackend.duckduckgo`。

96. **Tavily 的免密钥模式是个宝藏** ——
    `POST https://api.tavily.com/search` + `X-Tavily-Access-Mode: keyless`
    就能用，不注册、不填 key、不需要信用卡。实测可用，中文正常，
    返回带 `score` 相关性评分和**完整正文**（不是摘要）。
    填了 key 就自动走 `Authorization: Bearer`，免费 1000 次/月、100 RPM。
    两种模式**响应结构完全一致**，解析代码只有一份，切换零成本。
    三个实现细节：
    - `search_depth: basic`（1 credit）而不是 `advanced`（2 credit），
      搜索场景没必要花双倍额度；
    - `content` 是完整正文，必须截断（默认 400 字），否则吃掉大量上下文；
    - 200 + 空结果要当失败报，静默返回空列表模型会以为「网上确实没有」。
    免密钥限流有时返回**纯文本**说明而不是 JSON，错误解析两种都要吃得下。

97. **`String.fromEnvironment` 不读环境变量** ——
    它只认 `--dart-define`。测试里想靠 `$env:SF_LIVE_SEARCH=1` 开关
    真实网络用例，必须用 `Platform.environment['SF_LIVE_SEARCH']`。
    写成前者会永远返回空串，表现成「设了变量还是全部跳过」，
    而且报告显示全绿，很容易误以为跑过了。


---

## 11. 文件速查

### 2026-12-11 搜索后端轮（Tavily + 默认 Bing）

| 文件 | 作用 |
|---|---|
| `SearchBackend.tavily` | 免密钥 / 可选 key，两种模式响应结构一致 |
| `_searchTavily()` | `X-Tavily-Access-Mode: keyless` 或 `Authorization: Bearer` |
| `parseTavilyJson()` | 解析 + 正文截断 + URL 去重（纯函数，可单测） |
| `_tavilyError()` | 401/429/434 翻译成人话；免密钥纯文本错误也认 |
| `SearchConfig.tavilyApiKey` / `tavilyMaxContentChars` | key 留空走免密钥；正文默认截 400 字 |
| `SearchBackendLabel.defaultBackend` | **Bing**，替换原来的 DuckDuckGo |
| `SearchBackendLabel.requirementHint` | 每个后端「需要配什么」的一句话说明 |
| 设置页「测试搜索」 | 改用**草稿**配置探测，切后端后立刻能验证 |

改动较大的文件：`core/search/search_service.dart`（枚举 + Tavily + 默认值）、
`ui/screens/settings_screen.dart`（Tavily key / 截断长度输入框、草稿探测）。

新增测试：
- `test/search_service_test.dart` 新增 30 个（Tavily 解析 8 + 请求层 9 +
  默认后端 5 + 序列化 3 + 修正 2 个旧用例）；
- `test/search_live_test.dart`（3 个真实网络用例，`SF_LIVE_SEARCH=1` 才跑，
  含逐后端连通性诊断）；
- `test/search_e2e_live_test.dart`（插件工具 → Tavily 全链路真实冒烟）。

### 2026-12-11 插件日志轮

| 文件 | 作用 |
|---|---|
| `core/plugins/plugin_log.dart` | `PluginLogLevel` / `PluginLogEntry` / `PluginLogBuffer`（环形 500 条）+ `describePluginError()` |
| `PluginHostImpl.logEntries` | 宿主侧日志，`registerTool` 现在接 `requires` |
| `PluginRuntime._log()` | 运行期日志 + 抄送全局 `AppLog`；`logEntries` 按时间合并三处来源 |
| `PluginManager._retired` / `hasLogsFor()` | 保留启用失败的运行时，日志不再随失败一起消失 |
| `PluginManager.activateAll()` | **启动时先探测原生库**（治「重启后报 Web 端不支持」） |
| `QuickJsSandbox.availabilityError` | 探测失败的原始异常，拼进日志 |
| `_PluginLogDialog`（`ui/screens/plugins_screen.dart`） | 分级筛选、错误计数、复制全部 |
| `stripToolBlocksForDisplay()`（`core/prompt/tool_calls.dart`） | 流式渲染剥工具块：闭合块、未闭合尾巴、半截标记 |

改动较大的文件：`core/plugins/quickjs_sandbox_io.dart`（脚本错误/超时/解包失败/
drain 失败/桥异常全部留痕，`console.*` 改成结构化条目）、
`core/plugins/plugin_runtime.dart`（启停、命令、工具、槽位超时、宿主调用失败）、
`core/plugins/plugin_manager.dart`（`_noteManagerFailure`）、
`state/chat_runtime.dart`（两处 `streamingText` 赋值改为先剥工具块）。

新增测试：`test/plugin_log_test.dart`（14 个：缓冲、级别解析、失败留痕）、
`test/plugin_probe_test.dart`（5 个：探测时序、文案分支）、
`test/tool_calls_test.dart` 新增「流式渲染」组（8 个：逐字符不泄漏）。

### 2026-12-10 回车与解包轮

| 文件 | 作用 |
|---|---|
| `unwrapCallResult()`（`core/plugins/quickjs_types.dart`） | 拆 `{__sf_result: ...}` 包装，Map/String 两种形态都吃（可单测） |
| `QuickJsSandbox.callFunction()` | 返回值改为包装后 stringify，字符串不再被当 JSON 二次解析 |

改动较大的文件：`ui/screens/chat_screen.dart`（`_handleSendIntent` 统一回车入口、
Shortcuts 注册 enter/numpadEnter）。

### 2026-12-10 补全轮新增

| 文件 | 作用 |
|---|---|
| `core/commands/slash_commands.dart` | 内置命令清单 + `parseSlashQuery` / `filterSlashCommands` / `buildSlashCommandSpecs`（纯逻辑，可单测） |
| `ui/widgets/slash_command_menu.dart` | 输入框上方的补全菜单，只负责画和点 |

改动较大的文件：`ui/screens/chat_screen.dart`（`_input` 监听、`_pickCommand`、
Tab/Esc 快捷键、`_showHelp` 改用同一份清单）。

### 2026-12-10 搜索轮新增

| 文件 | 作用 |
|---|---|
| `SearchBackend.bing` / `_searchBing` | Bing 的 RSS 后端（免密钥） |
| `parseBingRss()` | 解析 RSS 2.0，剥 CDATA、解码实体、按 limit 截断 |
| `SearchService.searchGithub()` | GitHub 官方 REST 搜索（仓库 / issue / 用户 / 代码） |
| `parseGithubJson()` / `normalizeGithubType()` | 四种类型压成统一结果；类型归一化 |
| `SearchConfig.githubToken` | GitHub token（可选；代码搜索必需） |
| `PluginManager.upgradeBuiltinPlugins()` | 内置插件按版本号自动更新，保留授权与开关 |

改动较大的文件：`core/search/search_service.dart`（枚举 + Bing + GitHub）、
`core/plugins/search_plugin.dart`（v1.2.0：新增 `github_search` 工具与 `/gh` 命令）、
`core/plugins/{plugin_host_api,plugin_host_impl,plugin_runtime}.dart`（`search.github`）、
`core/plugins/plugin_manager.dart`（启动升级）、`ui/home_shell.dart`（先升级后激活）、
`ui/screens/settings_screen.dart`（引擎下拉用 `engines` + GitHub token 输入框）。

### 2026-12-10 工具轮新增

| 文件 | 作用 |
|---|---|
| `injectToolMessages()`（`core/prompt/prompt_builder.dart`） | 把「可用工具」块与「临门提醒」插到正确位置（可单测的纯函数） |
| `buildToolReminderFromSpecs()`（`core/prompt/tool_calls.dart`） | 历史之后那一行提醒，用真实工具名/参数名做示例 |
| `kChatModeToolClause`（`core/prompt/chat_mode.dart`） | 聊天模式下对工具块的豁免条款 |

改动较大的文件：`core/prompt/tool_calls.dart`（说明块重写）、
`core/prompt/chat_mode.dart`（`chatModeInstructionFor` 加 `hasTools`）、
`core/plugins/plugin_manager.dart`（`buildToolReminder`）、
`state/chat_runtime.dart`（改走统一注入 + 两处调用传 `hasTools`）、
`test/tool_calls_test.dart`（说明块断言 + 注入位置四条规则）、
`test/chat_mode_test.dart`（有/无工具两种模式）。

### 2026-12-08 渠道轮新增

| 文件 | 作用 |
|---|---|
| `core/api/channel_http.dart` | 按渠道配置建 HTTP 客户端（条件导入分平台），并暴露「当前平台支不支持」 |
| `core/api/channel_http_io.dart` | 桌面/移动端：`IOClient` + `findProxy` + `badCertificateCallback` |
| `core/api/channel_http_web.dart` | 网页版：只能返回默认客户端（代理/证书归浏览器管） |
| `core/api/proxy_config.dart` | `parseProxyAddress()` 纯函数：省略协议、带认证、IPv6、SOCKS 标记、展示时隐去密码 |
| `test/channel_http_test.dart` | 地址解析 10 例、配置读写、老配置默认值、客户端创建、注入客户端优先 |

改动较大的文件：`core/api/llm_client.dart`（按 `代理|跳过证书` 缓存客户端）、
`core/models/settings.dart`（`httpProxy` / `skipSslVerify`）、
`ui/screens/connections_screen.dart`（「高级设置」折叠区：代理 + 证书 + 超时 +
请求头 + 跨域代理，列表项上标「代理 / 不校验证书」）、
`state/chat_runtime.dart`（网络错误追加代理提示）、
`test/mobile_screenshot_test.dart`（连接编辑页截图用例）。

### 2026-12-07 表现轮新增

| 文件 | 作用 |
|---|---|
| `ui/widgets/markdown_text.dart` | 消息正文的 Markdown 渲染（深色样式表、无标记快路径、流式纯文本、点链接弹窗） |
| `core/models/message_split.dart` | `splitChatParts()` 把一条回复按 `<|split|>` 拆成多个气泡文本 |
| `test/markdown_text_test.dart` | 快路径 / 误判 / 流式 / 软换行 / 表格代码块溢出 |
| `test/message_split_test.dart` | 分隔符变体、空气泡、超上限合并、提示词里带标记 |
| `test/plugin_scan_test.dart` | 坏目录上报、重复 id 去重、计数口径 |

改动较大的文件：`ui/widgets/message_bubble.dart`（`displayContent` / `showActions` /
`showAttachments` 三个开关，正文走 Markdown）、`ui/screens/chat_screen.dart`
（itemBuilder 拆气泡 + 流式气泡 + 分条菜单项 + `/split`）、
`core/plugins/plugin_store.dart`（`scan()` + `PluginScanResult`）、
`core/plugins/plugin_manager.dart`（`installedCount` / `enabledCount` / `forgetBrokenDir`）、
`ui/screens/plugins_screen.dart`（问题目录卡片 + 监听）、
`ui/screens/settings_screen.dart`（`ListenableBuilder` + 计数文案 + 扩展换图标）、
`core/models/settings.dart`（`chatSplitReplies`）。

### 2026-12-07 协议轮新增

| 文件 | 作用 |
|---|---|
| `core/api/responses_adapter.dart` | OpenAI Responses API（`/v1/responses`），流式事件 `response.*` |
| `test/responses_adapter_test.dart` | 请求体字段、文本块类型、SSE 解析、代理三种写法、请求头解析 |

改动较大的文件：`core/api/backend_adapter.dart`（`resolveUrl` / `applyProxy`）、
`core/models/settings.dart`（`openaiResponses` 枚举 + `parseHeaderLines`）、
`core/api/llm_client.dart`（工厂加一支）、六个适配器（endpoint 走代理）、
`core/diagnostics/app_log.dart`（CORS 单独识别）、
`ui/screens/connections_screen.dart`（请求头编辑框 + CORS 代理输入 + 预设胶囊）。

### 2026-12-07 多模态轮新增

| 文件 | 作用 |
|---|---|
| `core/prompt/prompt_image.dart` | 多模态图片（mime + 裸 base64），带 `dataUrl` 与 800 token 估值 |
| `core/models/attachment.dart` | `AttachmentKind` / `AttachmentDraft`（待发） / `ChatAttachment`（已存） |
| `core/documents/document_extractor.dart` | txt/md/json/csv/代码 + docx 抽正文，PDF 明确拒绝，8000 字截断 |
| `core/media/sticker/sticker_service.dart` | 表情包：提示词模板 + 调生图 + `drawCaption()` 本地叠字 |
| `ui/widgets/sticker_panel.dart` | 表情面板（生成 + 网格浏览 + 点选发送 + 长按删除） |
| `test/multimodal_test.dart` | 四个适配器的多模态格式、图片挂载、文档抽取、表情提示词 |

改动较大的文件：`core/api/{openai,claude,gemini,ollama}_adapter.dart`（多模态格式）、
`core/prompt/prompt_builder.dart`（`visionImages` + `_hasPayload` + token 计入图片）、
`ui/widgets/message_bubble.dart`（图片组 / 文档卡片 / 无气泡表情）、
`ui/screens/chat_screen.dart`（附件按钮 + 待发附件条 + 表情入口）、
`core/models/settings.dart`（`supportsVision`）、`core/io/app_paths.dart`
（`attachments/`、`images/stickers/`）。

### 2026-12-06 功能轮新增

```
lib/core/prompt/chat_mode.dart                ChatMode 提示词：kChatModeInstruction / 续写提醒
lib/core/diagnostics/app_log.dart             AppLog 环形缓冲 + describeApiError 错误通俗化
lib/core/prompt/context_compressor.dart       手动压缩上下文（摘要 + 隐藏原文 + 撤销）
lib/ui/widgets/log_panel.dart                 运行日志面板（等级筛选 / 复制 / 清空）
lib/core/media/image_transcode.dart           ensurePngAvatar：任意图 → PNG（修复轮）

test/chat_mode_test.dart                      10 个：模式序列化、提示词、注入位置、宏展开
test/app_log_test.dart                        17 个：错误翻译 10 + 日志缓冲 7
test/context_compressor_test.dart             11 个：压缩 9 + 撤销 2
test/message_bubble_test.dart                 14 个：时间格式 4 + 气泡布局 5 + 摘要卡片 5
test/avatar_flow_test.dart                    9 个（修复轮）
```

### 2026-12-06 功能轮大幅修改

```
lib/core/models/chat.dart              ChatMode 枚举 + ChatSession.mode / isChatMode；extra 不再 const
lib/core/prompt/prompt_builder.dart    build(modeInstruction:)，插在 __HISTORY__ 之前（含兜底分支）
lib/state/chat_runtime.dart            setMode / _responseBudget / _fail / compressContext / undoCompression
lib/ui/widgets/message_bubble.dart     头像 + 名字·时间布局、SummaryMessageCard、formatMessageTime
lib/ui/screens/chat_screen.dart        模式胶囊、压缩对话框、错误条重做、日志入口、斜杠命令
```

### 第五轮新增

```
lib/core/prompt/tool_calls.dart              文本工具协议：解析 / 说明拼装 / 结果格式化
lib/core/search/search_service.dart          后端枚举、SearchConfig、DDG/SearXNG 解析、注册表
lib/core/plugins/search_plugin.dart          内置「联网搜索」插件（清单 + main.js）
lib/core/media/imagegen/avatar_prompt.dart   绘图风格、本地提示词构造、外貌句提取
lib/core/media/imagegen/avatar_service.dart  AI 写提示词 + 调生图模型
lib/ui/widgets/avatar_gen_dialog.dart        形象生成弹窗（提示词可改、240×240 预览）

test/tool_calls_test.dart                    14 个
test/search_service_test.dart                24 个
test/avatar_prompt_test.dart                 16 个
test/legacy_path_test.dart                   7 个（路径推导 + 真实搬迁）
test/backup_test.dart                        8 个（完整备份往返：头像/id/对话/合并/坏 JSON）
```

### 第五轮大幅修改

```
lib/core/plugins/plugin_manifest.dart    +aiTools 权限、+tools/PluginTool/PluginToolParam
lib/core/plugins/plugin_host_api.dart    +registerTool、+searchWeb
lib/core/plugins/plugin_host_impl.dart   工具注册表、搜索委托、unregisterAll 清工具
lib/core/plugins/plugin_runtime.dart     +invokeTool、_awaitSlotIfPending、tools.register/search.web 桥
lib/core/plugins/quickjs_sandbox_io.dart +__sf_slots / __sf_slot_take / soulforge.tool
lib/core/plugins/quickjs_sandbox_web.dart +takeSlot 空实现（Web 无 QuickJS）
lib/core/plugins/plugin_manager.dart     +allTools / hasTools / buildToolInstructions / invokeTool
lib/state/chat_runtime.dart              generate 拆成多轮循环、工具注入、工具消息落库
lib/core/media/media_config.dart         +searchConfig
lib/main.dart                            创建并注册 SearchService，注入 PluginManager
lib/ui/screens/settings_screen.dart      联网搜索设置 + 测试搜索按钮
lib/ui/screens/plugins_screen.dart       一键安装搜索插件（幂等、固定 id）
lib/ui/screens/character_edit_screen.dart  AI 生成形象按钮 + extensions 存提示词
lib/ui/screens/character_forge_screen.dart 生成形象 / 已生成形象
lib/ui/widgets/message_bubble.dart       +ToolMessageCard（工具调用卡片）
lib/ui/screens/chat_screen.dart          斜杠命令接到插件、帮助列出插件命令
lib/core/io/store_factory_io.dart        +migrateLegacyDataRoot / computeLegacyDataRoot
android/app/build.gradle.kts             namespace/applicationId → com.midsancode.soulforge
android/app/src/main/kotlin/...          MainActivity 迁到 com/midsancode/soulforge/
android/gradle.properties                +kotlin.jvm.target.validation.mode=warning
windows/runner/Runner.rc                 CompanyName → com.midsancode
.github/workflows/build.yml              六平台构建 + 自动发布（8 个 job）
.gitattributes                           锁死工作流/脚本行尾，二进制不转换
tool/check_workflow.dart                 本地校验工作流 YAML 结构
linux/ ios/ macos/                       flutter create 生成的平台脚手架
README.md                                下载表、构建说明、CI 约定
```

### 导入导出修复（同一轮次的补丁）

```
lib/ui/widgets/common.dart               +pickFileBytesList / lastFilePickerError
lib/ui/screens/characters_screen.dart    导入改字节、卡片 +⋮ 菜单（导出/删除）、详情弹窗改 Wrap
lib/ui/screens/settings_screen.dart      +导入完整备份、导出改 utf8.encode
lib/ui/screens/pack_dialogs.dart         角色包导入改字节（Web 可用）
lib/ui/screens/world_editor_screen.dart  世界书导入改字节（Web 可用）
lib/state/app_state.dart                 exportBackup 带 id+头像、+importBackup、+BackupImportResult
lib/state/pack_service.dart              +validateBytes
test/backup_test.dart                    新增 8 个用例
test/mobile_layout_test.dart             +4 个角色卡片/详情弹窗用例
```

### 仓库

https://github.com/MidSanCode/soulforge —— public，默认分支 `main`。
发版：`git tag v1.2.0 && git push origin v1.2.0`，CI 自动建 Release。

### 第四轮新增

```
lib/ui/widgets/common.dart   → dialogWidth / dialogHeight / RowActions / SectionHeader
test/mobile_layout_test.dart      320/360/横屏/宽屏 布局溢出闸门（33 个用例）
test/mobile_screenshot_test.dart  手机尺寸截图工具（默认 skip）
test/goldens/*.png                390×844 截图产物
```

### 第三轮新增

```
lib/core/io/chat_store.dart                   ChatStore 抽象 + 工厂门面
lib/core/io/chat_store_sqlite.dart            桌面 SQLite 实现（指纹增量写）
lib/core/io/chat_store_idb_web.dart           Web IndexedDB 实现
lib/core/io/chat_store_json.dart              兜底 JSON 实现
lib/core/io/chat_store_factory_io.dart        桌面工厂（sqlite → json）
lib/core/io/chat_store_factory_web.dart       Web 工厂（idb → json）
lib/core/io/chat_store_migration.dart         一次性迁移（保留原文件与时间戳）
lib/core/io/sqlite_schema.dart                建表语句 + 打开选项（WAL）
lib/core/io/sqlite_database.dart              按路径共享的连接池
lib/core/io/idb_database_web.dart             Web 共享 IndexedDB 连接

lib/core/usage/usage_models.dart              UsageRecord / Totals / Daily / 格式化
lib/core/usage/usage_store.dart               抽象 + 工厂门面
lib/core/usage/usage_store_sqlite.dart        桌面聚合（全部交给 SQL）
lib/core/usage/usage_store_idb_web.dart       Web 聚合（Dart 侧内存聚合）
lib/core/usage/usage_store_json.dart          兜底（上限 5000 条）
lib/core/usage/usage_store_factory_io.dart
lib/core/usage/usage_store_factory_web.dart
lib/core/usage/quota.dart                     QuotaPolicy/Status/Decision + evaluateQuota

lib/core/i18n/app_locale.dart                 Locale 映射 + context.t 扩展
assets/translations/zh-CN.json
assets/translations/en.json

lib/ui/screens/usage_screen.dart              统计页

test/chat_store_test.dart
test/usage_store_test.dart
test/quota_test.dart
tool/probe_sqlite.dart                        数据库自检脚本
```

### 第四轮大幅修改

```
lib/ui/widgets/common.dart            SectionHeader 重写、dialogWidth/Height、RowActions
lib/ui/screens/plugins_screen.dart    工具条 Row → Wrap；弹窗尺寸自适应
lib/ui/screens/connections_screen.dart  RowActions 折叠菜单；标题 Flexible
lib/ui/screens/characters_screen.dart 网格列数按屏宽、卡片高度、_MiniIcon 点击区 40dp
lib/ui/screens/chat_screen.dart       输入框提示按平台区分
lib/ui/widgets/message_bubble.dart    操作行点击区 32dp、窄屏折叠进菜单
lib/ui/screens/*.dart                 15 个 DropdownButtonFormField 加 isExpanded
```

### 第三轮大幅修改

```
pubspec.yaml                      +sqflite_common_ffi +easy_localization +hooks.user_defines
lib/core/io/repositories.dart     ChatRepository 改为委托 ChatStore
lib/core/io/app_paths.dart        databaseFile / chatMigrationMarker / usageFile
lib/core/models/settings.dart     额度字段 + ModelPricing；language 复用
lib/state/app_state.dart          持有 UsageStore + QuotaService
lib/state/chat_runtime.dart       发送前查额度、结束后记用量
lib/main.dart                     EasyLocalization 包裹 + startLocale
lib/ui/home_shell.dart            导航文案改用翻译 key
lib/ui/screens/settings_screen.dart  用量/额度入口、额度弹窗、单价弹窗、语言切换
lib/ui/screens/chat_screen.dart   额度告警条
test/helpers/repo_factory.dart    默认注入 JsonChatStore / JsonUsageStore
test/app_flow_test.dart           包 EasyLocalization + 同步 AssetLoader
```

---

## 12. 下一步建议

如果只有一个会话的时间，按这个顺序：

1. **手工验证联网搜索真的能用**（这是本轮唯一没法自动测的部分）：
   插件页装插件 → 设置里点 `测试搜索` → 聊天里问一句时效性内容，
   看有没有出现工具卡片。DuckDuckGo 的页面结构说变就变，
   解析失败时先看 `SearchService` 返回的 error。
2. **手工验证形象生成**：找一个没配 LLM 的角色点 `AI 生成形象`，
   确认走的是本地兜底（提示词有内容、不报错）；再配一个生图服务生成一次，
   看头像有没有回填、重启后还在不在。
3. **手工验证数据库真的在工作**：启动一次应用，确认
   `%APPDATA%\com.midsancode\soulforge\SoulForge\soulforge.db` 被创建，
   老 JSON 对话出现在列表里（旧包名目录会被自动搬过来），
   然后聊几句看 `usage_log` 有没有增长（设置 → 用量统计）。
4. **手工验证 IndexedDB**：`flutter build web` 后起个本地服务器打开，
   确认 Application 面板里出现 `soulforge` 数据库。
5. **把聊天页文案迁到 i18n**（用户每天看的就是那一页）。
6. **给自迭代补用量记录**（见 P1），把额度的最后一个漏洞堵上）。
7. **其余列表页也换 `RowActions`**：`personas_screen`、`regex_screen`、
   `quick_replies_screen`、`groups_screen`、`world_editor_screen` 的行尾
   还是并排图标按钮，窄屏上虽然没溢出，但标题已经被挤得很短了。

如果要动 UI，先跑 `flutter test test/mobile_layout_test.dart`；
要看实际长什么样，用 `SOULFORGE_SHOTS=1` 生成截图再看图。

如果要动存储层，先读 6.1 / 6.2 / 6.3——
它们决定了 Windows 和 Web 能不能同时构建成功。

如果要动工具调用，先读 2.3 / 2.4 和陷阱 32 / 33——
槽位协议和后处理顺序这两处改错，表现是「模型不调用工具」，
从报错上完全看不出来。
