import 'dart:convert';
import 'dart:typed_data';

import '../models/character.dart';

/// PNG tEXt chunk 编解码器。
///
/// SillyTavern / TavernAI 的角色卡是「PNG 头像 + 内嵌 base64 角色卡 JSON」
/// 的形式：在 PNG 的 tEXt chunk 里写 `chara` 关键字，值为 base64 编码的卡片 JSON。
/// 新版还用 `ccv3` 关键字存放 V3 卡片。
class PngCardCodec {
  static const List<int> _pngSignature = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  static const String keyV2 = 'chara';
  static const String keyV3 = 'ccv3';

  /// 判断字节流是否为 PNG。
  static bool isPng(Uint8List bytes) {
    if (bytes.length < 8) return false;
    for (var i = 0; i < 8; i++) {
      if (bytes[i] != _pngSignature[i]) return false;
    }
    return true;
  }

  /// 从 PNG 中提取所有 tEXt 块。
  static Map<String, String> readTextChunks(Uint8List bytes) {
    final result = <String, String>{};
    if (!isPng(bytes)) return result;

    var offset = 8;
    while (offset + 8 <= bytes.length) {
      final length = _readUint32(bytes, offset);
      final typeStart = offset + 4;
      if (typeStart + 4 > bytes.length) break;
      final type = String.fromCharCodes(bytes.sublist(typeStart, typeStart + 4));
      final dataStart = typeStart + 4;
      final dataEnd = dataStart + length;
      if (dataEnd > bytes.length) break;

      if (type == 'tEXt') {
        final data = bytes.sublist(dataStart, dataEnd);
        final nullIndex = data.indexOf(0);
        if (nullIndex > 0) {
          final key = String.fromCharCodes(data.sublist(0, nullIndex));
          final value = String.fromCharCodes(data.sublist(nullIndex + 1));
          result[key] = value;
        }
      } else if (type == 'iTXt') {
        // iTXt: keyword\0compressionFlag\0compressionMethod\0languageTag\0translatedKeyword\0text
        final data = bytes.sublist(dataStart, dataEnd);
        var idx = data.indexOf(0);
        if (idx > 0) {
          final key = String.fromCharCodes(data.sublist(0, idx));
          idx++;
          if (idx < data.length) {
            final compressionFlag = data[idx];
            idx++;
            idx++; // compression method
            final langEnd = data.indexOf(0, idx);
            if (langEnd > 0) {
              idx = langEnd + 1;
              final transEnd = data.indexOf(0, idx);
              if (transEnd > 0) {
                idx = transEnd + 1;
                if (compressionFlag == 0) {
                  result[key] = utf8.decode(data.sublist(idx), allowMalformed: true);
                }
              }
            }
          }
        }
      } else if (type == 'IEND') {
        break;
      }
      offset = dataEnd + 4; // 跳过 CRC
    }
    return result;
  }

  /// 从 PNG 字节中解析角色卡。
  static CharacterCard? decode(Uint8List bytes, {String? id, String? avatarFile}) {
    if (!isPng(bytes)) return null;
    final chunks = readTextChunks(bytes);
    for (final key in <String>[keyV3, keyV2, 'character', 'card']) {
      final raw = chunks[key];
      if (raw == null || raw.trim().isEmpty) continue;
      final card = _tryParseCard(raw, id: id, avatarFile: avatarFile);
      if (card != null) return card;
    }
    return null;
  }

  static CharacterCard? _tryParseCard(String raw, {String? id, String? avatarFile}) {
    var text = raw.trim();
    // 先尝试 base64 解码（ST 的标准做法）
    try {
      final decoded = utf8.decode(base64.decode(text), allowMalformed: true);
      if (decoded.trimLeft().startsWith('{')) text = decoded;
    } catch (_) {
      // 不是 base64，按原文处理
    }
    try {
      final json = jsonDecode(text);
      if (json is Map) {
        return CharacterCard.fromJson(Map<String, dynamic>.from(json), id: id, avatarFile: avatarFile);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// 把角色卡写入 PNG，返回新的 PNG 字节。
  ///
  /// 如果原图已有 `chara` / `ccv3` 块会被替换。
  static Uint8List encode(
    Uint8List pngBytes,
    CharacterCard card, {
    bool writeV3 = false,
    String? overwriteJson,
  }) {
    if (!isPng(pngBytes)) {
      throw ArgumentError('输入不是有效的 PNG 文件');
    }

    final jsonText = overwriteJson ?? card.toV2JsonString(pretty: false);
    final payload = base64.encode(utf8.encode(jsonText));

    final chunksToWrite = <String, String>{keyV2: payload};
    if (writeV3) chunksToWrite[keyV3] = payload;

    final output = BytesBuilder();
    output.add(_pngSignature);

    var offset = 8;
    var wroteCard = false;
    var sawIhdr = false;

    while (offset + 8 <= pngBytes.length) {
      final length = _readUint32(pngBytes, offset);
      final typeStart = offset + 4;
      if (typeStart + 4 > pngBytes.length) break;
      final type = String.fromCharCodes(pngBytes.sublist(typeStart, typeStart + 4));
      final dataStart = typeStart + 4;
      final dataEnd = dataStart + length;
      if (dataEnd + 4 > pngBytes.length) break;

      if (type == 'IHDR') {
        sawIhdr = true;
      }

      // 在 IHDR 之后立即写入角色卡块（符合 PNG 规范建议）
      if (sawIhdr && !wroteCard && type != 'IHDR') {
        for (final entry in chunksToWrite.entries) {
          output.add(_buildTextChunk(entry.key, entry.value));
        }
        wroteCard = true;
      }

      if (type == 'tEXt') {
        final data = pngBytes.sublist(dataStart, dataEnd);
        final nullIndex = data.indexOf(0);
        if (nullIndex > 0) {
          final key = String.fromCharCodes(data.sublist(0, nullIndex));
          if (chunksToWrite.containsKey(key)) {
            // 跳过旧的角色卡块，后面已写入新的
            offset = dataEnd + 4;
            continue;
          }
        }
      }

      if (type == 'IEND') {
        if (!wroteCard) {
          for (final entry in chunksToWrite.entries) {
            output.add(_buildTextChunk(entry.key, entry.value));
          }
          wroteCard = true;
        }
      }

      // 原样复制该块（含长度、类型、数据、CRC）
      output.add(pngBytes.sublist(offset, dataEnd + 4));
      offset = dataEnd + 4;
    }

    return output.toBytes();
  }

  /// 构造一个 tEXt chunk（含 CRC）。
  static Uint8List _buildTextChunk(String key, String value) {
    final keyBytes = latin1.encode(key);
    final valueBytes = latin1.encode(value);
    final data = <int>[...keyBytes, 0, ...valueBytes];

    final builder = BytesBuilder();
    builder.add(_uint32(data.length));
    final typeBytes = latin1.encode('tEXt');
    builder.add(typeBytes);
    builder.add(data);
    final crcInput = <int>[...typeBytes, ...data];
    builder.add(_uint32(_crc32(crcInput)));
    return builder.toBytes();
  }

  static int _readUint32(Uint8List bytes, int offset) {
    return (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
  }

  static Uint8List _uint32(int value) {
    final v = value & 0xFFFFFFFF;
    return Uint8List.fromList(<int>[
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ]);
  }

  static int _crc32(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc ^= byte & 0xFF;
      for (var i = 0; i < 8; i++) {
        if ((crc & 1) != 0) {
          crc = (crc >> 1) ^ 0xEDB88320;
        } else {
          crc >>= 1;
        }
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  /// 生成一张纯色占位 PNG（用于没有头像的角色）。
  static Uint8List placeholderPng({int size = 256, int r = 64, int g = 96, int b = 160}) {
    final builder = BytesBuilder();
    builder.add(_pngSignature);

    // IHDR
    final ihdr = BytesBuilder();
    ihdr.add(_uint32(size));
    ihdr.add(_uint32(size));
    ihdr.add(<int>[8, 2, 0, 0, 0]); // bit depth 8, color type 2 (RGB)
    builder.add(_chunk('IHDR', ihdr.toBytes()));

    // IDAT（未压缩的 zlib 存储块）
    final raw = BytesBuilder();
    for (var y = 0; y < size; y++) {
      raw.addByte(0); // filter type none
      for (var x = 0; x < size; x++) {
        // 简单径向渐变，避免死板纯色
        final cx = x - size / 2;
        final cy = y - size / 2;
        final dist = (cx * cx + cy * cy) / (size * size / 4);
        final factor = (1 - dist.clamp(0.0, 1.0)) * 0.5 + 0.5;
        raw.addByte((r * factor).clamp(0, 255).toInt());
        raw.addByte((g * factor).clamp(0, 255).toInt());
        raw.addByte((b * factor).clamp(0, 255).toInt());
      }
    }
    builder.add(_chunk('IDAT', _zlibStore(raw.toBytes())));
    builder.add(_chunk('IEND', <int>[]));
    return builder.toBytes();
  }

  static Uint8List _chunk(String type, List<int> data) {
    final builder = BytesBuilder();
    builder.add(_uint32(data.length));
    final typeBytes = latin1.encode(type);
    builder.add(typeBytes);
    builder.add(data);
    builder.add(_uint32(_crc32(<int>[...typeBytes, ...data])));
    return builder.toBytes();
  }

  /// 用 zlib 的 stored（无压缩）块包装数据，避免引入压缩依赖。
  static Uint8List _zlibStore(List<int> data) {
    final out = BytesBuilder();
    out.addByte(0x78); // zlib header
    out.addByte(0x01);

    var offset = 0;
    const maxBlock = 65535;
    if (data.isEmpty) {
      out.addByte(0x01);
      out.addByte(0x00);
      out.addByte(0x00);
      out.addByte(0xFF);
      out.addByte(0xFF);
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

    // adler32
    var a = 1;
    var b = 0;
    for (final byte in data) {
      a = (a + byte) % 65521;
      b = (b + a) % 65521;
    }
    final adler = (b << 16) | a;
    out.add(_uint32(adler));
    return out.toBytes();
  }
}
