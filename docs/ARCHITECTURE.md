# SoulForge 架构说明

本文深入说明 SoulForge 的关键设计决策与实现细节，供二次开发参考。

---

## 分层与依赖方向

```
ui/  ──依赖──>  state/  ──依赖──>  core/
```

`core/` 完全不 import `package:flutter`，因此可以在纯 Dart 环境下跑单元测试
（`flutter test` 的 VM 目标，不需要 widget 环境）。

这条约束是刻意的：角色卡编解码、世界书触发、提示词组装、宏展开这些
「逻辑密集但无 UI」的部分，是整个应用最容易出错的地方，必须能独立测试。

---

## 角色卡：为什么用 PNG 而不是 JSON

SillyTavern 生态的事实标准是「PNG 头像 + 内嵌 base64 卡片」。

一张角色卡 PNG 的结构：

```
89 50 4E 47 0D 0A 1A 0A      ← PNG signature
[IHDR chunk]
tEXt "chara" = base64(JSON)  ← V2 卡片数据
[其他 IDAT 等块]
[IEND chunk]
```

`PngCardCodec` 做的事：

1. **读**：遍历 chunk，遇到 `tEXt` 就解析 `keyword\0value`；对 `chara` / `ccv3` / `character`
   逐个尝试 base64 解码 → JSON 解析 → `CharacterCard.fromJson`。
2. **写**：在 IHDR 之后插入新的 `tEXt` 块（PNG 规范建议元数据靠前），
   同时**跳过旧的角色卡块**，避免重复写入导致文件膨胀。每个块都计算 CRC32。

注意点：

- 大小端：PNG 长度字段是 big-endian，`_readUint32` / `_uint32` 处理了这一点
- CRC32：使用标准多项式 `0xEDB88320`，覆盖 `type + data`
- 占位图：`placeholderPng` 手写了一个最小 PNG，IDAT 用 zlib 的 **stored 块**
  （无压缩），避免引入压缩库。虽然文件大，但只用于没有头像的角色，可接受

`tEXt` 的值必须是 latin1 可编码的——base64 输出只含 ASCII，所以安全。
如果直接把中文 JSON 塞进 tEXt 会出问题，这是为什么必须 base64。

---

## 世界书触发：比想象中复杂

`WorldInfoScanner.scan` 的完整流程：

```
1. 常驻条目（constant=true）先入队，不看关键词
2. 关键词匹配：
   - 主关键词（keys）+ 次关键词（secondaryKeys）
   - 四种逻辑：any / all / notAll / notAny
   - 大小写、整词匹配（用 \p{L}\p{N} 做边界，兼容 CJK）
   - 概率触发（probability < 100 时随机丢弃）
3. 递归扫描（可选）：
   - 把已激活条目的 content 拼进扫描文本，重新匹配
   - 最多 5 轮，防止循环触发
4. 分组互斥：同 group 只保留 order 最高的一条
5. 按 order 降序排序
6. Token 预算裁剪：超预算的条目跳过，但继续尝试更小的条目
```

**生命周期控制**（sticky / cooldown / delay）需要跨轮次状态，
存在 `WorldInfoRuntimeState` 里，随对话元数据持久化：

- `sticky`：命中后保持 N 轮，期间无需关键词
- `cooldown`：命中后 N 轮内不再触发
- `delay`：至少 N 轮之后才可能触发

**整词匹配的坑**：`\b` 在 CJK 语境下不可靠（中文字符之间没有词边界）。
所以用 `[^\p{L}\p{N}]` 显式构造边界，并加 `unicode: true`。

---

## 提示词构建：顺序即语义

`PromptBuilder.build` 严格按 ST 的段顺序拼装：

```
system_prompt
  ↓
worldInfoBefore        ← 位置为 before_char 的激活条目
  ↓
charDescription
  ↓
charPersonality
  ↓
scenario
  ↓
personaDescription
  ↓
worldInfoAfter         ← 位置为 after_char 的激活条目
  ↓
dialogueExamples
  ↓
[chatHistory]          ← 占位符，按 token 预算裁剪后填入
  ↓
jailbreak / post_history_instructions
  ↓
+ 深度注入（作者注、atDepth 世界书）插进 chatHistory 中间
+ assistant prefill 追加到末尾
```

两个关键处理：

1. **占位符机制**：`chatHistory` 在遍历提示词段时只放一个
   `source == '__HISTORY__'` 的空消息，等历史裁剪完再整体替换。
   这样历史裁剪能拿到「固定部分已占用多少 token」的准确值。

2. **相邻 system 合并**：很多后端（尤其是 Claude 和部分 OpenAI 兼容实现）
   不接受连续两条 system 消息。`_mergeSystemMessages` 把相邻的非 marker
   系统消息合并成一条。marker 段（如主提示词）保留独立，避免语义混淆。

**上下文裁剪**：从最新消息往回累加，直到超出
`maxContextTokens - fixedTokens - maxResponseTokens` 就停。
`trimmedMessages` 记录被丢弃的条数，在提示词检查器里提示用户。

---

## Token 估算：为什么自己写

准确的做法是接 tiktoken 或让后端返回 usage。但：

- tiktoken 的 Dart 移植体积大、词表文件几十 MB
- 首次构建提示词时还没有 usage 数据

所以 `Tokenizer` 用启发式估算：

- CJK 字符（`\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uac00-\ud7af`）
  按 **1 字 = 1 token**（主流 BPE 词表对中文大致如此）
- 英文单词按 **4 字符 = 1 token**
- 标点符号各算 1 token

对上下文预算规划来说，这个精度足够（误差通常 ±15%）。
真正的 usage 从后端响应里读取，展示在界面上。

---

## 宏引擎：迭代展开

宏可能嵌套：`{{getvar::name_{{user}}}}`。

`expand` 的做法是**反复替换直到不再变化**，最多 `maxDepth` 轮：

```dart
while (changed && iterations <= maxDepth) {
  result = result.replaceAllMapped(_macroPattern, ...);
}
```

`_macroPattern` 是 `\{\{([^{}]*)\}\}`——注意 `[^{}]*` 不允许嵌套花括号，
这保证每次替换的是最内层。外层宏在内层展开后自然暴露出来。

支持的语法分三类：

| 类型 | 示例 |
|---|---|
| 无参 | `{{char}}` `{{user}}` `{{description}}` `{{random}}` |
| 双冒号 | `{{random::a,b}}` `{{setvar::x::1}}` `{{getvar::x}}` |
| 单冒号 | `{{roll:1d20}}` `{{time:HH:mm}}` |

`setvar` / `addvar` / `incvar` 会写入 `_pendingSets`，调用方读
`pendingVariables` 持久化到对话元数据。

未知宏**保持原样**而不是清空——这样用户的拼写错误能立刻看出来。

---

## 后端适配：三种协议形态

| 形态 | 代表 | 特点 |
|---|---|---|
| messages 数组 | OpenAI、Claude、Gemini、Ollama | 结构相似但字段名不同 |
| 单字符串 prompt | KoboldCpp | 需要把消息拼成带角色前缀的文本 |

`BackendAdapter` 定义两个必须实现的方法：

```dart
Stream<GenerationChunk> generate(GenerationRequest, http.Client);
Future<String> generateOnce(GenerationRequest, http.Client);
```

**SSE 解析的共同陷阱**：网络分片不等于行边界。一个 `data: {...}` 可能被切成两半。
所有适配器都用同一个模式：

```dart
buffer.write(decoder.convert(bytes));
final content = buffer.toString();
buffer.clear();
final lines = content.split('\n');
final tail = lines.removeLast();       // 最后一段可能不完整
if (tail.trim().isNotEmpty) buffer.write(tail);  // 留到下一轮
```

**Claude 的特殊处理**：
- `system` 必须单独放到顶层 `system` 字段，不能放进 messages
- user / assistant 必须交替，相邻同角色要合并
- 必须以 user 开头，必要时补一条

**Gemini 的特殊处理**：
- 角色名是 `user` / `model`（不是 assistant）
- `systemInstruction` 单独字段
- 安全过滤要显式设成 `BLOCK_NONE`，否则角色扮演会被大量拦截

**Kobold 的特殊处理**：
- 消息要拼成 `User: xxx\nCharacter: yyy\n` 的文本
- 参数名不同：`max_length`、`rep_pen`、`stop_sequence`

---

## 状态管理：为什么不用 Provider/Riverpod

数据规模是「个人使用」级别：几十个角色、几百段对话、几本世界书。
全量驻留内存 + 写入时落盘，比引入数据库或复杂状态库更直接。

- `AppState extends ChangeNotifier`：全局数据 + 各仓库
- `ChatRuntime extends ChangeNotifier`：单次对话的运行时（流式文本、swipe、
  世界书状态、正则应用）

`ChatRuntime` 是**每次进入聊天页新建**的，退出时 `persistRuntime()` 把
世界书状态和变量写回对话元数据。这样多个对话可以并行打开，互不干扰。

**原子写入**：`JsonStore.writeAtomic` 先写 `.tmp` 再 rename。
避免写到一半崩溃导致对话文件损坏——这是聊天记录最重要的数据。

---

## 正则脚本：作用域与分组引用

ST 的正则语义里有几个容易忽略的点：

1. **`findRegex` 可以带 flags**：`/pattern/gi` 形式。`parse()` 拆出 pattern
   和 flags，`buildRegExp()` 组装。非法正则**退化为字面量匹配**而不是抛异常
   ——一条写错的规则不应该让整个应用崩溃。

2. **`$1` 与 `{{match}}` 两种引用**：
   ```dart
   result.replaceAllMapped(regex, (match) {
     var out = replacement;
     out = out.replaceAll('{{match}}', match.group(0) ?? '');
     for (var i = 1; i <= match.groupCount; i++) {
       out = out.replaceAll('\$$i', match.group(i) ?? '');
     }
     return out;
   });
   ```

3. **作用域分离**：`userInput` / `aiOutput` / `prompt` / `display` 四个独立
   位置。同一条规则可以只在显示时生效而不影响提示词——这对「清理界面
   但不污染模型上下文」的场景很关键。

---

## 群聊调度：策略与解析

`GroupTurnScheduler` 实现四种策略：

- **list**：找发言次数最少的成员（并列按顺序），且不连续同一人
- **pooled**：从「非上一发言者」中随机
- **manual**：用户显式指定
- **natural**：提示模型以 `Name:` 开头，事后解析

`natural` 的解析要处理几种写法：

```
Alice: 你好
Bob：我在这里        ← 全角冒号
**Alice**: 嗯        ← markdown 加粗
```

`parseSpeakerFromResponse` 按名字长度降序遍历，避免短名字误匹配长名字前缀
（比如成员有 `Al` 和 `Alice`，`Alice: hi` 应该匹配 `Alice` 而不是 `Al`）。

---

## 已知限制

- **Token 估算**是启发式的，与真实 tokenizer 有偏差
- **递归扫描**最多 5 轮，极端配置下可能漏掉深层触发
- **群聊**的 `natural` 策略依赖模型遵循格式，小模型可能不听话
- **扩展系统**只实现了 manifest 管理，未实现 JavaScript 沙箱执行
- **向量化世界书**未实现（需要 embedding 后端）

这些都在 README 的「尚未实现」里列明了。
