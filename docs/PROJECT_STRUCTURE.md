# 项目结构清单

> 最后更新：2026-11-26（本轮加入 AI 自迭代、AI 锻造、QuickJS 插件、跨平台存储）

```
SoulForge/
├── lib/                              ~24,000 行 Dart
│   ├── main.dart                     应用入口 + 启动屏 + PluginManager
│   ├── core/                         纯 Dart（media/ 与 plugins/ 用 flutter/foundation）
│   │   ├── models/                   2,600 行
│   │   │   ├── character.dart        CharacterCard（V1/V2/V3 解析、导出）
│   │   │   ├── chat.dart             ChatMessage / ChatSession / CharacterGroup
│   │   │   ├── world_info.dart       WorldInfoBook / WorldInfoEntry
│   │   │   ├── preset.dart           Preset / PromptTemplate / Sampler / Persona / AuthorNote
│   │   │   ├── settings.dart         AppSettings / ConnectionProfile / ApiBackend
│   │   │   └── extensions.dart       RegexScript / QuickReply / ExtensionManifest
│   │   ├── io/                       1,700 行
│   │   │   ├── file_store.dart       跨平台存储接口
│   │   │   ├── io_file_store.dart    真实文件系统实现
│   │   │   ├── web_file_store.dart   localStorage 实现（二进制 base64）
│   │   │   ├── store_factory.dart    条件导入工厂
│   │   │   ├── store_factory_io.dart
│   │   │   ├── store_factory_web.dart
│   │   │   ├── png_card_codec.dart   PNG tEXt 读写、CRC32、zlib stored
│   │   │   ├── app_paths.dart        目录结构、JsonStore
│   │   │   └── repositories.dart     11 个实体仓库
│   │   ├── prompt/                   1,400 行
│   │   │   ├── macro_engine.dart     宏展开
│   │   │   ├── world_info_scanner.dart  世界书触发
│   │   │   ├── tokenizer.dart        CJK token 估算
│   │   │   ├── prompt_builder.dart   提示词组装
│   │   │   └── group_scheduler.dart  群聊发言调度
│   │   ├── api/                      1,100 行
│   │   │   ├── backend_adapter.dart  适配器基类
│   │   │   ├── openai_adapter.dart   OpenAI 兼容 + SSE
│   │   │   ├── claude_adapter.dart   Anthropic Messages
│   │   │   ├── gemini_adapter.dart   Gemini
│   │   │   ├── ollama_adapter.dart   Ollama + KoboldCpp
│   │   │   └── llm_client.dart       工厂与统一入口
│   │   ├── iteration/                2,600 行  ← 本轮新增
│   │   │   ├── iteration_engine.dart         提示词组装 + JSON 解析 + 字段读写
│   │   │   ├── iteration_record.dart         IterationRecord / FieldChange / IterationHistory
│   │   │   ├── iteration_store.dart          记录落盘（一条一文件 + index.json）
│   │   │   ├── iteration_service.dart        调 LLM、应用、回滚、快照恢复
│   │   │   └── character_forge_service.dart  AI 锻造角色与完善建议
│   │   ├── plugins/                  3,600 行  ← 本轮新增
│   │   │   ├── plugin_manifest.dart          清单、25 种权限、来源、命令
│   │   │   ├── plugin_permissions.dart       权限守卫（默认拒绝）
│   │   │   ├── plugin_host_api.dart          宿主 API 抽象 + DTO
│   │   │   ├── plugin_host_impl.dart         宿主 API 实现（每方法首行校验）
│   │   │   ├── plugin_runtime.dart           单插件：加载、同步桥、异步泵、命令
│   │   │   ├── plugin_manager.dart           门面：安装、授权、启用、泵
│   │   │   ├── plugin_store.dart             插件文件与私有存储、安装校验
│   │   │   ├── quickjs_types.dart            平台无关类型
│   │   │   ├── quickjs_sandbox_io.dart       桌面 QuickJS（flutter_js + dart:ffi）
│   │   │   ├── quickjs_sandbox_web.dart      Web 空实现
│   │   │   └── quickjs_sandbox.dart          条件导入门面
│   │   ├── media/                    700 行  ← 本轮新增（接口预留）
│   │   │   ├── speech_service.dart   TTS / STT 接口 + NullSpeechService
│   │   │   └── sprite_renderer.dart  动态立绘接口 + NullSpriteRenderer + 注册表
│   │   └── lgdf/                     2,500 行  .sfpack 包格式
│   │       ├── lgdf_models.dart
│   │       ├── lgdf_project.dart
│   │       ├── lgdf_validator.dart
│   │       ├── lgdf.dart
│   │       ├── rsa_signature.dart
│   │       └── sfpack_codec.dart
│   ├── state/                        2,200 行
│   │   ├── app_state.dart            全局数据 + 11 个仓库编排
│   │   ├── chat_runtime.dart         单次对话运行时
│   │   └── pack_service.dart         .sfpack 导入导出
│   └── ui/                           9,000 行
│       ├── theme.dart                深色「锻造炉」主题
│       ├── home_shell.dart           导航壳（6 个入口）+ 插件泵定时器
│       ├── screens/                  16 个页面
│       │   ├── chats_screen.dart          对话列表
│       │   ├── chat_screen.dart           聊天主界面
│       │   ├── characters_screen.dart     角色库（含 AI 锻造/迭代入口）
│       │   ├── character_edit_screen.dart 角色编辑（4 标签）
│       │   ├── character_forge_screen.dart AI 锻造角色  ← 本轮新增
│       │   ├── iteration_screen.dart      AI 迭代与历史  ← 本轮新增
│       │   ├── iteration_screen_host.dart 按 id 打开迭代  ← 本轮新增
│       │   ├── plugins_screen.dart        插件管理（含强警告弹窗）← 本轮新增
│       │   ├── groups_screen.dart         群聊管理
│       │   ├── world_editor_screen.dart   世界书列表 + 编辑器
│       │   ├── preset_editor_screen.dart  预设编辑
│       │   ├── personas_screen.dart       用户人格
│       │   ├── regex_screen.dart          正则脚本
│       │   ├── quick_replies_screen.dart  快捷回复
│       │   ├── connections_screen.dart    API 连接
│       │   ├── settings_screen.dart       设置（AI 能力/插件/媒体分区）
│       │   ├── pack_dialogs.dart          sfpack 导入导出对话框
│       │   └── prompt_inspector_sheet.dart 提示词检查器
│       └── widgets/
│           ├── avatar.dart           角色/人格头像
│           ├── message_bubble.dart   消息气泡（含 swipe 控件）
│           └── common.dart           通用组件 + 文件选择（跨平台）
├── test/                             3,800 行 / 209 个测试（196 通过 + 13 跳过）
│   ├── core_test.dart                模型、编解码、宏、世界书、提示词
│   ├── iteration_test.dart           迭代引擎、锻造分析、记录持久化  ← 本轮新增
│   ├── plugin_test.dart              权限、清单、守卫、沙箱、管理器  ← 本轮新增
│   ├── app_flow_test.dart            应用级集成
│   ├── pack_service_test.dart        sfpack 导入导出
│   ├── sfpack_test.dart              编解码与校验器
│   ├── rsa_signature_test.dart       RSA 签名
│   ├── openssl_interop_test.dart     与 OpenSSL 互操作
│   ├── group_scheduler_test.dart     群聊调度
│   ├── widget_test.dart              组件渲染
│   └── helpers/repo_factory.dart     测试辅助
├── tool/
│   ├── seed_examples.dart            生成示例数据
│   ├── seed_sfpack.dart              生成示例 sfpack
│   └── verify_sfpack.dart            独立校验器
├── examples/                         可直接导入 ST 的示例资产
├── docs/
│   ├── TASKBOOK.md                   **任务书：交接说明、架构决策、TODO**
│   ├── ARCHITECTURE.md               设计决策与实现细节
│   ├── PROJECT_STRUCTURE.md          本文
│   └── SFPACK_SPEC.md                .sfpack 包格式规范
├── web/                              Web 构建入口
├── windows/                          Windows 构建
├── android/                          Android 构建（未验证）
├── README.md
└── pubspec.yaml
```

## 依赖

| 包 | 用途 |
|---|---|
| `http` | 所有后端请求、插件网络权限 |
| `path_provider` | 数据目录定位（桌面/移动） |
| `file_picker` | 角色卡/世界书/插件导入导出 |
| `intl` | 日期格式化 |
| `uuid` | （预留） |
| `crypto` | （预留） |
| `archive` | charx 解压、sfpack |
| `collection` | （预留） |
| `flutter_markdown` | （预留，markdown 渲染） |
| `flutter_js` | QuickJS 插件运行时（桌面/移动） |
| `web` | Web 端 localStorage（仅 Web 编译） |

核心逻辑（PNG 编解码、CRC32、zlib、tokenizer、宏引擎、RSA 签名、
存储抽象、QuickJS 沙箱封装）全部手写，除 `flutter_js` 外不依赖第三方。

## 验证状态

| 项目 | 结果 |
|---|---|
| `flutter analyze lib` | 0 error（1 条 info：`prefer_initializing_formals`，有意保留） |
| `flutter analyze`（含 test/tool） | 0 error（少量 unused import warning） |
| `flutter test` | **196 passed, 13 skipped** |
| `flutter build windows --release` | 成功（161s） |
| `flutter build web --release` | 成功（145s，√ Built build\web） |
| 跨平台存储 | 桌面走真实文件系统，Web 走 localStorage |
| 插件运行时 | 桌面可用；Web 不可用（有明确提示）；`flutter test` 环境无原生库故跳过 |

### 13 个跳过的测试

全部是 QuickJS 真实执行相关的测试。`flutter test` 的 VM 环境没有
`quickjs_c_bridge.dll`（原生库只打进应用构建产物），
测试用 `QuickJsSandbox.probeAvailability()` 探测后跳过。

其中有一个测试 `运行时不可用时给出明确提示` **不跳过**，
它验证降级路径正确：无原生库时 `enable()` 返回清晰错误且插件保持禁用。

### 手动验证建议

插件真实执行逻辑没有自动化覆盖，需手动验证：

```powershell
flutter run -d windows
# 1. 角色页 → AI 锻造角色 → 输入概念 → 生成 → 保存
# 2. 角色详情 → AI 迭代 → 下指令 → 看 diff → 应用 → 回滚
# 3. 插件页 → 安装示例 → 授权 → 启用 → 看日志
```
