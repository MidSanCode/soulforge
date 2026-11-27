import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// RSA PKCS#1 v1.5 签名与验签。
///
/// LGDF 4.3 要求 RSA-SHA256 / RSA-SHA512，这里用纯 Dart 实现：
/// 大数运算交给 `BigInt`，ASN.1 DER 解析手写。
///
/// 不依赖 `pointycastle` 是为了避免为单一功能引入大依赖；
/// 代价是只支持 PKCS#1 v1.5（不支持 PSS），这对本规范足够。
class RsaSignature {
  RsaSignature._();

  /// 最小可接受的模长（位）。低于此值拒绝，避免弱密钥。
  static const int minModulusBits = 1024;

  // ---------- 签名 ----------

  /// 用 PEM 私钥对 [message] 签名。
  ///
  /// [algorithm] 支持 `RSA-SHA256`、`RSA-SHA512`。
  /// 返回 Base64 签名值。
  static String sign(
    String message,
    String privateKeyPem, {
    String algorithm = 'RSA-SHA256',
  }) {
    final key = _parsePrivateKey(privateKeyPem);
    final digestInfo = _digestInfo(message, algorithm);
    final em = _emsaPkcs1V15Encode(digestInfo, key.modulusBitLength);
    final signature = _modPow(_bytesToBigInt(em), key.privateExponent, key.modulus);
    return base64.encode(_bigIntToBytes(signature, key.modulusByteLength));
  }

  // ---------- 验签 ----------

  /// 用 PEM 公钥验证签名。
  ///
  /// 返回验证结果对象，而不是抛异常——调用方需要区分
  /// 「签名错误」与「公钥格式不对」。
  static RsaVerifyResult verify(
    String message,
    String signatureBase64,
    String publicKeyPem, {
    String algorithm = 'RSA-SHA256',
  }) {
    _RsaPublicKey key;
    try {
      key = _parsePublicKey(publicKeyPem);
    } catch (e) {
      return RsaVerifyResult.invalidKey('公钥解析失败: $e');
    }

    if (key.modulusBitLength < minModulusBits) {
      return RsaVerifyResult.invalidKey(
        '密钥过短（${key.modulusBitLength} 位，要求至少 $minModulusBits 位）',
      );
    }

    Uint8List signatureBytes;
    try {
      signatureBytes = base64.decode(signatureBase64.trim());
    } catch (_) {
      return RsaVerifyResult.invalidSignature('签名值不是合法 Base64');
    }

    if (signatureBytes.length != key.modulusByteLength) {
      return RsaVerifyResult.invalidSignature(
        '签名长度 ${signatureBytes.length} 与模长 ${key.modulusByteLength} 不符',
      );
    }

    final s = _bytesToBigInt(signatureBytes);
    if (s >= key.modulus) {
      return RsaVerifyResult.invalidSignature('签名值超出模数范围');
    }

    final m = _modPow(s, key.publicExponent, key.modulus);
    final em = _bigIntToBytes(m, key.modulusByteLength);

    // 重新编码期望的 EM，逐字节比对（比解析再比较更严格）
    final expectedDigestInfo = _digestInfo(message, algorithm);
    final expectedEm = _emsaPkcs1V15Encode(expectedDigestInfo, key.modulusBitLength);

    if (em.length != expectedEm.length) {
      return RsaVerifyResult.invalidSignature('编码长度不符');
    }
    var diff = 0;
    for (var i = 0; i < em.length; i++) {
      diff |= em[i] ^ expectedEm[i];
    }
    if (diff != 0) {
      return RsaVerifyResult.invalidSignature('摘要不匹配');
    }

    return RsaVerifyResult.valid();
  }

  /// 从私钥推导公钥 PEM（便于导出时同时给出公钥）。
  static String derivePublicKeyPem(String privateKeyPem) {
    final key = _parsePrivateKey(privateKeyPem);
    final der = _encodeSpkiPublicKey(key.modulus, key.publicExponent);
    return _pemWrap('PUBLIC KEY', der);
  }

  // ---------- 摘要 ----------

  static List<int> _digestInfo(String message, String algorithm) {
    final bytes = utf8.encode(message);
    switch (algorithm.toUpperCase()) {
      case 'RSA-SHA256':
        final digest = sha256.convert(bytes).bytes;
        // DigestInfo 前缀（RFC 8017 附录 A.2.4）
        const prefix = <int>[
          0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01,
          0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20,
        ];
        return <int>[...prefix, ...digest];
      case 'RSA-SHA512':
        final digest = sha512.convert(bytes).bytes;
        const prefix = <int>[
          0x30, 0x51, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01,
          0x65, 0x03, 0x04, 0x02, 0x03, 0x05, 0x00, 0x04, 0x40,
        ];
        return <int>[...prefix, ...digest];
      default:
        throw ArgumentError('不支持的签名算法: $algorithm');
    }
  }

  // ---------- EMSA-PKCS1-v1_5 ----------

  static Uint8List _emsaPkcs1V15Encode(List<int> digestInfo, int modulusBits) {
    final k = (modulusBits + 7) ~/ 8;
    final tLen = digestInfo.length;
    if (k < tLen + 11) {
      throw ArgumentError('模长太短，无法容纳摘要信息');
    }
    final psLen = k - tLen - 3;
    final em = Uint8List(k);
    em[0] = 0x00;
    em[1] = 0x01;
    for (var i = 0; i < psLen; i++) {
      em[2 + i] = 0xFF;
    }
    em[2 + psLen] = 0x00;
    em.setRange(3 + psLen, k, digestInfo);
    return em;
  }

  // ---------- 大数运算 ----------

  static BigInt _modPow(BigInt base, BigInt exponent, BigInt modulus) {
    if (modulus == BigInt.one) return BigInt.zero;
    var result = BigInt.one;
    var b = base % modulus;
    var e = exponent;
    while (e > BigInt.zero) {
      if (e.isOdd) {
        result = (result * b) % modulus;
      }
      e = e >> 1;
      b = (b * b) % modulus;
    }
    return result;
  }

  static BigInt _bytesToBigInt(List<int> bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b & 0xFF);
    }
    return result;
  }

  static Uint8List _bigIntToBytes(BigInt value, int length) {
    final out = Uint8List(length);
    var v = value;
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xFF)).toInt();
      v = v >> 8;
    }
    return out;
  }

  // ---------- PEM / DER ----------

  static String _pemWrap(String label, List<int> der) {
    final b64 = base64.encode(der);
    final buffer = StringBuffer('-----BEGIN $label-----\n');
    for (var i = 0; i < b64.length; i += 64) {
      buffer.writeln(b64.substring(i, math.min(i + 64, b64.length)));
    }
    // PEM 必须以换行结尾，否则 OpenSSL 等工具会把末尾的 "-----" 当成内容
    buffer.writeln('-----END $label-----');
    return buffer.toString();
  }

  /// 去掉 PEM 头尾，返回 DER 字节。
  static Uint8List _pemToDer(String pem) {
    final lines = pem.split(RegExp(r'\r?\n'));
    final buffer = StringBuffer();
    var inBody = false;
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('-----BEGIN')) {
        inBody = true;
        continue;
      }
      if (trimmed.startsWith('-----END')) break;
      if (inBody) buffer.write(trimmed);
    }
    if (buffer.isEmpty) {
      // 可能整串就是 base64（无 PEM 封装）
      final cleaned = pem.replaceAll(RegExp(r'\s'), '');
      return Uint8List.fromList(base64.decode(cleaned));
    }
    return Uint8List.fromList(base64.decode(buffer.toString()));
  }

  /// 极简 DER 读取器。
  static _DerReader _reader(Uint8List data) => _DerReader(data, 0);

  static _RsaPublicKey _parsePublicKey(String pem) {
    final der = _pemToDer(pem);
    final reader = _reader(der);
    final node = reader.readNode();

    // SubjectPublicKeyInfo ::= SEQUENCE { algorithm, subjectPublicKey BIT STRING }
    if (node.tag == 0x30) {
      final seq = _DerReader(node.content, 0);
      final alg = seq.readNode();
      final bitString = seq.readNode();

      if (bitString.tag == 0x03) {
        // 跳过 unused bits 计数
        final keyBytes = bitString.content.sublist(1);
        if (alg.tag != 0x30) throw const FormatException('算法标识不是 SEQUENCE');

        // RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }
        final keyReader = _reader(Uint8List.fromList(keyBytes));
        final keyNode = keyReader.readNode();
        if (keyNode.tag != 0x30) throw const FormatException('RSAPublicKey 不是 SEQUENCE');
        final inner = _DerReader(keyNode.content, 0);
        final modulus = inner.readNode();
        final exponent = inner.readNode();
        if (modulus.tag != 0x02 || exponent.tag != 0x02) {
          throw const FormatException('RSAPublicKey 字段类型错误');
        }
        return _RsaPublicKey(
          _bytesToBigInt(modulus.content),
          _bytesToBigInt(exponent.content),
        );
      }
    }

    // 也可能直接是 PKCS#1 RSAPublicKey
    final inner = _DerReader(node.content, 0);
    final modulus = inner.readNode();
    final exponent = inner.readNode();
    if (modulus.tag == 0x02 && exponent.tag == 0x02) {
      return _RsaPublicKey(
        _bytesToBigInt(modulus.content),
        _bytesToBigInt(exponent.content),
      );
    }
    throw const FormatException('无法识别的公钥结构');
  }

  static _RsaPrivateKey _parsePrivateKey(String pem) {
    final der = _pemToDer(pem);
    final reader = _reader(der);
    final node = reader.readNode();

    // PKCS#8 PrivateKeyInfo ::= SEQUENCE { version, algorithm, privateKey OCTET STRING }
    if (node.tag == 0x30) {
      final seq = _DerReader(node.content, 0);
      final version = seq.readNode();
      if (version.tag == 0x02) {
        final alg = seq.readNode();
        final privateKeyOctets = seq.readNode();
        if (alg.tag == 0x30 && privateKeyOctets.tag == 0x04) {
          // 里面是 PKCS#1 RSAPrivateKey
          final pkcs1 = _reader(Uint8List.fromList(privateKeyOctets.content)).readNode();
          if (pkcs1.tag == 0x30) {
            return _parsePkcs1Private(_DerReader(pkcs1.content, 0));
          }
        }
        // 否则可能就是 PKCS#1（version 后面直接跟 modulus）
        final seq2 = _DerReader(node.content, 0);
        seq2.readNode(); // version
        return _parsePkcs1Private(seq2);
      }
    }
    throw const FormatException('无法识别的私钥结构');
  }

  static _RsaPrivateKey _parsePkcs1Private(_DerReader reader) {
    // RSAPrivateKey ::= SEQUENCE {
    //   version, modulus, publicExponent, privateExponent,
    //   prime1, prime2, exponent1, exponent2, coefficient }
    final version = reader.readNode();
    if (version.tag != 0x02) throw const FormatException('RSAPrivateKey version 类型错误');
    final modulus = reader.readNode();
    final publicExponent = reader.readNode();
    final privateExponent = reader.readNode();
    if (modulus.tag != 0x02 || publicExponent.tag != 0x02 || privateExponent.tag != 0x02) {
      throw const FormatException('RSAPrivateKey 关键字段类型错误');
    }
    return _RsaPrivateKey(
      _bytesToBigInt(modulus.content),
      _bytesToBigInt(publicExponent.content),
      _bytesToBigInt(privateExponent.content),
    );
  }

  /// 编码 SubjectPublicKeyInfo（SPKI）公钥。
  static Uint8List _encodeSpkiPublicKey(BigInt modulus, BigInt publicExponent) {
    final rsaKey = _derSequence(<List<int>>[
      _derInteger(modulus),
      _derInteger(publicExponent),
    ]);
    // AlgorithmIdentifier: SEQUENCE { OID rsaEncryption, NULL }
    const rsaOid = <int>[
      0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
    ];
    final algorithm = _derSequence(<List<int>>[
      rsaOid,
      <int>[0x05, 0x00], // NULL
    ]);
    // BIT STRING：前缀 0x00 表示 0 个 unused bits
    final bitString = _derTlv(0x03, <int>[0x00, ...rsaKey]);
    return Uint8List.fromList(_derSequence(<List<int>>[algorithm, bitString]));
  }

  static List<int> _derInteger(BigInt value) {
    var bytes = <int>[];
    var v = value;
    if (v == BigInt.zero) {
      bytes = <int>[0];
    } else {
      while (v > BigInt.zero) {
        bytes.insert(0, (v & BigInt.from(0xFF)).toInt());
        v = v >> 8;
      }
      // 最高位为 1 时补 0x00，表示正数
      if ((bytes.first & 0x80) != 0) bytes.insert(0, 0);
    }
    return _derTlv(0x02, bytes);
  }

  static List<int> _derSequence(List<List<int>> items) {
    final content = <int>[];
    for (final item in items) {
      content.addAll(item);
    }
    return _derTlv(0x30, content);
  }

  static List<int> _derTlv(int tag, List<int> content) {
    final out = <int>[tag];
    final len = content.length;
    if (len < 0x80) {
      out.add(len);
    } else if (len <= 0xFF) {
      out.addAll(<int>[0x81, len]);
    } else if (len <= 0xFFFF) {
      out.addAll(<int>[0x82, (len >> 8) & 0xFF, len & 0xFF]);
    } else {
      out.addAll(<int>[0x83, (len >> 16) & 0xFF, (len >> 8) & 0xFF, len & 0xFF]);
    }
    out.addAll(content);
    return out;
  }
}

/// 极简 DER 节点读取器。
class _DerReader {
  _DerReader(this.data, this.offset);

  final Uint8List data;
  int offset;

  bool get hasMore => offset < data.length;

  _DerNode readNode() {
    if (offset + 2 > data.length) {
      throw const FormatException('DER 数据不完整');
    }
    final tag = data[offset];
    offset++;
    var len = data[offset];
    offset++;

    if ((len & 0x80) != 0) {
      final numBytes = len & 0x7F;
      if (numBytes == 0 || numBytes > 4) {
        throw const FormatException('不支持的 DER 长度编码');
      }
      len = 0;
      for (var i = 0; i < numBytes; i++) {
        len = (len << 8) | data[offset];
        offset++;
      }
    }

    if (offset + len > data.length) {
      throw const FormatException('DER 内容超出边界');
    }
    final content = data.sublist(offset, offset + len);
    offset += len;
    return _DerNode(tag, content);
  }
}

class _DerNode {
  _DerNode(this.tag, this.content);
  final int tag;
  final Uint8List content;
}

class _RsaPublicKey {
  _RsaPublicKey(this.modulus, this.publicExponent);

  final BigInt modulus;
  final BigInt publicExponent;

  int get modulusBitLength => modulus.bitLength;
  int get modulusByteLength => (modulus.bitLength + 7) ~/ 8;
}

class _RsaPrivateKey {
  _RsaPrivateKey(this.modulus, this.publicExponent, this.privateExponent);

  final BigInt modulus;
  final BigInt publicExponent;
  final BigInt privateExponent;

  int get modulusBitLength => modulus.bitLength;
  int get modulusByteLength => (modulus.bitLength + 7) ~/ 8;
}

/// 验签结果。
class RsaVerifyResult {
  RsaVerifyResult._(this.status, this.message);

  final RsaVerifyStatus status;
  final String? message;

  bool get ok => status == RsaVerifyStatus.valid;

  factory RsaVerifyResult.valid() => RsaVerifyResult._(RsaVerifyStatus.valid, null);

  factory RsaVerifyResult.invalidKey(String message) =>
      RsaVerifyResult._(RsaVerifyStatus.invalidKey, message);

  factory RsaVerifyResult.invalidSignature(String message) =>
      RsaVerifyResult._(RsaVerifyStatus.invalidSignature, message);

  @override
  String toString() => switch (status) {
        RsaVerifyStatus.valid => '签名有效',
        RsaVerifyStatus.invalidKey => '公钥无效：$message',
        RsaVerifyStatus.invalidSignature => '签名无效：$message',
      };
}

enum RsaVerifyStatus { valid, invalidKey, invalidSignature }
