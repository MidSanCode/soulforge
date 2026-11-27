# SoulForge 角色包格式 `.sfpack` 规范 v1.0

> 基于 **LGDF 通用数据格式标准 v1.0.1**（`temp/lgdf-standard.md`）
> 格式标识：`lgdf` + profile `character-pack`

---

## 1. 定位

`.sfpack` 是 SoulForge 的角色分发格式。它**不是**新发明一套容器，
而是 LGDF 的一个 **profile（配置档案）**：

- 容器、目录结构、`info.json` / `registry.json` / `assets/` / `metadata/` / `spec/` 的
  分层语义、校验流程、ZIP 导出导入 —— 全部沿用 LGDF；
- 本规范只规定：**哪些文件放哪里**、**`spec/` 里的语义结构**、
  **`info.json.extra` 的扩展字段**。

这样做的好处是任何 LGDF 读取器都能打开 `.sfpack` 并至少读出资源清单与哈希，
而 SoulForge 读取器能进一步还原成可用的角色、世界书、预设与正则。

---

## 2. 文件形态

### 2.1 扩展名与识别

| 项目 | 值 |
| --- | --- |
| 扩展名 | `.sfpack` |
| 容器 | ZIP（魔数 `50 4B 03 04`） |
| `info.json` 的 `format` | `"lgdf"` |
| `info.json` 的 `extra.soulforge.profile` | `"character-pack"` |
| `info.json` 的 `extra.soulforge.profile_version` | `1` |
| 伴生校验文件 | `<包名>.sfpack.sha256`（ZIP 整体 SHA-256，全小写十六进制） |

读取器判定顺序：

```
1. 是 ZIP？
2. info.json 存在且 format == "lgdf"？
3. extra.soulforge.profile == "character-pack"？  → 是则按本规范解析
                                               → 否则按通用 LGDF 处理
```

### 2.2 目录模式

```
<slug>.sfpack/                          解包后的工程根目录
├── info.json                           [必填] LGDF 核心配置
├── registry.json                       [必填] 注册资源清单
├── assets/                             [必填] 资源层
│   ├── images/
│   │   ├── avatar.png                  角色头像（必填，无头像时写入占位图）
│   │   └── background.png              可选，聊天背景
│   └── audios/
│       └── greeting-1.mp3              可选，语音开场白
├── metadata/                           [必填] 元数据层（与 assets/ 一一镜像）
│   ├── images/
│   │   ├── avatar.png.json
│   │   └── background.png.json
│   └── audios/
│       └── greeting-1.mp3.json
└── spec/                               [必填] 描述层
    ├── overview.md                     人类可读的包说明
    ├── character.json                  [必填] 角色卡（Character Card V2）
    ├── worlds/
    │   ├── main.json                   世界书（SillyTavern 扁平格式）
    │   └── factions.json               可多本
    ├── preset.json                     可选，推荐预设
    ├── regex.json                      可选，正则脚本数组
    └── quickreplies.json               可选，快捷回复数组
```

`spec/` 下除 `character.json` 外的文件都可缺失，缺失即表示"包里没有这项内容"。

---

## 3. `info.json`

沿用 LGDF 第 4 章全部字段。本 profile 追加的约束：

| 字段 | 约束 |
| --- | --- |
| `format` | 固定 `"lgdf"` |
| `min_sdk` | 固定 `1` |
| `name` | 由角色名 slug 化得到，`^[a-z0-9_-]+$`；中文名转拼音不可行时用 `char-<id前8位>` |
| `version` | `>= 1`，重新导出时递增 |
| `extra.soulforge` | 见下 |

### 3.1 `extra.soulforge` 结构

```json
{
	"extra": {
		"soulforge": {
			"profile": "character-pack",
			"profile_version": 1,
			"character_id": "lyra",
			"entry": "spec/character.json",
			"worlds": ["spec/worlds/main.json", "spec/worlds/factions.json"],
			"preset": "spec/preset.json",
			"regex": "spec/regex.json",
			"quick_replies": "spec/quickreplies.json",
			"avatar": "assets/images/avatar.png",
			"background": "assets/images/background.png",
			"requires": {
				"min_app_version": "1.0.0",
				"optional_worlds": true
			}
		}
	}
}
```

| 字段 | 必填 | 说明 |
| --- | --- | --- |
| `profile` | 是 | 固定 `"character-pack"` |
| `profile_version` | 是 | 固定 `1` |
| `character_id` | 是 | 原始角色 id，导入时用于去重提示 |
| `entry` | 是 | 角色卡路径，固定 `spec/character.json` |
| `worlds` | 否 | 世界书路径数组，顺序即导入顺序 |
| `preset` | 否 | 预设路径 |
| `regex` | 否 | 正则脚本路径 |
| `quick_replies` | 否 | 快捷回复路径 |
| `avatar` | 否 | 头像资源路径；缺省时角色无头像 |
| `background` | 否 | 聊天背景资源路径 |
| `requires` | 否 | 依赖声明，见 3.2 |

### 3.2 `requires`

| 字段 | 说明 |
| --- | --- |
| `min_app_version` | 需要的 SoulForge 最低版本（语义化版本字符串） |
| `optional_worlds` | 为 `true` 时，世界书缺失不视为错误 |

版本比较按 `major.minor.patch` 逐段数值比较；不满足时读取器应拒绝导入并给出提示，
而不是静默降级。

---

## 4. `spec/character.json`

标准 **Character Card V2** 文档，结构完全不变：

```json
{
	"spec": "chara_card_v2",
	"spec_version": "2.0",
	"data": {
		"name": "莱拉",
		"description": "...",
		"personality": "...",
		"scenario": "...",
		"first_mes": "...",
		"mes_example": "...",
		"creator_notes": "...",
		"system_prompt": "",
		"post_history_instructions": "",
		"alternate_greetings": ["..."],
		"character_book": { "...": "内嵌世界书，可选" },
		"tags": ["奇幻"],
		"creator": "SoulForge",
		"character_version": "1.0",
		"extensions": {}
	}
}
```

### 4.1 与 `spec/worlds/` 的关系

- `data.character_book`：**随角色绑定**的世界书，导出为 PNG 角色卡时保留在卡片内；
- `spec/worlds/*.json`：**独立**世界书，导入后进入世界书库，由用户决定是否启用。

两者可并存。同一个世界书不应同时出现在两处。

### 4.2 为什么要保持 V2 不变

保持 `character.json` 是合法 V2 卡片，意味着：

- 可以直接 `jq '.data'` 取出来喂给任何 ST 兼容工具；
- 从 `.sfpack` 里单独抽出这个文件，重命名为 `.json` 就能导入 SillyTavern；
- 反过来，任何 V2 卡片都能无转换地塞进 `spec/character.json`。

---

## 5. `spec/worlds/*.json`

SillyTavern 世界书的**扁平格式**：

```json
{
	"0": {
		"uid": 0,
		"key": ["织法者", "魔法"],
		"keysecondary": [],
		"comment": "织法者",
		"content": "织法者通过牵引地脉施展法术。",
		"constant": false,
		"selective": true,
		"selectiveLogic": 0,
		"order": 800,
		"position": 0,
		"depth": 4,
		"probability": 100,
		"useProbability": false,
		"disable": false
	},
	"1": { "...": "..." }
}
```

文件名即世界书名（去掉 `.json`）。也接受 SoulForge 自有格式
（`{"name": "...", "entries": [...]}`），读取器两者都能解析。

---

## 6. `spec/preset.json`

SoulForge 预设的 JSON（`Preset.toJson()` 输出）。字段见 `lib/core/models/preset.dart`。

导入策略：**不覆盖**同名预设，重命名为 `<原名> (导入)`。

---

## 7. `spec/regex.json`

```json
{
	"scripts": [
		{
			"id": "strip-ooc",
			"scriptName": "移除 OOC 注释",
			"findRegex": "/\\(\\s*OOC[:：].*?\\)/gs",
			"replaceString": "",
			"disabled": false,
			"placement": ["ai_output"],
			"substituteRegex": 0
		}
	]
}
```

字段与 SillyTavern 正则扩展一致，`placement` 取值见
`RegexTarget.stName`（`user_input` / `ai_output` / `prompt` / `display` / `slash_command`）。

---

## 8. `spec/quickreplies.json`

```json
{
	"items": [
		{ "id": "qr-continue", "label": "继续", "message": "/continue", "icon": "refresh" }
	]
}
```

---

## 9. 资源层

### 9.1 允许的类型

| 子目录 | `type` | 用途 |
| --- | --- | --- |
| `assets/images/` | `image` | 头像、背景、表情包 |
| `assets/audios/` | `audio` | 语音开场白、TTS 参考音 |
| `assets/texts/` | `text` | 附加设定文本（必须 UTF-8） |

### 9.2 元数据必填字段

每个资源在 `metadata/<同名>.json` 中登记：

```json
{
	"path": "assets/images/avatar.png",
	"type": "image",
	"mime": "image/png",
	"format": "png",
	"size": 204800,
	"sha256": "3b1f...",
	"hash_algorithm": "sha256",
	"created_time": 1789193378,
	"last_update_time": 1789193378,
	"width": 400,
	"height": 400
}
```

`width` / `height` 从 PNG 的 IHDR 块直接读取（偏移 16/20，大端 4 字节）。

### 9.3 头像的特殊约定

`assets/images/avatar.png` 允许**内嵌** SillyTavern 角色卡数据
（`tEXt` chunk 的 `chara` 键）。读取器行为：

- 有 `spec/character.json` 时，**以 spec 为准**，忽略 PNG 内嵌数据；
- 没有 `spec/character.json` 但 PNG 有内嵌数据时，回退解析 PNG（容错）。

这样从 ST 拖进来的 PNG 直接打包也不会丢信息。

---

## 10. 签名

沿用 LGDF 4.3。签名对象为以下字段的**规范化 JSON**（键按字母序、无空白、UTF-8）：

```json
{"format":"lgdf","min_sdk":1,"name":"lyra","registered_files":["assets/images/avatar.png","spec/character.json"],"version":1}
```

`registered_files` 取 `registry.json` 中已排序的清单。

### 10.1 算法支持

| 算法 | 签名 | 验签 |
| --- | --- | --- |
| `RSA-SHA256` | ✅ | ✅ |
| `RSA-SHA512` | ✅ | ✅ |
| `ECDSA-P256-SHA256` | — | 结构校验 |
| `ECDSA-P384-SHA384` | — | 结构校验 |

RSA 走 PKCS#1 v1.5（`EM = 0x00 0x01 FF..FF 0x00 DigestInfo`），
密钥解析支持 SPKI / PKCS#1 / PKCS#8 三种 PEM 封装。

ECDSA 在本 Dart 参考实现中只校验结构合法性并标记为"未验证"，
不做曲线运算——验证结果里会明确写出 `ecdsa_unsupported`，
**不静默通过**。

### 10.2 生成签名

```bash
# 生成密钥对
openssl genrsa -out private.pem 2048
openssl rsa -in private.pem -pubout -out public.pem

# 在 SoulForge 中：导出时选择 private.pem 即可自动签名
```

---

## 11. 校验流程

在 LGDF 第 10 章的 9 步之后追加 profile 校验：

```
 1 识别      info.json 存在且 format == "lgdf"
 2 门槛      min_sdk <= 读取器 SDK 版本
 3 注册表    registry.json 存在，registered_files 非空无重复
 4 文本编码  type=="text" 的资源必须为合法 UTF-8
 5 注册核对  每个 registered_file：资源存在、元数据存在、path 一致、sha256 匹配、size 匹配
 6 双向镜像  无游离资源、无孤儿元数据
 7 作者签名  author_sign 存在时按 4.3 验证
 8 时间戳    timestamp_sign 存在时按 5.2 验证
 9 描述层    spec/ 存在时解析
── 以下为 .sfpack 追加 ──
10 profile   extra.soulforge.profile == "character-pack"
11 入口      entry 指向的文件存在且为合法 Character Card V2
12 世界书    extra.worlds 中每个路径存在且能解析出条目
13 版本      requires.min_app_version <= 当前应用版本
```

校验结果分三档：

| 档位 | 含义 | 处理 |
| --- | --- | --- |
| `pass` | 通过 | 正常导入 |
| `warn` | 可继续但有隐患（如签名未验证、可选世界书缺失） | 导入并提示 |
| `fail` | 阻断 | 拒绝导入并展示原因 |

---

## 12. 导出/导入

### 12.1 导出

1. 收集角色卡、世界书、预设、正则、快捷回复、头像字节；
2. 计算每个资源的 `size` 与 `sha256`，生成 `metadata/`；
3. 写 `registry.json`（`registered_files` 排序）；
4. 若提供私钥，计算规范化 JSON 摘要并签名，写入 `info.json.author_sign`；
5. 打包为 ZIP（Deflate），条目路径一律 `/` 分隔；
6. 输出 `.sfpack` 与 `.sfpack.sha256`。

### 12.2 导入

1. 校验 ZIP 魔数；
2. **zip-slip 防护**：拒绝含 `..`、绝对路径、反斜杠、盘符的条目名；
3. 解包到内存 → 全量校验（第 11 章）；
4. 按 `spec/` 内容创建角色、世界书、预设、正则、快捷回复；
5. `character_id` 冲突时生成新 id（不覆盖已有角色），并在结果里报告。

---

## 13. 与其它格式的关系

| 格式 | 关系 |
| --- | --- |
| PNG 角色卡（`.png`） | `.sfpack` 内的 `avatar.png` 可携带；也可单独导出为纯 PNG 给 ST 用 |
| Character Card V2（`.json`） | 就是 `spec/character.json`，可单文件抽出 |
| ST 世界书（`.json`） | 就是 `spec/worlds/*.json` |
| ST 聊天记录（`.jsonl`） | **不包含**在角色包中（对话属于个人数据，不属于角色分发物） |

---

## 14. 最小合法包

只保留必填项的包长这样（3 个文件 + 2 个目录）：

```
minimal.sfpack
├── info.json
├── registry.json
├── assets/images/avatar.png
├── metadata/images/avatar.png.json
└── spec/character.json
```

`spec/overview.md`、`spec/worlds/`、`spec/preset.json` 等全部可省。
一个只有名字和一句开场白的角色，用这个形态就够了。
