# 示例文件

这些文件演示 SoulForge 的数据格式，也都能直接导入 SillyTavern。

重新生成：

```bash
dart run tool/seed_examples.dart examples
```

## 文件说明

| 文件 | 类型 | 导入方式 |
|---|---|---|
| `艾瑟利亚大陆.json` | 世界书（SillyTavern 扁平格式） | 世界书页 → 导入 |
| `莱拉.json` | 角色卡（Character Card V2） | 角色页 → 导入 JSON |
| `regex_scripts.json` | 正则脚本 | 参考格式，手动在正则页创建 |
| `preset_immersive.json` | 对话预设 | 参考格式，手动在预设页配置 |
| `quick_replies.json` | 快捷回复 | 参考格式，手动在快捷回复页创建 |

## 世界书设计要点

`艾瑟利亚大陆.json` 演示了几种典型条目：

- **世界总览**（`constant: true`）：常驻条目，不需要关键词，永远注入
- **织法者**：单关键词触发，`order: 800` 保证优先
- **双月**：主关键词 + 次关键词 + `selectiveLogic: 0`（任一命中）
- **深夜氛围**：`position: 4`（at_depth）+ `depth: 2`，深度注入到聊天中

导入后可以在世界书编辑器里看到每种配置的实际效果。

## 角色卡设计要点

`莱拉` 演示了：

- 多段描述（外貌 + 身份 + 习惯 + 说话风格）
- `messageExample` 用 `<START>` 分隔多组对话示例
- `alternateGreetings` 备用开场白
- 内嵌 `characterBook`（复用上面的世界书）

## 正则脚本设计要点

- **移除 OOC 注释**：`/\(\s*OOC[:：].*?\)/gs` — 用 `s` flag 让 `.` 匹配换行，
  清理模型的元评论
- **压缩多余空行**：`/\n{3,}/g` → `\n\n` — 同时作用于 `aiOutput` 和 `display`

## 预设设计要点

`沉浸式叙事` 相比默认预设的差异：

- `systemPrompt` 要求第三人称限知视角、感官细节、潜台词
- 明确禁止替用户写台词（这是角色扮演最常见的翻车点）
- `maxResponseTokens: 600` 允许更长的回复
- `frequencyPenalty` / `presencePenalty` 轻微提高，减少重复用词
