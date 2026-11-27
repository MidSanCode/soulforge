import 'dart:convert';

import 'lgdf.dart';
import 'lgdf_models.dart';
import 'lgdf_project.dart';
import 'rsa_signature.dart';

/// 校验结果等级。
enum CheckLevel {
  /// 通过
  pass,

  /// 可继续但有隐患
  warn,

  /// 阻断
  fail,
}

/// 单项校验结果。
class CheckItem {
  CheckItem({
    required this.step,
    required this.title,
    required this.level,
    this.message = '',
    this.detail,
  });

  /// 步骤号（LGDF 1-9，sfpack 10-13）。
  final int step;
  final String title;
  final CheckLevel level;
  final String message;
  final String? detail;

  bool get isBlocking => level == CheckLevel.fail;
}

/// 整体校验报告。
class ValidationReport {
  ValidationReport({List<CheckItem>? items, this.projectName = ''})
      : items = items ?? <CheckItem>[];

  final List<CheckItem> items;
  final String projectName;

  bool get hasFailure => items.any((i) => i.level == CheckLevel.fail);
  bool get hasWarning => items.any((i) => i.level == CheckLevel.warn);
  bool get passed => !hasFailure;

  int get passCount => items.where((i) => i.level == CheckLevel.pass).length;
  int get warnCount => items.where((i) => i.level == CheckLevel.warn).length;
  int get failCount => items.where((i) => i.level == CheckLevel.fail).length;

  /// 首个阻断项，用于展示错误。
  CheckItem? get firstFailure {
    for (final i in items) {
      if (i.level == CheckLevel.fail) return i;
    }
    return null;
  }

  List<CheckItem> get failures => items.where((i) => i.level == CheckLevel.fail).toList();
  List<CheckItem> get warnings => items.where((i) => i.level == CheckLevel.warn).toList();

  String get summary {
    if (items.isEmpty) return '未校验';
    if (hasFailure) {
      return '校验失败：$failCount 项错误'
          '${warnCount > 0 ? '，$warnCount 项警告' : ''}';
    }
    if (hasWarning) return '校验通过（$warnCount 项警告）';
    return '校验通过';
  }
}

/// LGDF + .sfpack 校验器。
///
/// 完整实现规范第 10 章的 9 步，加上 .sfpack profile 的 4 步。
class LgdfValidator {
  LgdfValidator({this.readerSdkVersion = 1, this.appVersion = '1.0.0'});

  /// 读取器支持的 LGDF SDK 版本。
  final int readerSdkVersion;

  /// 当前应用版本，用于 `requires.min_app_version` 比较。
  final String appVersion;

  /// 执行完整校验。
  ValidationReport validate(LgdfProject project) {
    final items = <CheckItem>[];

    // ── 1. 识别 ──
    final infoJson = project.getJson(Lgdf.infoFile);
    if (infoJson == null) {
      items.add(CheckItem(
        step: 1,
        title: '识别',
        level: CheckLevel.fail,
        message: '缺少 info.json 或不是合法 JSON',
      ));
      return ValidationReport(items: items);
    }
    final info = LgdfInfo.fromJson(infoJson);
    if (info.format != Lgdf.format) {
      items.add(CheckItem(
        step: 1,
        title: '识别',
        level: CheckLevel.fail,
        message: 'info.json 的 format 不是 "lgdf"（实际 "${info.format}"）',
      ));
      return ValidationReport(items: items, projectName: info.name);
    }
    items.add(CheckItem(
      step: 1,
      title: '识别',
      level: CheckLevel.pass,
      message: '格式标识正确',
    ));

    // ── 2. 门槛 ──
    if (info.minSdk > readerSdkVersion) {
      items.add(CheckItem(
        step: 2,
        title: 'SDK 门槛',
        level: CheckLevel.fail,
        message: '需要 SDK ${info.minSdk}，当前读取器为 $readerSdkVersion',
      ));
      return ValidationReport(items: items, projectName: info.name);
    }
    items.add(CheckItem(
      step: 2,
      title: 'SDK 门槛',
      level: CheckLevel.pass,
      message: 'SDK ${info.minSdk} <= $readerSdkVersion',
    ));

    // ── 3. 注册表 ──
    final registryJson = project.getJson(Lgdf.registryFile);
    if (registryJson == null) {
      items.add(CheckItem(
        step: 3,
        title: '注册表',
        level: CheckLevel.fail,
        message: '缺少 registry.json 或不是合法 JSON',
      ));
      return ValidationReport(items: items, projectName: info.name);
    }
    final registry = LgdfRegistry.fromJson(registryJson);
    if (registry.registeredFiles.isEmpty) {
      items.add(CheckItem(
        step: 3,
        title: '注册表',
        level: CheckLevel.fail,
        message: 'registered_files 为空',
      ));
      return ValidationReport(items: items, projectName: info.name);
    }
    final duplicates = <String>{};
    final seen = <String>{};
    for (final f in registry.registeredFiles) {
      if (!seen.add(f)) duplicates.add(f);
    }
    if (duplicates.isNotEmpty) {
      items.add(CheckItem(
        step: 3,
        title: '注册表',
        level: CheckLevel.fail,
        message: 'registered_files 有重复项：${duplicates.join(', ')}',
      ));
    } else {
      items.add(CheckItem(
        step: 3,
        title: '注册表',
        level: CheckLevel.pass,
        message: '${registry.registeredFiles.length} 个注册资源',
      ));
    }

    // ── 4. 文本编码 ──
    final badTexts = <String>[];
    for (final path in registry.registeredFiles) {
      final meta = _metadataFor(project, path);
      if (meta?.type != 'text') continue;
      final bytes = project.get(path);
      if (bytes == null) continue;
      try {
        utf8.decode(bytes);
      } catch (_) {
        badTexts.add(path);
      }
    }
    if (badTexts.isNotEmpty) {
      items.add(CheckItem(
        step: 4,
        title: '文本编码',
        level: CheckLevel.fail,
        message: '${badTexts.length} 个文本资源不是合法 UTF-8：${badTexts.take(3).join(', ')}',
      ));
    } else {
      items.add(CheckItem(
        step: 4,
        title: '文本编码',
        level: CheckLevel.pass,
        message: '所有文本资源均为 UTF-8',
      ));
    }

    // ── 5. 注册核对 ──
    final missingAssets = <String>[];
    final missingMeta = <String>[];
    final pathMismatch = <String>[];
    final hashMismatch = <String>[];
    final sizeMismatch = <String>[];

    for (final path in registry.registeredFiles) {
      final asset = project.get(path);
      if (asset == null) {
        missingAssets.add(path);
        continue;
      }
      final metaPath = LgdfProject.metadataPathFor(path);
      final metaJson = project.getJson(metaPath);
      if (metaJson == null) {
        missingMeta.add(path);
        continue;
      }
      final meta = AssetMetadata.fromJson(metaJson);
      if (meta.path != path) {
        pathMismatch.add('$path (元数据写的是 ${meta.path})');
      }
      if (meta.size != asset.length) {
        sizeMismatch.add(path);
      }
      final actualHash = LgdfProject.sha256Hex(asset);
      if (meta.sha256.toLowerCase() != actualHash) {
        hashMismatch.add(path);
      }
    }

    if (missingAssets.isNotEmpty) {
      items.add(CheckItem(
        step: 5,
        title: '注册核对',
        level: CheckLevel.fail,
        message: '${missingAssets.length} 个注册资源不存在',
        detail: missingAssets.take(10).join('\n'),
      ));
    }
    if (missingMeta.isNotEmpty) {
      items.add(CheckItem(
        step: 5,
        title: '注册核对',
        level: CheckLevel.fail,
        message: '${missingMeta.length} 个资源缺少元数据',
        detail: missingMeta.take(10).join('\n'),
      ));
    }
    if (pathMismatch.isNotEmpty) {
      items.add(CheckItem(
        step: 5,
        title: '注册核对',
        level: CheckLevel.fail,
        message: '${pathMismatch.length} 个元数据的 path 字段与位置不符',
        detail: pathMismatch.take(10).join('\n'),
      ));
    }
    if (hashMismatch.isNotEmpty) {
      items.add(CheckItem(
        step: 5,
        title: '注册核对',
        level: CheckLevel.fail,
        message: '${hashMismatch.length} 个资源的 SHA-256 不匹配（文件被改动）',
        detail: hashMismatch.take(10).join('\n'),
      ));
    }
    if (sizeMismatch.isNotEmpty) {
      items.add(CheckItem(
        step: 5,
        title: '注册核对',
        level: CheckLevel.fail,
        message: '${sizeMismatch.length} 个资源的 size 不匹配',
        detail: sizeMismatch.take(10).join('\n'),
      ));
    }
    if (missingAssets.isEmpty &&
        missingMeta.isEmpty &&
        pathMismatch.isEmpty &&
        hashMismatch.isEmpty &&
        sizeMismatch.isEmpty) {
      items.add(CheckItem(
        step: 5,
        title: '注册核对',
        level: CheckLevel.pass,
        message: '资源、元数据、哈希、尺寸全部一致',
      ));
    }

    // ── 6. 双向镜像 ──
    final registered = registry.registeredFiles.toSet();
    final orphanAssets = project.assetPaths.where((p) => !registered.contains(p)).toList();
    final orphanMeta = <String>[];
    for (final metaPath in project.metadataPaths) {
      final assetPath = LgdfProject.assetPathForMetadata(metaPath);
      if (assetPath == null || !project.has(assetPath)) {
        orphanMeta.add(metaPath);
      }
    }
    if (orphanAssets.isNotEmpty) {
      items.add(CheckItem(
        step: 6,
        title: '双向镜像',
        level: CheckLevel.fail,
        message: '${orphanAssets.length} 个游离资源未登记',
        detail: orphanAssets.take(10).join('\n'),
      ));
    }
    if (orphanMeta.isNotEmpty) {
      items.add(CheckItem(
        step: 6,
        title: '双向镜像',
        level: CheckLevel.fail,
        message: '${orphanMeta.length} 个孤儿元数据没有对应资源',
        detail: orphanMeta.take(10).join('\n'),
      ));
    }
    if (orphanAssets.isEmpty && orphanMeta.isEmpty) {
      items.add(CheckItem(
        step: 6,
        title: '双向镜像',
        level: CheckLevel.pass,
        message: '资源与元数据双向一一对应',
      ));
    }

    // ── 7. 作者签名 ──
    final sign = info.authorSign;
    if (sign == null) {
      items.add(CheckItem(
        step: 7,
        title: '作者签名',
        level: CheckLevel.warn,
        message: '未签名（无法验证来源）',
      ));
    } else {
      items.addAll(_validateSignature(info, sign, registry));
    }

    // ── 8. 时间戳 ──
    final ts = registry.timestampSign;
    if (ts == null) {
      items.add(CheckItem(
        step: 8,
        title: '时间戳',
        level: CheckLevel.pass,
        message: '未提供时间戳（可选）',
      ));
    } else {
      // RFC 3161 验签需要 TSA 证书链，本实现只做结构检查
      if (ts.token.isEmpty || ts.tsaUrl.isEmpty) {
        items.add(CheckItem(
          step: 8,
          title: '时间戳',
          level: CheckLevel.warn,
          message: '时间戳字段不完整',
        ));
      } else {
        items.add(CheckItem(
          step: 8,
          title: '时间戳',
          level: CheckLevel.warn,
          message: '时间戳存在但未做 RFC 3161 验签（需 TSA 证书链）',
        ));
      }
    }

    // ── 9. 描述层 ──
    if (!project.has(Lgdf.specDir) && project.listUnder(Lgdf.specDir).isEmpty) {
      items.add(CheckItem(
        step: 9,
        title: '描述层',
        level: CheckLevel.warn,
        message: '缺少 spec/ 目录',
      ));
    } else {
      items.add(CheckItem(
        step: 9,
        title: '描述层',
        level: CheckLevel.pass,
        message: '${project.listUnder(Lgdf.specDir).length} 个描述文件',
      ));
    }

    // ══ .sfpack profile 追加校验 ══
    final sf = info.soulforge;
    if (sf == null) {
      items.add(CheckItem(
        step: 10,
        title: 'Profile',
        level: CheckLevel.warn,
        message: '未声明 extra.soulforge，按通用 LGDF 处理',
      ));
      return ValidationReport(items: items, projectName: info.name);
    }

    // ── 10. profile ──
    if (sf.profile != Lgdf.profileName) {
      items.add(CheckItem(
        step: 10,
        title: 'Profile',
        level: CheckLevel.warn,
        message: 'profile 为 "${sf.profile}"，不是 "${Lgdf.profileName}"',
      ));
    } else {
      items.add(CheckItem(
        step: 10,
        title: 'Profile',
        level: CheckLevel.pass,
        message: 'character-pack v${sf.profileVersion}',
      ));
    }

    // ── 11. 入口 ──
    final entryPath = sf.entry.isEmpty ? Lgdf.entryCharacter : sf.entry;
    if (!project.has(entryPath)) {
      items.add(CheckItem(
        step: 11,
        title: '角色卡入口',
        level: CheckLevel.fail,
        message: '入口文件不存在: $entryPath',
      ));
    } else {
      final cardJson = project.getJson(entryPath);
      if (cardJson == null) {
        items.add(CheckItem(
          step: 11,
          title: '角色卡入口',
          level: CheckLevel.fail,
          message: '入口文件不是合法 JSON: $entryPath',
        ));
      } else {
        final isV2 = cardJson['spec'] == 'chara_card_v2' || cardJson['data'] is Map;
        final hasName = _extractName(cardJson).isNotEmpty;
        if (!isV2) {
          items.add(CheckItem(
            step: 11,
            title: '角色卡入口',
            level: CheckLevel.warn,
            message: '角色卡不是 V2 结构（可能仍可解析）',
          ));
        } else if (!hasName) {
          items.add(CheckItem(
            step: 11,
            title: '角色卡入口',
            level: CheckLevel.fail,
            message: '角色卡缺少 name 字段',
          ));
        } else {
          items.add(CheckItem(
            step: 11,
            title: '角色卡入口',
            level: CheckLevel.pass,
            message: '角色「${_extractName(cardJson)}」',
          ));
        }
      }
    }

    // ── 12. 世界书 ──
    if (sf.worlds.isEmpty) {
      items.add(CheckItem(
        step: 12,
        title: '世界书',
        level: CheckLevel.pass,
        message: '未包含世界书',
      ));
    } else {
      final missing = <String>[];
      final unparsable = <String>[];
      var totalEntries = 0;
      for (final w in sf.worlds) {
        if (!project.has(w)) {
          missing.add(w);
          continue;
        }
        final json = project.getJson(w);
        if (json == null) {
          unparsable.add(w);
          continue;
        }
        totalEntries += _countWorldEntries(json);
      }
      final optional = sf.requires?.optionalWorlds ?? false;
      if (missing.isNotEmpty) {
        items.add(CheckItem(
          step: 12,
          title: '世界书',
          level: optional ? CheckLevel.warn : CheckLevel.fail,
          message: '${missing.length} 本世界书缺失${optional ? "（声明为可选）" : ""}',
          detail: missing.join('\n'),
        ));
      }
      if (unparsable.isNotEmpty) {
        items.add(CheckItem(
          step: 12,
          title: '世界书',
          level: CheckLevel.fail,
          message: '${unparsable.length} 本世界书不是合法 JSON',
          detail: unparsable.join('\n'),
        ));
      }
      if (missing.isEmpty && unparsable.isEmpty) {
        items.add(CheckItem(
          step: 12,
          title: '世界书',
          level: CheckLevel.pass,
          message: '${sf.worlds.length} 本世界书，共 $totalEntries 条条目',
        ));
      }
    }

    // ── 13. 版本要求 ──
    final minApp = sf.requires?.minAppVersion;
    if (minApp == null || minApp.trim().isEmpty) {
      items.add(CheckItem(
        step: 13,
        title: '版本要求',
        level: CheckLevel.pass,
        message: '无最低版本要求',
      ));
    } else if (Lgdf.compareVersions(appVersion, minApp) < 0) {
      items.add(CheckItem(
        step: 13,
        title: '版本要求',
        level: CheckLevel.fail,
        message: '需要 SoulForge >= $minApp，当前 $appVersion',
      ));
    } else {
      items.add(CheckItem(
        step: 13,
        title: '版本要求',
        level: CheckLevel.pass,
        message: '需要 >= $minApp，当前 $appVersion',
      ));
    }

    return ValidationReport(items: items, projectName: info.name);
  }

  // ---------- 辅助 ----------

  AssetMetadata? _metadataFor(LgdfProject project, String assetPath) {
    final json = project.getJson(LgdfProject.metadataPathFor(assetPath));
    return json == null ? null : AssetMetadata.fromJson(json);
  }

  List<CheckItem> _validateSignature(
    LgdfInfo info,
    AuthorSign sign,
    LgdfRegistry registry,
  ) {
    // 结构检查
    if (sign.publicKey.trim().isEmpty) {
      return <CheckItem>[
        CheckItem(
          step: 7,
          title: '作者签名',
          level: CheckLevel.fail,
          message: 'author_sign 缺少 public_key',
        ),
      ];
    }
    if (sign.signature.trim().isEmpty) {
      return <CheckItem>[
        CheckItem(
          step: 7,
          title: '作者签名',
          level: CheckLevel.fail,
          message: 'author_sign 缺少 signature',
        ),
      ];
    }

    if (sign.isEcdsa) {
      // 本实现不做椭圆曲线运算，明确标记而非静默通过
      return <CheckItem>[
        CheckItem(
          step: 7,
          title: '作者签名',
          level: CheckLevel.warn,
          message: '签名算法 ${sign.algorithm} 结构合法但未验证（本读取器不支持 ECDSA）',
        ),
      ];
    }

    if (!sign.isRsa) {
      return <CheckItem>[
        CheckItem(
          step: 7,
          title: '作者签名',
          level: CheckLevel.fail,
          message: '不支持的签名算法: ${sign.algorithm}',
        ),
      ];
    }

    final payload = Lgdf.canonicalJson(info.signingPayload(registry.registeredFiles));
    final result = RsaSignature.verify(
      payload,
      sign.signature,
      sign.publicKey,
      algorithm: sign.algorithm,
    );

    if (result.ok) {
      return <CheckItem>[
        CheckItem(
          step: 7,
          title: '作者签名',
          level: CheckLevel.pass,
          message: '${sign.algorithm} 签名有效'
              '${info.author != null ? "（作者 ${info.author}）" : ""}',
        ),
      ];
    }
    return <CheckItem>[
      CheckItem(
        step: 7,
        title: '作者签名',
        level: CheckLevel.fail,
        message: result.toString(),
      ),
    ];
  }

  String _extractName(Map<String, dynamic> cardJson) {
    final data = cardJson['data'];
    if (data is Map) {
      return (data['name'] ?? '').toString().trim();
    }
    return (cardJson['name'] ?? '').toString().trim();
  }

  int _countWorldEntries(Map<String, dynamic> json) {
    if (json['entries'] is List) return (json['entries'] as List).length;
    if (json['entries'] is Map) return (json['entries'] as Map).length;
    // ST 扁平格式：顶层键都是条目
    var count = 0;
    for (final key in json.keys) {
      if (json[key] is Map) count++;
    }
    return count;
  }
}
