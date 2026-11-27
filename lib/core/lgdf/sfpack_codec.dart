import 'dart:convert';
import 'dart:typed_data';

import '../models/character.dart';
import '../models/extensions.dart';
import '../models/preset.dart';
import '../models/world_info.dart';
import 'lgdf.dart';
import 'lgdf_models.dart';
import 'lgdf_project.dart';
import 'lgdf_validator.dart';
import 'rsa_signature.dart';

/// 打包源：把 SoulForge 的实体组织成一个 LGDF 工程。
class PackSource {
  PackSource({
    required this.character,
    this.avatarBytes,
    this.backgroundBytes,
    this.worlds = const <WorldInfoBook>[],
    this.preset,
    this.regexScripts = const <RegexScript>[],
    this.quickReplies = const <QuickReply>[],
    this.includeCharacterBook = true,
    this.author,
    this.license,
    this.description,
  });

  final CharacterCard character;
  final Uint8List? avatarBytes;
  final Uint8List? backgroundBytes;
  final List<WorldInfoBook> worlds;
  final Preset? preset;
  final List<RegexScript> regexScripts;
  final List<QuickReply> quickReplies;

  /// 是否把 `characterBook` 一并导出为独立世界书文件。
  ///
  /// 默认 true：内嵌世界书同时写进 `character.json` 的 `character_book`
  /// 与 `spec/worlds/`，方便接收方在世界书库里管理。
  final bool includeCharacterBook;

  final String? author;
  final String? license;
  final String? description;
}

/// 打包结果。
class PackResult {
  PackResult({
    required this.bytes,
    required this.digest,
    required this.fileName,
    required this.project,
  });

  /// `.sfpack` 字节。
  final Uint8List bytes;

  /// 整包 SHA-256（写入 `.sfpack.sha256`）。
  final String digest;

  final String fileName;
  final LgdfProject project;

  String get sha256FileContent => digest;
}

/// 解包结果。
class UnpackResult {
  UnpackResult({
    required this.character,
    this.avatarBytes,
    this.backgroundBytes,
    this.worlds = const <WorldInfoBook>[],
    this.preset,
    this.regexScripts = const <RegexScript>[],
    this.quickReplies = const <QuickReply>[],
    this.originalCharacterId = '',
    this.report,
  });

  final CharacterCard character;
  final Uint8List? avatarBytes;
  final Uint8List? backgroundBytes;
  final List<WorldInfoBook> worlds;
  final Preset? preset;
  final List<RegexScript> regexScripts;
  final List<QuickReply> quickReplies;

  /// 包内记录的原始角色 id。
  final String originalCharacterId;
  final dynamic report;
}

/// `.sfpack` 编解码器。
class SfPackCodec {
  SfPackCodec._();

  /// 当前打包器版本，写入 `requires.min_app_version`。
  static const String appVersion = '1.0.0';

  /// 把实体打成 `.sfpack` 字节。
  ///
  /// [privateKeyPem] 非空时自动签名。
  static PackResult build(
    PackSource source, {
    String? privateKeyPem,
    String? signAlgorithm,
    int? createdTime,
    int? version,
    bool includeOverview = true,
  }) {
    final now = createdTime ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final project = LgdfProject();

    // ---------- 1. 头像 ----------
    final avatar = source.avatarBytes ?? _placeholderAvatar(source.character.name);
    project.put(Lgdf.avatarPath, avatar);

    // ---------- 2. 背景 ----------
    if (source.backgroundBytes != null) {
      project.put(Lgdf.backgroundPath, source.backgroundBytes!);
    }

    // ---------- 3. 角色卡 ----------
    project.putString(
      Lgdf.entryCharacter,
      const JsonEncoder.withIndent('\t').convert(source.character.toV2Json()),
    );

    // ---------- 4. 世界书 ----------
    final worldPaths = <String>[];
    final worldNameMap = <String, String>{};
    final usedNames = <String>{};

    void addWorld(WorldInfoBook book) {
      final slug = Lgdf.slugify(book.name, fallbackPrefix: 'world');
      // 避免重名
      var candidate = slug;
      var counter = 2;
      while (usedNames.contains(candidate)) {
        candidate = '$slug-$counter';
        counter++;
      }
      usedNames.add(candidate);
      final path = '${Lgdf.worldsDir}/$candidate.json';
      project.putString(
        path,
        const JsonEncoder.withIndent('\t').convert(book.toStFormat()),
      );
      worldPaths.add(path);
      // 记录原始书名（文件名可能被 slug 化，中文名无法直接做文件名）
      worldNameMap[path] = book.name;
    }

    for (final w in source.worlds) {
      addWorld(w);
    }
    // 内嵌世界书单独成文件（内容同时留在 character.json 里）
    final book = source.character.characterBook;
    if (source.includeCharacterBook && book != null && book.entries.isNotEmpty) {
      final alreadyIncluded = source.worlds.any(
        (w) => w.id == book.id || (w.name == book.name && w.entries.length == book.entries.length),
      );
      if (!alreadyIncluded) addWorld(book);
    }

    // ---------- 5. 预设 ----------
    String? presetPath;
    if (source.preset != null) {
      presetPath = Lgdf.entryPreset;
      project.putString(
        presetPath,
        const JsonEncoder.withIndent('\t').convert(source.preset!.toJson()),
      );
    }

    // ---------- 6. 正则 ----------
    String? regexPath;
    if (source.regexScripts.isNotEmpty) {
      regexPath = Lgdf.entryRegex;
      project.putString(
        regexPath,
        const JsonEncoder.withIndent('\t').convert(<String, dynamic>{
          'scripts': source.regexScripts.map((e) => e.toJson()).toList(),
        }),
      );
    }

    // ---------- 7. 快捷回复 ----------
    String? qrPath;
    if (source.quickReplies.isNotEmpty) {
      qrPath = Lgdf.entryQuickReplies;
      project.putString(
        qrPath,
        const JsonEncoder.withIndent('\t').convert(<String, dynamic>{
          'items': source.quickReplies.map((e) => e.toJson()).toList(),
        }),
      );
    }

    // ---------- 8. overview.md ----------
    if (includeOverview) {
      project.putString(Lgdf.entryOverview, _buildOverview(source));
    }

    // ---------- 9. registry + metadata ----------
    project.rebuildRegistry(createdTime: now);

    // ---------- 10. info.json ----------
    final slug = Lgdf.slugify(source.character.name);
    final info = LgdfInfo(
      format: Lgdf.format,
      minSdk: Lgdf.sdkVersion,
      name: slug,
      displayName: source.character.name,
      description: source.description ?? source.character.creatorNotes,
      author: source.author ?? (source.character.creator.isEmpty ? null : source.character.creator),
      license: source.license,
      tags: List<String>.from(source.character.tags),
      createdTime: now,
      lastUpdateTime: now,
      version: version ?? 1,
    );
    info.soulforge = SoulforgeExtra(
      profile: Lgdf.profileName,
      profileVersion: Lgdf.profileVersion,
      characterId: source.character.id,
      entry: Lgdf.entryCharacter,
      worlds: worldPaths,
      worldNames: worldNameMap,
      preset: presetPath,
      regex: regexPath,
      quickReplies: qrPath,
      avatar: Lgdf.avatarPath,
      background: source.backgroundBytes != null ? Lgdf.backgroundPath : null,
      requires: PackRequires(minAppVersion: appVersion, optionalWorlds: true),
    );

    // ---------- 11. 签名 ----------
    if (privateKeyPem != null && privateKeyPem.trim().isNotEmpty) {
      final algorithm = signAlgorithm ?? 'RSA-SHA256';
      final payload = Lgdf.canonicalJson(
        info.signingPayload(project.registry!.registeredFiles),
      );
      final signature = RsaSignature.sign(payload, privateKeyPem, algorithm: algorithm);
      info.authorSign = AuthorSign(
        algorithm: algorithm,
        publicKey: RsaSignature.derivePublicKeyPem(privateKeyPem),
        signature: signature,
        signedAt: now,
      );
    }

    project.writeInfo(info);

    // ---------- 12. 打包 ----------
    final bytes = project.toZipBytes();
    final digest = LgdfProject.sha256Hex(bytes);

    return PackResult(
      bytes: bytes,
      digest: digest,
      fileName: '$slug${Lgdf.packExtension}',
      project: project,
    );
  }

  /// 解析 `.sfpack` 字节。
  ///
  /// [validator] 非空时先校验，失败会抛 [LgdfFormatException]。
  static UnpackResult parse(
    Uint8List bytes, {
    LgdfValidator? validator,
    bool skipValidation = false,
  }) {
    final project = LgdfProject.fromZipBytes(bytes);

    if (!skipValidation && validator != null) {
      final report = validator.validate(project);
      if (report.hasFailure) {
        final first = report.firstFailure;
        throw LgdfFormatException(
          '校验失败：${first?.message ?? "未知错误"}',
        );
      }
    }

    final info = project.info;
    if (info == null) {
      throw const LgdfFormatException('缺少 info.json');
    }

    final sf = info.soulforge;
    final entryPath = sf?.entry ?? Lgdf.entryCharacter;

    // ---------- 角色卡 ----------
    final cardJson = project.getJson(entryPath);
    if (cardJson == null) {
      throw LgdfFormatException('角色卡文件不存在或非法: $entryPath');
    }
    final character = CharacterCard.fromJson(
      cardJson,
      id: (sf?.characterId.isNotEmpty ?? false) ? sf!.characterId : _newId(),
    );

    // ---------- 头像 ----------
    Uint8List? avatar;
    if (sf?.avatar != null) {
      avatar = project.get(sf!.avatar!);
    }
    avatar ??= project.get(Lgdf.avatarPath);

    // 容错：PNG 内嵌数据优先于空卡片
    if (avatar != null && !character.hasContent) {
      // 留待调用方处理（这里不引入 PngCardCodec 依赖）
    }

    // ---------- 背景 ----------
    Uint8List? background;
    if (sf?.background != null) {
      background = project.get(sf!.background!);
    }

    // ---------- 世界书 ----------
    final worlds = <WorldInfoBook>[];
    for (final path in sf?.worlds ?? const <String>[]) {
      final json = project.getJson(path);
      if (json == null) continue;
      // 优先用 info.json 里记录的原始书名，回退到文件名
      final recordedName = sf?.worldNames[path];
      final name = (recordedName != null && recordedName.trim().isNotEmpty)
          ? recordedName
          : Lgdf.basenameWithoutExtension(path);
      try {
        final book = WorldInfoBook.fromJson(json, id: _newId(), name: name);
        if (book.entries.isNotEmpty) worlds.add(book);
      } catch (_) {
        // 跳过无法解析的世界书
      }
    }

    // ---------- 预设 ----------
    Preset? preset;
    if (sf?.preset != null) {
      final json = project.getJson(sf!.preset!);
      if (json != null) {
        try {
          preset = Preset.fromJson(json);
          preset.id = _newId();
        } catch (_) {}
      }
    }

    // ---------- 正则 ----------
    final regexScripts = <RegexScript>[];
    if (sf?.regex != null) {
      final json = project.getJson(sf!.regex!);
      if (json != null && json['scripts'] is List) {
        for (final item in json['scripts'] as List) {
          if (item is Map) {
            try {
              final script = RegexScript.fromJson(Map<String, dynamic>.from(item));
              script.id = _newId();
              regexScripts.add(script);
            } catch (_) {}
          }
        }
      }
    }

    // ---------- 快捷回复 ----------
    final quickReplies = <QuickReply>[];
    if (sf?.quickReplies != null) {
      final json = project.getJson(sf!.quickReplies!);
      if (json != null && json['items'] is List) {
        for (final item in json['items'] as List) {
          if (item is Map) {
            try {
              final qr = QuickReply.fromJson(Map<String, dynamic>.from(item));
              qr.id = _newId();
              quickReplies.add(qr);
            } catch (_) {}
          }
        }
      }
    }

    return UnpackResult(
      character: character,
      avatarBytes: avatar,
      backgroundBytes: background,
      worlds: worlds,
      preset: preset,
      regexScripts: regexScripts,
      quickReplies: quickReplies,
      originalCharacterId: sf?.characterId ?? '',
    );
  }

  // ---------- 内部 ----------

  static String _buildOverview(PackSource source) {
    final c = source.character;
    final buffer = StringBuffer();
    buffer.writeln('# ${c.name}');
    buffer.writeln();
    if (c.creatorNotes.trim().isNotEmpty) {
      buffer.writeln(c.creatorNotes.trim());
      buffer.writeln();
    }
    buffer.writeln('## 角色概要');
    buffer.writeln();
    if (c.description.trim().isNotEmpty) {
      final flat = c.description.replaceAll(RegExp(r'\s+'), ' ').trim();
      buffer.writeln(flat.length > 400 ? '${flat.substring(0, 400)}…' : flat);
      buffer.writeln();
    }
    if (c.tags.isNotEmpty) {
      buffer.writeln('**标签**：${c.tags.join(' · ')}');
      buffer.writeln();
    }
    if (c.alternateGreetings.isNotEmpty) {
      buffer.writeln('**备用开场白**：${c.alternateGreetings.length} 段');
      buffer.writeln();
    }
    final worldCount = source.worlds.length +
        ((source.character.characterBook?.entries.isNotEmpty ?? false) ? 1 : 0);
    if (worldCount > 0) {
      buffer.writeln('**世界书**：$worldCount 本');
      buffer.writeln();
    }
    buffer.writeln('---');
    buffer.writeln();
    buffer.writeln('本角色包由 SoulForge 生成，遵循 LGDF 分层数据格式标准。');
    return buffer.toString();
  }

  /// 生成占位头像（无头像时使用）。
  static Uint8List _placeholderAvatar(String name) {
    // 与 PngCardCodec.placeholderPng 一致的实现，但这里避免跨模块依赖
    const size = 400;
    final builder = BytesBuilder();
    builder.add(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

    // IHDR
    final ihdr = BytesBuilder();
    ihdr.add(_u32(size));
    ihdr.add(_u32(size));
    ihdr.add(<int>[8, 2, 0, 0, 0]);
    builder.add(_chunk('IHDR', ihdr.toBytes()));

    // 由名字生成稳定色相
    var hash = 0;
    for (final rune in name.runes) {
      hash = (hash * 31 + rune) & 0x7FFFFFFF;
    }
    final hue = (hash % 360).toDouble();
    final (r, g, b) = _hslToRgb(hue / 360, 0.45, 0.42);

    final raw = BytesBuilder();
    for (var y = 0; y < size; y++) {
      raw.addByte(0);
      for (var x = 0; x < size; x++) {
        final cx = x - size / 2;
        final cy = y - size / 2;
        final dist = (cx * cx + cy * cy) / (size * size / 4);
        final factor = (1 - dist.clamp(0.0, 1.0)) * 0.45 + 0.55;
        raw.addByte((r * factor).clamp(0, 255).toInt());
        raw.addByte((g * factor).clamp(0, 255).toInt());
        raw.addByte((b * factor).clamp(0, 255).toInt());
      }
    }
    builder.add(_chunk('IDAT', _zlibStore(raw.toBytes())));
    builder.add(_chunk('IEND', <int>[]));
    return builder.toBytes();
  }

  static (int, int, int) _hslToRgb(double h, double s, double l) {
    double hue2rgb(double p, double q, double t) {
      var tt = t;
      if (tt < 0) tt += 1;
      if (tt > 1) tt -= 1;
      if (tt < 1 / 6) return p + (q - p) * 6 * tt;
      if (tt < 1 / 2) return q;
      if (tt < 2 / 3) return p + (q - p) * (2 / 3 - tt) * 6;
      return p;
    }

    final q = l < 0.5 ? l * (1 + s) : l + s - l * s;
    final p = 2 * l - q;
    return (
      (hue2rgb(p, q, h + 1 / 3) * 255).round(),
      (hue2rgb(p, q, h) * 255).round(),
      (hue2rgb(p, q, h - 1 / 3) * 255).round(),
    );
  }

  static Uint8List _chunk(String type, List<int> data) {
    final builder = BytesBuilder();
    builder.add(_u32(data.length));
    final typeBytes = latin1.encode(type);
    builder.add(typeBytes);
    builder.add(data);
    builder.add(_u32(_crc32(<int>[...typeBytes, ...data])));
    return builder.toBytes();
  }

  static Uint8List _u32(int v) {
    final value = v & 0xFFFFFFFF;
    return Uint8List.fromList(<int>[
      (value >> 24) & 0xFF,
      (value >> 16) & 0xFF,
      (value >> 8) & 0xFF,
      value & 0xFF,
    ]);
  }

  static int _crc32(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc ^= byte & 0xFF;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  static Uint8List _zlibStore(List<int> data) {
    final out = BytesBuilder();
    out.addByte(0x78);
    out.addByte(0x01);
    var offset = 0;
    const maxBlock = 65535;
    if (data.isEmpty) {
      out.add(<int>[0x01, 0x00, 0x00, 0xFF, 0xFF]);
    }
    while (offset < data.length) {
      final remaining = data.length - offset;
      final blockSize = remaining > maxBlock ? maxBlock : remaining;
      final isLast = offset + blockSize >= data.length;
      out.addByte(isLast ? 0x01 : 0x00);
      out.addByte(blockSize & 0xFF);
      out.addByte((blockSize >> 8) & 0xFF);
      final nlen = (~blockSize) & 0xFFFF;
      out.addByte(nlen & 0xFF);
      out.addByte((nlen >> 8) & 0xFF);
      out.add(data.sublist(offset, offset + blockSize));
      offset += blockSize;
    }
    var a = 1;
    var b = 0;
    for (final byte in data) {
      a = (a + byte) % 65521;
      b = (b + a) % 65521;
    }
    out.add(_u32((b << 16) | a));
    return out.toBytes();
  }

  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${DateTime.now().microsecond % 1000}';
}
