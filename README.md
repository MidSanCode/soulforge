# SoulForge

[![构建与发布](https://github.com/MidSanCode/soulforge/actions/workflows/build.yml/badge.svg)](https://github.com/MidSanCode/soulforge/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/MidSanCode/soulforge?include_prereleases&sort=semver)](https://github.com/MidSanCode/soulforge/releases)

一个用 Flutter 编写的 AI 角色扮演客户端，目标是复刻 [SillyTavern](https://github.com/SillyTavern/SillyTavern) 的核心能力，并兼容它的生态资产。

> 角色卡、世界书、预设、正则脚本、聊天记录都能和 SillyTavern 互通。

## 下载

到 [Releases](https://github.com/MidSanCode/soulforge/releases) 取对应平台的包：

| 平台 | 产物 | 说明 |
|---|---|---|
| Windows | `*-windows-x64.zip` | 解压即用 |
| Linux | `*-linux-x64.tar.gz` | 解压后跑 `bundle/soulforge` |
| macOS | `*-macos.zip` | **未签名**，首次打开要右键 → 打开 |
| Android | `*-android.apk` | debug keystore 签名，可直接安装 |
| iOS | `*-ios-unsigned.ipa` | **未签名**，需自行签名或用 AltStore 侧载 |
| Web | `*-web.zip` | 静态站点，用任意 HTTP 服务器托管 |

> 未签名的产物只适合自己测试。要正式分发，请自备证书重签。

### 自己构建

```bash
flutter pub get
flutter build windows --release   # 或 linux / macos / web / apk / ios --no-codesign
```

CI 上六个平台都是这样构建的，见 [`.github/workflows/build.yml`](.github/workflows/build.yml)。

---

## 它做了什么

### 核心对话

- **流式输出**：逐字显示生成内容，可随时停止
- **滑动候选（Swipes）**：同一位置保存多个回复，左右切换；重新生成自动成为新候选
- **消息操作**：编辑、删除、隐藏（不进提示词）、复制、从任意位置分叉对话
- **继续生成 / 替我说话**：不新增用户消息地续写，或以你的身份写一条
- **作者注（Author's Note）**：按深度注入提示，可指定 system/user/assistant 角色
- **斜杠命令**：`/continue` `/regen` `/swipe` `/impersonate` `/sys` `/branch` `/clear` `/world` `/inspect` 等

### 提示词工程

- **宏系统**：`{{char}}` `{{user}}` `{{description}}` `{{personality}}` `{{scenario}}` `{{persona}}` `{{mesExamples}}` `{{group}}` `{{model}}`，以及
  - 随机：`{{random::a,b,c}}` `{{pick::...}}`
  - 骰子：`{{roll:1d20}}` `{{roll:2d6+3}}`
  - 变量：`{{getvar::name}}` `{{setvar::name::value}}` `{{addvar::name::1}}` `{{incvar::name}}`
  - 时间：`{{time}}` `{{date}}` `{{isotime}}` `{{weekday}}`
  - 注释：`{{// 不会出现在结果里}}`
- **提示词检查器**：发送前查看每一条实际消息、来源标注、token 统计、世界书激活情况
- **上下文裁剪**：按 token 预算从最新消息往回保留，超出部分自动丢弃并提示

### 世界书（World Info）

- 关键词触发、常驻条目、主/次关键词四种逻辑组合（any / all / notAll / notAny）
- 整词匹配、区分大小写、按概率触发
- 递归扫描（已激活条目的内容再次参与匹配）
- 插入位置：角色定义前 / 后 / 聊天深度
- 同组互斥、order 优先级、token 预算裁剪
- sticky / cooldown / delay 生命周期控制
- 角色卡内嵌世界书（`character_book`）+ 对话级 + 全局三级叠加

### 后端支持

| 后端 | 接口 | 说明 |
|---|---|---|
| OpenAI 兼容 | `/v1/chat/completions` | OpenAI、DeepSeek、Moonshot、OpenRouter、Groq、Together、LM Studio、vLLM、llama.cpp |
| Anthropic | `/v1/messages` | system 自动拆分，消息自动交替合并 |
| Google Gemini | `generativelanguage` | 安全过滤自动放开以适配角色扮演 |
| Ollama | `/api/chat` | 本地模型，支持自动拉取模型列表 |
| KoboldCpp | `/api/v1/generate` | 单字符串 prompt 拼接 |
| Text Generation WebUI | OpenAI 兼容 | — |

所有连接支持：自定义 Base URL、额外请求头、额外请求体、流式开关、上下文/回复 token 上限、连接测试、模型列表拉取。

### 生态兼容

| 资产 | 读 | 写 |
|---|---|---|
| 角色卡 PNG（tEXt `chara` chunk） | ✅ | ✅ |
| 角色卡 V1 / V2 / V3 JSON | ✅ | ✅（V2） |
| 松散 JSON（TavernAI / CAI 字段） | ✅ | — |
| 世界书 JSON（ST 扁平格式） | ✅ | ✅ |
| 聊天记录 JSONL | ✅ | ✅ |
| 预设 JSON | ✅ | ✅ |
| 正则脚本（ST Regex 扩展语义） | ✅ | ✅ |
| 快捷回复 | ✅ | ✅ |
| 完整备份 | ✅ | ✅ |

### 扩展机制

- **正则脚本**：作用域可选用户输入 / AI 输出 / 提示词 / 界面显示 / 斜杠命令，支持 `$1` 分组引用与 `{{match}}`，可选宏替换
- **快捷回复**：一键发送、填入输入框、或触发斜杠命令
- **扩展清单**：可安装的后端 / 提示词处理器 / TTS / 图片生成扩展（manifest 驱动）
- **QuickJS 插件**：真正的 JavaScript 沙箱插件，详见下节

### AI 自迭代

让 AI 自己改角色设定，但**每一次改动都留档，可随时恢复**。

- **手动迭代**：写下「让她的性格更冷淡一些」，AI 生成字段级提案，界面显示逐行 diff，确认后应用
- **失败也留记录**：AI 返回非法 JSON、网络超时都会写一条带 `failed` 与错误原因的记录
- **两级恢复**：
  - 字段级回滚 —— 若迭代后你又手动改过，会检出冲突并提示
  - 整角色快照恢复 —— 记录里存了完整 V2 JSON，一键回到迭代前/后的整体状态
- **回滚本身也留记录**，历史链完整可追溯

记录存储为一条一文件的可读 JSON，手工也能恢复：

```
iterations/<characterId>/<batchId>.json
iterations/<characterId>/index.json     摘要索引
```

### AI 锻造角色

- **从零创建**：一句话概念 → 完整角色卡（名称、描述、性格、场景、开场白、对话示例、标签）
- **先预览再保存**：生成后每个字段都可编辑，满意才落盘
- **本地完整性分析**：`CharacterForge.analyze()` 不花 token 就能指出缺什么
  （描述太短、没有开场白、`{{user}}`/`{{char}}` 写反、描述超过 6000 字等）
- **按需生成建议**：只对真正缺失的字段调 AI，省额度

### 插件系统（QuickJS）

插件用 JavaScript 编写，跑在 QuickJS 沙箱里。

**安全模型三层**：清单声明 → 用户授权 → 运行时校验。默认拒绝，没批准的能力一律不可用。

**25 种权限**，覆盖：角色读写、对话读写、世界书、设置、网络、文件、剪贴板、通知、
提示词/输出拦截、斜杠命令、AI 调用、语音、立绘控制、AI 迭代、定时任务、跨插件数据。

**未验证插件强警告**：没有有效签名的插件首次启用时，会弹出**不可点外部关闭**的警告，
逐条列出后果（没人审核过代码、可能含恶意行为、权限会真的生效、损坏数据无法追责），
必须明确点「我已知悉风险，仍然启用」。绕过 UI 直接调 `enable()` 也会被拒绝。

**插件能做的事**：

| 类别 | 能力 |
|---|---|
| 角色 | 列表、读取、改字段、新建 |
| 对话 | 列会话、读消息、追加消息 |
| 世界书 | 列表、启停条目 |
| 网络 | HTTP 请求（仅 http/https） |
| 存储 | 插件私有 KV |
| 界面 | 通知、剪贴板、UI 面板 |
| 拦截 | 提示词处理器、AI 输出处理器 |
| 命令 | 注册斜杠命令 |
| 语音 | 朗读、停止 |
| 立绘 | 表情、动作、变换、口型同步 |
| AI | 触发自迭代（**强制留记录，插件绕不过**）、查迭代历史 |

JS 侧两种调用方式：

```javascript
// 同步只读：直接从宿主内存返回
var chars = soulforge.api.readSync('characters.list', {});

// 异步：走队列，宿主执行后回调
soulforge.api.call('notify', { title: '示例', message: '你好' }, function (r) { ... });
```

**Web 端限制**：`flutter_js` 依赖 `dart:ffi`，浏览器里没有 QuickJS。
Web 端插件可安装、可管理、可授权，但无法运行（界面有明确提示）。

### 预留接口

以下能力已定义完整接口，等待接入具体实现：

| 接口 | 文件 | 用途 |
|---|---|---|
| `SpeechSynthesisService` | `core/media/speech_service.dart` | 语音输出（含口型同步事件） |
| `SpeechRecognitionService` | 同上 | 语音输入 |
| `CharacterSpriteRenderer` | `core/media/sprite_renderer.dart` | 动态立绘（Live2D 式） |

`NullSpeechService` / `NullSpriteRenderer` 是空实现，调用方据此降级，
不需要判空。插件也能通过 `tts` / `sprite:control` 权限驱动这两个能力。

---

## 快速开始

### 环境要求

- Flutter 3.44+（Dart 3.12+）
- Windows 构建需要 Visual Studio 2022（含 C++ 桌面开发工作负载）
- Android 构建需要 Android SDK

### 运行

```bash
flutter pub get
flutter run -d windows     # 或 chrome / android
```

### 打包

```bash
flutter build windows --release
# 产物：build/windows/x64/runner/Release/soulforge.exe
```

### 首次使用

1. 打开 **设置 → API 连接**，新建一个连接
2. 填入 Base URL、模型名、API Key（本地模型通常不需要 Key）
3. 点 **测试连接** 确认可用
4. 到 **角色** 页导入 PNG 角色卡，或新建角色
5. 点角色上的对话图标开始聊天

### 测试

```bash
flutter test          # 196 个单元 + widget 测试（13 个 QuickJS 测试在 VM 环境跳过）
flutter analyze lib   # 静态分析
```

### 构建

```bash
flutter build windows --release   # 桌面
flutter build web --release       # Web
```

> Web 构建的关键：所有 `dart:io` / `dart:ffi` 依赖都必须走条件导入。
> 存储层（`core/io/file_store.dart`）与 QuickJS（`core/plugins/quickjs_sandbox.dart`）
> 都已按此处理。

---

## 数据目录

默认在系统应用支持目录下（Windows 通常是
`%APPDATA%\com.midsancode\soulforge\SoulForge`），
可在 **设置 → 数据目录** 查看完整路径。

> 旧版本（包名 `com.soulforge`）的数据目录是
> `%APPDATA%\com.soulforge\soulforge\SoulForge`。
> 升级后首次启动会自动整棵复制到新位置（只复制不删除），
> 确认数据都在之后旧目录可以手动删掉。

```
SoulForge/
  characters/   <id>.png（含内嵌卡片）+ <id>.json
  chats/        <characterId>/<chatId>.json
  worlds/       <id>.json
  presets/      <id>.json
  personas/     <id>.json
  regex/        <id>.json
  quickreplies/ quickreplies.json
  extensions/   <id>.json
  plugins/      <pluginId>/plugin.json + main.js + data/
  iterations/   <characterId>/<batchId>.json + index.json
  settings.json（含所有连接配置）
  groups.json
```

所有数据纯本地存储，不上传任何服务器。

> Web 端存储落在浏览器 localStorage（二进制以 base64 保存）。
> 目录是虚拟的，通过键前缀模拟。

### 示例资产

`examples/` 目录里有一份可直接导入的角色卡与世界书，包含详细的设计说明：

```bash
dart run tool/seed_examples.dart examples   # 重新生成
```

- `艾瑟利亚大陆.json` — 世界书，演示常驻条目、主/次关键词逻辑、深度注入
- `莱拉.json` — 角色卡，演示多段描述、`<START>` 示例、内嵌世界书

---

## 文档

- [README.md](README.md) — 本文，功能清单与快速开始
- [docs/TASKBOOK.md](docs/TASKBOOK.md) — **任务书**：本轮完成情况、架构决策、TODO 清单、已知陷阱
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — 设计决策与实现细节（为什么用 PNG、世界书触发流程、SSE 分片陷阱、Token 估算取舍等）
- [docs/PROJECT_STRUCTURE.md](docs/PROJECT_STRUCTURE.md) — 完整文件清单、代码统计、验证状态
- [docs/SFPACK_SPEC.md](docs/SFPACK_SPEC.md) — `.sfpack` 包格式规范
- [examples/README.md](examples/README.md) — 示例资产的设计说明

---

## 架构

```
lib/
  main.dart                    应用入口 + 启动屏 + PluginManager
  core/
    models/                    纯数据模型，无 Flutter 依赖
      character.dart           CharacterCard（V1/V2/V3 兼容）
      chat.dart                ChatMessage / ChatSession / CharacterGroup
      world_info.dart          WorldInfoBook / WorldInfoEntry
      preset.dart              Preset / PromptTemplate / SamplerSettings / Persona / AuthorNote
      settings.dart            AppSettings / ConnectionProfile / ApiBackend
      extensions.dart          RegexScript / QuickReply / ExtensionManifest
    io/
      file_store.dart          跨平台存储接口（关键：让 Web 可编译）
      io_file_store.dart       真实文件系统实现
      web_file_store.dart      localStorage 实现
      store_factory.dart       条件导入工厂
      png_card_codec.dart      PNG tEXt chunk 读写 + CRC32 + zlib stored 块
      app_paths.dart           目录结构 + JsonStore（跨平台）
      repositories.dart        各实体的持久化仓库
    prompt/
      macro_engine.dart        宏展开（含变量、骰子、随机、时间）
      world_info_scanner.dart  世界书触发引擎
      tokenizer.dart           CJK 感知的 token 估算与预算裁剪
      prompt_builder.dart      提示词组装流水线
    api/
      backend_adapter.dart     适配器基类
      openai_adapter.dart      OpenAI 兼容 + SSE 解析
      claude_adapter.dart      Anthropic Messages
      gemini_adapter.dart      Gemini streamGenerateContent
      ollama_adapter.dart      Ollama + KoboldCpp
      llm_client.dart          统一入口与工厂
    iteration/
      iteration_engine.dart    提示词组装 + JSON 解析 + 字段读写（纯函数）
      iteration_record.dart    IterationRecord / FieldChange / IterationHistory
      iteration_store.dart     记录落盘（一条一文件 + 索引）
      iteration_service.dart   调用 LLM、应用、回滚、快照恢复
      character_forge_service.dart  AI 锻造角色与完善建议
    plugins/
      plugin_manifest.dart     清单、25 种权限、来源、命令声明
      plugin_permissions.dart  权限守卫（默认拒绝）
      plugin_host_api.dart     宿主 API 抽象 + DTO
      plugin_host_impl.dart    宿主 API 实现（每方法首行校验权限）
      plugin_runtime.dart      单插件实例：加载、同步桥、异步泵、命令
      plugin_manager.dart      门面：安装、授权、启用、泵
      plugin_store.dart        插件文件与私有存储
      quickjs_types.dart       平台无关类型
      quickjs_sandbox_io.dart  桌面 QuickJS（flutter_js + dart:ffi）
      quickjs_sandbox_web.dart Web 空实现
      quickjs_sandbox.dart     条件导入门面
    media/
      speech_service.dart      语音输出/输入接口（预留）
      sprite_renderer.dart     动态立绘接口（预留）
    lgdf/                      .sfpack 包格式（编解码、校验、RSA 签名）
  state/
    app_state.dart             全局状态（ChangeNotifier）
    chat_runtime.dart          单次对话运行时（流式、swipe、正则、世界书状态）
    pack_service.dart          .sfpack 导入导出服务
  ui/
    theme.dart                 深色「锻造炉」主题
    home_shell.dart            导航壳（6 个入口）+ 插件泵定时器
    screens/                   16 个页面
    widgets/                   头像、消息气泡、通用组件
```

**分层原则**：`core/` 基本不依赖 Flutter（`media/` 与 `plugins/` 用到 `flutter/foundation` 是有意取舍）；
`state/` 只依赖 `core/`；`ui/` 只依赖 `state/` 与自身。

---

## 与 SillyTavern 的差异

已经实现的：角色卡读写、世界书触发逻辑、宏系统、预设结构、正则脚本、
滑动候选、作者注、斜杠命令、上下文裁剪、群聊（四种发言策略）、
六种后端协议、扩展 manifest 管理、**AI 自迭代（含记录与回滚）**、
**AI 锻造角色**、**QuickJS 插件系统（权限 + 沙箱）**。

尚未实现（后续可补，详见 [docs/TASKBOOK.md](docs/TASKBOOK.md) 第 4 节）：

- 向量化世界书（需要 embedding 后端）
- 群聊 `natural` 策略依赖模型遵循 `Name:` 格式，小模型可能不稳定
- 具体 TTS 引擎实现（接口已预留）
- 动态立绘渲染器实现（接口已预留）
- 图片生成集成（Stable Diffusion / ComfyUI）
- 插件超时的强制中断（当前只能拒绝结果，不能打断死循环）
- 插件签名验证（字段与算法已就位，安装时未校验）
- 多语言 UI 切换（当前为中文）

---

## 持续集成

[`.github/workflows/build.yml`](.github/workflows/build.yml) 覆盖六个平台，两种触发方式：

**手动多选**：Actions → 构建与发布 → Run workflow，六个平台各一个复选框，
想构建哪个勾哪个；再勾上「构建完成后创建 Release」就会打包上传。

**打 tag 发版**：推一个 `v*` 的 tag 就会全平台构建并自动建 Release。

```bash
git tag v1.2.0
git push origin v1.2.0
```

几个约定：

- 版本号取自 `pubspec.yaml` 的 `version:`，产物名里带完整版本（含 `+build`）
- 手动触发的 Release tag 是 `v<版本>-build.<run_number>`，不会和正式 tag 撞车
- 某个平台挂了不会阻塞其它平台发布（`always() && !cancelled()`）
- Web 产物的 `--base-href` 是 `/`；要部署到 GitHub Pages 子路径时改成 `/soulforge/`
- 改完工作流先本地校验一遍结构：`dart run tool/check_workflow.dart`

---

## 许可

MIT
