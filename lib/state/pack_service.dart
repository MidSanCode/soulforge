import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../core/io/app_paths.dart';
import '../core/lgdf/lgdf_project.dart';
import '../core/lgdf/lgdf_validator.dart';
import '../core/lgdf/sfpack_codec.dart';
import '../core/models/character.dart';
import '../core/models/extensions.dart';
import '../core/models/world_info.dart';
import 'app_state.dart';

/// `.sfpack` 的导入导出服务，衔接 [AppState] 与 LGDF 编解码层。
class PackService {
  PackService(this.appState);

  final AppState appState;

  /// 当前应用版本，用于 `requires.min_app_version` 校验。
  static const String appVersion = '1.0.0';

  // ---------- 导出 ----------

  /// 为一个角色打包。
  ///
  /// [worldIds] 指定要一并打包的世界书；为空则只带内嵌世界书。
  /// [includePreset] / [includeRegex] / [includeQuickReplies] 控制附带内容。
  Future<PackResult> exportCharacter(
    CharacterCard character, {
    List<String> worldIds = const <String>[],
    bool includePreset = true,
    bool includeRegex = false,
    bool includeQuickReplies = false,
    String? privateKeyPem,
    String signAlgorithm = 'RSA-SHA256',
    String? author,
    String? license,
  }) async {
    final avatar = await appState.characters.readAvatar(character.id);

    final worlds = <WorldInfoBook>[];
    for (final id in worldIds) {
      final book = appState.worldById(id);
      if (book != null) worlds.add(book);
    }

    final preset = includePreset ? appState.activePreset : null;
    final regex = includeRegex
        ? appState.regexList.where((r) => !r.disabled).toList()
        : const <RegexScript>[];
    final quickReplies = includeQuickReplies ? appState.quickReplyList : const <QuickReply>[];

    return SfPackCodec.build(
      PackSource(
        character: character,
        avatarBytes: avatar,
        worlds: worlds,
        preset: preset,
        regexScripts: regex,
        quickReplies: quickReplies,
        author: author,
        license: license,
      ),
      privateKeyPem: privateKeyPem,
      signAlgorithm: signAlgorithm,
    );
  }

  /// 导出并写入磁盘，返回 `(包路径, 校验文件路径)`。
  Future<(String, String)> exportToDisk(
    CharacterCard character,
    String outputDir, {
    List<String> worldIds = const <String>[],
    bool includePreset = true,
    bool includeRegex = false,
    bool includeQuickReplies = false,
    String? privateKeyPem,
    String signAlgorithm = 'RSA-SHA256',
  }) async {
    final result = await exportCharacter(
      character,
      worldIds: worldIds,
      includePreset: includePreset,
      includeRegex: includeRegex,
      includeQuickReplies: includeQuickReplies,
      privateKeyPem: privateKeyPem,
      signAlgorithm: signAlgorithm,
    );

    final dir = outputDir;
    await appState.paths.store.ensureDir(dir);

    final packPath = AppPaths.joinPath(dir, result.fileName);
    await JsonStore.writeBytes(packPath, result.bytes);

    // 伴生校验文件（LGDF 9.1 第 4 步）
    final shaPath = '$packPath.sha256';
    await JsonStore.writeString(shaPath, result.digest);

    return (packPath, shaPath);
  }

  // ---------- 导入 ----------

  /// 从 `.sfpack` 文件导入。
  ///
  /// [onConflict] 决定角色 id 冲突时的处理方式：
  /// `rename` 生成新 id（默认）、`skip` 跳过、`overwrite` 覆盖。
  Future<PackImportOutcome> importFromFile(
    String filePath, {
    ImportConflictPolicy onConflict = ImportConflictPolicy.rename,
    bool verifySignatureStrict = false,
  }) async {
    Uint8List? bytes;
    try {
      bytes = await JsonStore.readBytes(filePath);
    } catch (e) {
      return PackImportOutcome.failure('读取文件失败: $e');
    }
    if (bytes == null) {
      return PackImportOutcome.failure('文件不存在: $filePath');
    }

    return importFromBytes(
      bytes,
      onConflict: onConflict,
      verifySignatureStrict: verifySignatureStrict,
    );
  }

  /// 从字节导入。
  Future<PackImportOutcome> importFromBytes(
    Uint8List bytes, {
    ImportConflictPolicy onConflict = ImportConflictPolicy.rename,
    bool verifySignatureStrict = false,
  }) async {
    // ---------- 1. 解包 + 校验 ----------
    LgdfProject project;
    ValidationReport report;
    try {
      project = LgdfProject.fromZipBytes(bytes);
      report = LgdfValidator(appVersion: appVersion).validate(project);
    } on LgdfFormatException catch (e) {
      return PackImportOutcome.failure(e.message);
    } catch (e) {
      return PackImportOutcome.failure('解析失败: $e');
    }

    if (report.hasFailure) {
      return PackImportOutcome.failure(
        '包校验失败：${report.firstFailure?.message ?? "未知错误"}',
        report: report,
      );
    }

    // 签名严格模式：必须有有效签名
    if (verifySignatureStrict) {
      final signItem = report.items.where((i) => i.step == 7).toList();
      if (signItem.isEmpty || signItem.first.level != CheckLevel.pass) {
        return PackImportOutcome.failure(
          '严格模式要求有效签名，但${signItem.isEmpty ? "未签名" : signItem.first.message}',
          report: report,
        );
      }
    }

    // ---------- 2. 解码实体 ----------
    UnpackResult unpacked;
    try {
      unpacked = SfPackCodec.parse(bytes, skipValidation: true);
    } catch (e) {
      return PackImportOutcome.failure('内容解析失败: $e');
    }

    // ---------- 3. 处理 id 冲突 ----------
    final original = unpacked.character;
    final existing = appState.characterById(original.id);
    var renamed = false;
    var skipped = false;

    if (existing != null) {
      switch (onConflict) {
        case ImportConflictPolicy.skip:
          skipped = true;
          break;
        case ImportConflictPolicy.overwrite:
          // 复用原 id，覆盖
          break;
        case ImportConflictPolicy.rename:
          original.id = _newCharacterId();
          renamed = true;
          break;
      }
    }

    if (skipped) {
      return PackImportOutcome(
        ok: false,
        message: '角色「${original.name}」已存在，已跳过',
        report: report,
        skipped: true,
        characterName: original.name,
      );
    }

    // ---------- 4. 落盘角色 ----------
    try {
      if (existing != null && onConflict == ImportConflictPolicy.overwrite) {
        await appState.updateCharacter(original, avatarBytes: unpacked.avatarBytes);
      } else {
        await appState.addCharacter(original, avatarBytes: unpacked.avatarBytes);
      }
    } catch (e) {
      return PackImportOutcome.failure('保存角色失败: $e', report: report);
    }

    // ---------- 5. 落盘世界书 ----------
    final importedWorldIds = <String>[];
    final worldNames = <String>[];
    for (final book in unpacked.worlds) {
      // 同名世界书追加后缀，避免覆盖用户已有内容
      var name = book.name;
      var suffix = 2;
      while (appState.worldList.any((w) => w.name == name)) {
        name = '${book.name} ($suffix)';
        suffix++;
      }
      book.name = name;
      try {
        await appState.saveWorld(book);
        importedWorldIds.add(book.id);
        worldNames.add(name);
      } catch (_) {
        // 单本失败不影响整体
      }
    }

    // ---------- 6. 落盘预设 ----------
    String? presetName;
    if (unpacked.preset != null) {
      final preset = unpacked.preset!;
      var name = preset.name;
      var suffix = 2;
      while (appState.presetList.any((p) => p.name == name)) {
        name = '${preset.name} (导入)${suffix > 2 ? " $suffix" : ""}';
        suffix++;
      }
      preset
        ..name = name
        ..builtin = false
        ..isDefault = false;
      try {
        await appState.savePreset(preset);
        presetName = name;
      } catch (_) {}
    }

    // ---------- 7. 落盘正则 ----------
    var regexCount = 0;
    for (final script in unpacked.regexScripts) {
      try {
        await appState.saveRegex(script);
        regexCount++;
      } catch (_) {}
    }

    // ---------- 8. 落盘快捷回复 ----------
    var qrCount = 0;
    if (unpacked.quickReplies.isNotEmpty) {
      final merged = <QuickReply>[...appState.quickReplyList];
      for (final qr in unpacked.quickReplies) {
        if (!merged.any((e) => e.message == qr.message && e.label == qr.label)) {
          merged.add(qr);
          qrCount++;
        }
      }
      if (qrCount > 0) {
        try {
          await appState.saveQuickReplies(merged);
        } catch (_) {}
      }
    }

    return PackImportOutcome(
      ok: true,
      message: '成功导入「${original.name}」'
          '${worldNames.isNotEmpty ? "，${worldNames.length} 本世界书" : ""}'
          '${presetName != null ? "，预设「$presetName」" : ""}'
          '${regexCount > 0 ? "，$regexCount 条正则" : ""}'
          '${qrCount > 0 ? "，$qrCount 个快捷回复" : ""}',
      report: report,
      characterId: original.id,
      characterName: original.name,
      worldIds: importedWorldIds,
      worldNames: worldNames,
      presetName: presetName,
      regexCount: regexCount,
      quickReplyCount: qrCount,
      renamed: renamed,
      signatureValid: _signatureValid(report),
    );
  }

  /// 批量导入目录下的所有 `.sfpack`。
  Future<List<PackImportOutcome>> importDirectory(
    String dirPath, {
    ImportConflictPolicy onConflict = ImportConflictPolicy.rename,
  }) async {
    final names = await JsonStore.listFiles(dirPath);
    if (names.isEmpty) {
      return <PackImportOutcome>[PackImportOutcome.failure('目录不存在或为空，没有可导入的 .sfpack: $dirPath')];
    }
    final outcomes = <PackImportOutcome>[];
    final packs = names.where((n) => n.toLowerCase().endsWith('.sfpack')).toList()..sort();
    for (final name in packs) {
      outcomes.add(await importFromFile(
        AppPaths.joinPath(dirPath, name),
        onConflict: onConflict,
      ));
    }
    if (outcomes.isEmpty) {
      outcomes.add(PackImportOutcome.failure('目录中没有 .sfpack 文件'));
    }
    return outcomes;
  }

  /// 只校验不导入。
  Future<ValidationReport?> validateFile(String filePath) async {
    try {
      final bytes = await JsonStore.readBytes(filePath);
      if (bytes == null) return null;
      return validateBytes(bytes);
    } catch (_) {
      return null;
    }
  }

  /// 只校验不导入（内存里的字节，Web 端走这条）。
  ValidationReport? validateBytes(Uint8List bytes) {
    try {
      final project = LgdfProject.fromZipBytes(bytes);
      return LgdfValidator(appVersion: appVersion).validate(project);
    } catch (_) {
      return null;
    }
  }

  bool? _signatureValid(ValidationReport report) {
    final item = report.items.where((i) => i.step == 7).firstOrNull;
    if (item == null) return null;
    if (item.level == CheckLevel.pass) return true;
    if (item.level == CheckLevel.warn) return null; // 未签名或未验证
    return false;
  }

  String _newCharacterId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${DateTime.now().microsecond % 1000}';

  /// 把导出的包内容预览成文本（用于导出对话框展示）。
  static String describeProject(LgdfProject project) {
    final buffer = StringBuffer();
    final info = project.info;
    if (info != null) {
      buffer.writeln('名称：${info.effectiveDisplayName}');
      buffer.writeln('标识：${info.name} v${info.version}');
      if (info.author != null) buffer.writeln('作者：${info.author}');
      if (info.authorSign != null) {
        buffer.writeln('签名：${info.authorSign!.algorithm}');
      } else {
        buffer.writeln('签名：未签名');
      }
    }
    buffer.writeln('资源：${project.assetPaths.length} 个');
    buffer.writeln('描述：${project.listUnder('spec').length} 个文件');
    final worlds = project.listUnder('spec/worlds');
    if (worlds.isNotEmpty) buffer.writeln('世界书：${worlds.length} 本');
    return buffer.toString();
  }
}

/// 角色 id 冲突处理策略。
enum ImportConflictPolicy {
  /// 生成新 id（不覆盖）
  rename,

  /// 跳过
  skip,

  /// 覆盖已有角色
  overwrite,
}

/// 导入结果。
class PackImportOutcome {
  PackImportOutcome({
    required this.ok,
    this.message = '',
    this.report,
    this.characterId,
    this.characterName = '',
    this.worldIds = const <String>[],
    this.worldNames = const <String>[],
    this.presetName,
    this.regexCount = 0,
    this.quickReplyCount = 0,
    this.renamed = false,
    this.skipped = false,
    this.signatureValid,
  });

  final bool ok;
  final String message;
  final ValidationReport? report;
  final String? characterId;
  final String characterName;
  final List<String> worldIds;
  final List<String> worldNames;
  final String? presetName;
  final int regexCount;
  final int quickReplyCount;

  /// 因 id 冲突而重命名。
  final bool renamed;
  final bool skipped;

  /// true = 签名有效；false = 签名无效；null = 未签名或未验证。
  final bool? signatureValid;

  factory PackImportOutcome.failure(String message, {ValidationReport? report}) =>
      PackImportOutcome(ok: false, message: message, report: report);

  /// 面向用户的详细描述。
  String get detail {
    final parts = <String>[];
    if (renamed) parts.add('因 id 冲突已重命名');
    if (signatureValid == true) {
      parts.add('签名有效');
    } else if (signatureValid == false) {
      parts.add('签名无效');
    } else {
      parts.add('未签名');
    }
    return parts.join(' · ');
  }
}
