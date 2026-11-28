# SoulForge 任务书

> 这份文档是给「下一个会话的我」看的交接说明。
> 读完这一页就能接着干活，不需要重新摸索项目。

**最后更新**：2026-11-27（第五轮）
**当前状态**：在第四轮（移动端适配）基础上加了角色形象一键生成（AI 写提示词 +
调生图模型）与 AI 工具调用能力，并内置了联网搜索插件。
包名已统一为 `com.midsancode.soulforge`，旧数据目录自动搬迁。
仓库已推到 https://github.com/MidSanCode/soulforge（public），
GitHub Actions 覆盖 Windows/Linux/macOS/iOS/Android/Web 六平台构建与自动发布。
398 个测试通过（18 个跳过），六平台 CI 构建全部成功。
导入导出已改成「读字节」链路，Web 端可以正常导入角色 / 角色包 / 世界书 / 完整备份。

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

`SearchService` 支持两种后端：

| 后端 | 说明 |
|---|---|
| DuckDuckGo | 免密钥。先试 `html.duckduckgo.com/html/`，空了或失败退到 `lite.duckduckgo.com/lite/` |
| SearXNG | 自己填实例地址，走 `/search?format=json` |

发请求和解析 HTML **故意放在 Dart 而不是插件 JS 里**，两个理由：

1. QuickJS 没有 `DOMParser`，用正则啃 HTML 的插件页面一改就崩；
2. 插件代码在 `flutter test` 里跑不起来（缺 QuickJS 原生库），
   放 JS 里等于零回归保护。现在两个解析器都是纯函数，有 24 个用例盯着。

DDG 的真实地址藏在 `?uddg=` 参数里，必须二次解码，否则拿到的是
`duckduckgo.com/l/?uddg=...` 这种跳转链。而且 **html 版和 lite 版的
结构不一样**：html 版类名在 `<a>` 上，lite 版类名在外层 `<td>` 上、
锚点是里层裸 `<a href>`——只写一个正则的话 lite 端点会解析出零条，
「兜底」等于没有。

插件保留的职责是产品逻辑：决定搜什么、截断多少字、怎么组织给模型看。
工具调用会作为**系统消息**落在对话里（`extra['tool'] = 'call' | 'result'`），
由 `ToolMessageCard` 渲染成可折叠的卡片，用户能看见 AI 到底查了什么。

### 2.6 配置与开关

- 设置 → 联网搜索：后端选择、SearXNG 地址、结果条数、`测试搜索` 按钮
  （直接显示成功/失败原因，不用去翻日志）。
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
```

**结果**：398 通过，18 跳过（其中 5 个是截图用例，默认 skip）。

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

---

## 11. 文件速查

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
