/// LGDF `info.json` 核心配置。
class LgdfInfo {
  LgdfInfo({
    this.format = 'lgdf',
    this.minSdk = 1,
    required this.name,
    this.displayName,
    this.description = '',
    this.author,
    this.authorSign,
    this.license,
    this.tags = const <String>[],
    required this.createdTime,
    required this.lastUpdateTime,
    this.version = 1,
    this.extra = const <String, dynamic>{},
  });

  /// 固定 `"lgdf"`。
  String format;

  /// 读取所需最低 SDK 版本。
  int minSdk;

  /// 工程标识名，`^[a-z0-9_-]+$`。
  String name;

  /// 人类可读显示名。
  String? displayName;

  String description;
  String? author;
  AuthorSign? authorSign;
  String? license;
  List<String> tags;

  /// Unix 秒（UTC）。
  int createdTime;

  /// Unix 秒，须 >= [createdTime]。
  int lastUpdateTime;

  /// 工程版本号，>= 1。
  int version;

  Map<String, dynamic> extra;

  /// SoulForge profile 扩展。
  SoulforgeExtra? get soulforge {
    final raw = extra['soulforge'];
    if (raw is Map) {
      return SoulforgeExtra.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }

  set soulforge(SoulforgeExtra? value) {
    final map = Map<String, dynamic>.from(extra);
    if (value == null) {
      map.remove('soulforge');
    } else {
      map['soulforge'] = value.toJson();
    }
    extra = map;
  }

  String get effectiveDisplayName =>
      (displayName != null && displayName!.trim().isNotEmpty) ? displayName! : name;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'format': format,
      'min_sdk': minSdk,
      'name': name,
      'description': description,
      'tags': tags,
      'created_time': createdTime,
      'last_update_time': lastUpdateTime,
      'version': version,
      'extra': extra,
    };
    if (displayName != null) map['display_name'] = displayName;
    if (author != null) map['author'] = author;
    if (license != null) map['license'] = license;
    if (authorSign != null) map['author_sign'] = authorSign!.toJson();
    return map;
  }

  factory LgdfInfo.fromJson(Map<String, dynamic> json) {
    int intOf(String key, int fallback) {
      final v = json[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v) ?? fallback;
      return fallback;
    }

    return LgdfInfo(
      format: (json['format'] ?? 'lgdf').toString(),
      minSdk: intOf('min_sdk', 1),
      name: (json['name'] ?? '').toString(),
      displayName: json['display_name']?.toString(),
      description: (json['description'] ?? '').toString(),
      author: json['author']?.toString(),
      authorSign: json['author_sign'] is Map
          ? AuthorSign.fromJson(Map<String, dynamic>.from(json['author_sign'] as Map))
          : null,
      license: json['license']?.toString(),
      tags: (json['tags'] is List)
          ? (json['tags'] as List).map((e) => e.toString()).toList()
          : <String>[],
      createdTime: intOf('created_time', 0),
      lastUpdateTime: intOf('last_update_time', 0),
      version: intOf('version', 1),
      extra: json['extra'] is Map
          ? Map<String, dynamic>.from(json['extra'] as Map)
          : <String, dynamic>{},
    );
  }

  /// 生成用于签名的摘要对象（LGDF 4.3）。
  Map<String, dynamic> signingPayload(List<String> registeredFiles) {
    return <String, dynamic>{
      'format': format,
      'min_sdk': minSdk,
      'name': name,
      'registered_files': List<String>.from(registeredFiles)..sort(),
      'version': version,
    };
  }
}

/// `info.json.extra.soulforge`。
class SoulforgeExtra {
  SoulforgeExtra({
    this.profile = 'character-pack',
    this.profileVersion = 1,
    this.characterId = '',
    this.entry = 'spec/character.json',
    this.worlds = const <String>[],
    this.worldNames = const <String, String>{},
    this.preset,
    this.regex,
    this.quickReplies,
    this.avatar,
    this.background,
    this.requires,
  });

  String profile;
  int profileVersion;
  String characterId;

  /// 角色卡路径。
  String entry;

  /// 世界书路径列表，顺序即导入顺序。
  List<String> worlds;

  /// 世界书路径 → 显示名。
  ///
  /// 文件名会被 slug 化（中文无法直接做文件名），
  /// 原始书名在这里保留，导入时优先使用。
  Map<String, String> worldNames;

  String? preset;
  String? regex;
  String? quickReplies;
  String? avatar;
  String? background;
  PackRequires? requires;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'profile': profile,
      'profile_version': profileVersion,
      'character_id': characterId,
      'entry': entry,
      'worlds': worlds,
    };
    if (worldNames.isNotEmpty) map['world_names'] = worldNames;
    if (preset != null) map['preset'] = preset;
    if (regex != null) map['regex'] = regex;
    if (quickReplies != null) map['quick_replies'] = quickReplies;
    if (avatar != null) map['avatar'] = avatar;
    if (background != null) map['background'] = background;
    if (requires != null) map['requires'] = requires!.toJson();
    return map;
  }

  factory SoulforgeExtra.fromJson(Map<String, dynamic> json) {
    return SoulforgeExtra(
      profile: (json['profile'] ?? 'character-pack').toString(),
      profileVersion: (json['profile_version'] as num?)?.toInt() ?? 1,
      characterId: (json['character_id'] ?? '').toString(),
      entry: (json['entry'] ?? 'spec/character.json').toString(),
      worlds: (json['worlds'] is List)
          ? (json['worlds'] as List).map((e) => e.toString()).toList()
          : <String>[],
      worldNames: (json['world_names'] is Map)
          ? (json['world_names'] as Map).map((k, v) => MapEntry(k.toString(), v.toString()))
          : <String, String>{},
      preset: json['preset']?.toString(),
      regex: json['regex']?.toString(),
      quickReplies: json['quick_replies']?.toString(),
      avatar: json['avatar']?.toString(),
      background: json['background']?.toString(),
      requires: json['requires'] is Map
          ? PackRequires.fromJson(Map<String, dynamic>.from(json['requires'] as Map))
          : null,
    );
  }
}

/// `extra.soulforge.requires`。
class PackRequires {
  PackRequires({this.minAppVersion, this.optionalWorlds = false});

  /// SoulForge 最低版本。
  String? minAppVersion;

  /// 为 true 时世界书缺失不视为错误。
  bool optionalWorlds;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{'optional_worlds': optionalWorlds};
    if (minAppVersion != null) map['min_app_version'] = minAppVersion;
    return map;
  }

  factory PackRequires.fromJson(Map<String, dynamic> json) => PackRequires(
        minAppVersion: json['min_app_version']?.toString(),
        optionalWorlds: json['optional_worlds'] == true,
      );
}

/// LGDF 作者签名（`info.json.author_sign`）。
class AuthorSign {
  AuthorSign({
    required this.algorithm,
    required this.publicKey,
    required this.signature,
    required this.signedAt,
  });

  /// `RSA-SHA256` / `RSA-SHA512` / `ECDSA-P256-SHA256` / `ECDSA-P384-SHA384`
  String algorithm;

  /// PEM 格式公钥。
  String publicKey;

  /// Base64 签名值。
  String signature;

  /// 签名时间（Unix 秒）。
  int signedAt;

  bool get isRsa => algorithm.startsWith('RSA-');
  bool get isEcdsa => algorithm.startsWith('ECDSA-');

  Map<String, dynamic> toJson() => <String, dynamic>{
        'algorithm': algorithm,
        'public_key': publicKey,
        'signature': signature,
        'signed_at': signedAt,
      };

  factory AuthorSign.fromJson(Map<String, dynamic> json) => AuthorSign(
        algorithm: (json['algorithm'] ?? '').toString(),
        publicKey: (json['public_key'] ?? '').toString(),
        signature: (json['signature'] ?? '').toString(),
        signedAt: (json['signed_at'] as num?)?.toInt() ?? 0,
      );
}

/// LGDF `registry.json`。
class LgdfRegistry {
  LgdfRegistry({
    List<String>? registeredFiles,
    this.assetCount,
    this.timestampSign,
    this.extra = const <String, dynamic>{},
  }) : registeredFiles = registeredFiles ?? <String>[];

  /// 注册资源清单，`/` 分隔，建议排序。
  List<String> registeredFiles;
  int? assetCount;
  TimestampSign? timestampSign;
  Map<String, dynamic> extra;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'registered_files': registeredFiles,
      'extra': extra,
    };
    map['asset_count'] = assetCount ?? registeredFiles.length;
    if (timestampSign != null) map['timestamp_sign'] = timestampSign!.toJson();
    return map;
  }

  factory LgdfRegistry.fromJson(Map<String, dynamic> json) => LgdfRegistry(
        registeredFiles: (json['registered_files'] is List)
            ? (json['registered_files'] as List).map((e) => e.toString()).toList()
            : <String>[],
        assetCount: (json['asset_count'] as num?)?.toInt(),
        timestampSign: json['timestamp_sign'] is Map
            ? TimestampSign.fromJson(Map<String, dynamic>.from(json['timestamp_sign'] as Map))
            : null,
        extra: json['extra'] is Map
            ? Map<String, dynamic>.from(json['extra'] as Map)
            : <String, dynamic>{},
      );
}

/// RFC 3161 时间戳签名。
class TimestampSign {
  TimestampSign({required this.tsaUrl, required this.token, required this.signedAt});

  String tsaUrl;
  String token;
  int signedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'tsa_url': tsaUrl,
        'token': token,
        'signed_at': signedAt,
      };

  factory TimestampSign.fromJson(Map<String, dynamic> json) => TimestampSign(
        tsaUrl: (json['tsa_url'] ?? '').toString(),
        token: (json['token'] ?? '').toString(),
        signedAt: (json['signed_at'] as num?)?.toInt() ?? 0,
      );
}

/// LGDF `metadata/<path>.json` 资源元数据。
class AssetMetadata {
  AssetMetadata({
    required this.path,
    required this.type,
    this.mime,
    this.format,
    required this.size,
    required this.sha256,
    this.hashAlgorithm = 'sha256',
    required this.createdTime,
    required this.lastUpdateTime,
    this.width,
    this.height,
    this.durationSeconds,
    this.sampleRate,
    this.channels,
    this.bitDepth,
    this.vertices,
    this.triangles,
    this.encoding,
    this.extra = const <String, dynamic>{},
  });

  /// 资源相对路径。
  String path;

  /// `image` / `audio` / `video` / `model` / `text` / `binary` / `other`
  String type;
  String? mime;
  String? format;

  /// 字节数。
  int size;

  /// SHA-256，全小写十六进制。
  String sha256;
  String hashAlgorithm;
  int createdTime;
  int lastUpdateTime;

  // image
  int? width;
  int? height;

  // audio
  double? durationSeconds;
  int? sampleRate;
  int? channels;
  int? bitDepth;

  // model
  int? vertices;
  int? triangles;

  // text
  String? encoding;

  Map<String, dynamic> extra;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'path': path,
      'type': type,
      'size': size,
      'sha256': sha256,
      'hash_algorithm': hashAlgorithm,
      'created_time': createdTime,
      'last_update_time': lastUpdateTime,
      'extra': extra,
    };
    if (mime != null) map['mime'] = mime;
    if (format != null) map['format'] = format;
    if (width != null) map['width'] = width;
    if (height != null) map['height'] = height;
    if (durationSeconds != null) map['duration_seconds'] = durationSeconds;
    if (sampleRate != null) map['sample_rate'] = sampleRate;
    if (channels != null) map['channels'] = channels;
    if (bitDepth != null) map['bit_depth'] = bitDepth;
    if (vertices != null) map['vertices'] = vertices;
    if (triangles != null) map['triangles'] = triangles;
    if (encoding != null) map['encoding'] = encoding;
    return map;
  }

  factory AssetMetadata.fromJson(Map<String, dynamic> json) {
    int? nullableInt(String key) => (json[key] as num?)?.toInt();

    return AssetMetadata(
      path: (json['path'] ?? '').toString(),
      type: (json['type'] ?? 'binary').toString(),
      mime: json['mime']?.toString(),
      format: json['format']?.toString(),
      size: nullableInt('size') ?? 0,
      sha256: (json['sha256'] ?? '').toString(),
      hashAlgorithm: (json['hash_algorithm'] ?? 'sha256').toString(),
      createdTime: nullableInt('created_time') ?? 0,
      lastUpdateTime: nullableInt('last_update_time') ?? 0,
      width: nullableInt('width'),
      height: nullableInt('height'),
      durationSeconds: (json['duration_seconds'] as num?)?.toDouble(),
      sampleRate: nullableInt('sample_rate'),
      channels: nullableInt('channels'),
      bitDepth: nullableInt('bit_depth'),
      vertices: nullableInt('vertices'),
      triangles: nullableInt('triangles'),
      encoding: json['encoding']?.toString(),
      extra: json['extra'] is Map
          ? Map<String, dynamic>.from(json['extra'] as Map)
          : <String, dynamic>{},
    );
  }
}
