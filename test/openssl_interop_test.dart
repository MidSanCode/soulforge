import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/lgdf/lgdf.dart';
import 'package:soulforge/core/lgdf/rsa_signature.dart';
import 'package:soulforge/core/lgdf/sfpack_codec.dart';
import 'package:soulforge/core/models/character.dart';

/// 与 OpenSSL 的互通性测试。
///
/// 这组测试的价值在于：Dart 自己编码、自己解码总是自洽的，
/// 只有让外部工具验证，才能发现 DER/PEM 编码的真实缺陷
/// （例如 PEM 末尾缺换行导致 OpenSSL 解析失败）。
void main() {
  late String privatePem;
  late String opensslPath;

  setUpAll(() {
    privatePem = File('test/fixtures/private.pem').readAsStringSync();

    // 定位 openssl
    const candidates = <String>[
      r'E:\Git\usr\bin\openssl.exe',
      r'E:\Git\mingw64\bin\openssl.exe',
      r'C:\Program Files\Git\usr\bin\openssl.exe',
      'openssl',
    ];
    opensslPath = '';
    for (final c in candidates) {
      if (c == 'openssl') {
        opensslPath = c;
        break;
      }
      if (File(c).existsSync()) {
        opensslPath = c;
        break;
      }
    }
  });

  /// 检查 openssl 是否可用。
  bool hasOpenssl() {
    try {
      final result = Process.runSync(opensslPath, <String>['version']);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  CharacterCard buildCharacter() => CharacterCard(
        id: 'openssl-test',
        name: 'OpenSSL Test',
        description: '用于验证签名互通性',
        firstMessage: 'hello',
      );

  test('PEM 公钥以换行结尾（OpenSSL 要求）', () {
    final packed = SfPackCodec.build(
      PackSource(character: buildCharacter()),
      privateKeyPem: privatePem,
    );
    final pem = packed.project.info!.authorSign!.publicKey;

    expect(pem.endsWith('\n'), isTrue,
        reason: 'PEM 必须以换行结尾，否则 OpenSSL 会把 "-----" 当成内容');
    expect(pem, contains('-----BEGIN PUBLIC KEY-----'));
    expect(pem, contains('-----END PUBLIC KEY-----'));
  });

  test('Dart 生成的签名能被 OpenSSL 验证', () {
    if (!hasOpenssl()) {
      markTestSkipped('openssl 不可用，跳过');
      return;
    }

    final packed = SfPackCodec.build(
      PackSource(character: buildCharacter()),
      privateKeyPem: privatePem,
    );

    final info = packed.project.info!;
    final sign = info.authorSign!;
    final payload = Lgdf.canonicalJson(
      info.signingPayload(packed.project.registry!.registeredFiles),
    );

    // 写到临时目录，交给 OpenSSL
    final dir = Directory.systemTemp.createTempSync('sfpack_openssl_');
    try {
      final payloadFile = File('${dir.path}/payload.json')
        ..writeAsBytesSync(utf8.encode(payload));
      final sigFile = File('${dir.path}/sig.bin')
        ..writeAsBytesSync(base64.decode(sign.signature));
      final pubFile = File('${dir.path}/pub.pem')
        ..writeAsStringSync(sign.publicKey);

      final result = Process.runSync(opensslPath, <String>[
        'dgst',
        '-sha256',
        '-verify',
        pubFile.path,
        '-signature',
        sigFile.path,
        payloadFile.path,
      ]);

      expect(result.exitCode, 0,
          reason: 'OpenSSL 验签失败：${result.stdout}\n${result.stderr}');
      expect(result.stdout.toString(), contains('Verified OK'));
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('OpenSSL 生成的签名能被 Dart 验证（反向）', () {
    if (!hasOpenssl()) {
      markTestSkipped('openssl 不可用，跳过');
      return;
    }

    const payload = '{"format":"lgdf","min_sdk":1,"name":"reverse","version":1}';
    final dir = Directory.systemTemp.createTempSync('sfpack_reverse_');
    try {
      final payloadFile = File('${dir.path}/payload.json')
        ..writeAsBytesSync(utf8.encode(payload));
      final privateFile = File('${dir.path}/private.pem')
        ..writeAsStringSync(privatePem);
      final sigFile = File('${dir.path}/sig.bin');

      final signResult = Process.runSync(opensslPath, <String>[
        'dgst',
        '-sha256',
        '-sign',
        privateFile.path,
        '-out',
        sigFile.path,
        payloadFile.path,
      ]);
      expect(signResult.exitCode, 0, reason: '${signResult.stderr}');

      // 用 Dart 验证
      final packed = SfPackCodec.build(
        PackSource(character: buildCharacter()),
        privateKeyPem: privatePem,
      );
      final publicPem = packed.project.info!.authorSign!.publicKey;

      final signatureB64 = base64.encode(sigFile.readAsBytesSync());
      final verifyResult = _verify(payload, signatureB64, publicPem);
      expect(verifyResult, isTrue, reason: 'Dart 无法验证 OpenSSL 的签名');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('导出的公钥能被 OpenSSL 正确解析', () {
    if (!hasOpenssl()) {
      markTestSkipped('openssl 不可用，跳过');
      return;
    }

    final packed = SfPackCodec.build(
      PackSource(character: buildCharacter()),
      privateKeyPem: privatePem,
    );
    final pem = packed.project.info!.authorSign!.publicKey;

    final dir = Directory.systemTemp.createTempSync('sfpack_parse_');
    try {
      final pubFile = File('${dir.path}/pub.pem')..writeAsStringSync(pem);
      final result = Process.runSync(opensslPath, <String>[
        'rsa',
        '-pubin',
        '-in',
        pubFile.path,
        '-noout',
        '-text',
      ]);
      expect(result.exitCode, 0,
          reason: 'OpenSSL 无法解析公钥：${result.stderr}');
      expect(result.stdout.toString(), contains('Public-Key'));
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('导出的公钥与私钥匹配', () {
    if (!hasOpenssl()) {
      markTestSkipped('openssl 不可用，跳过');
      return;
    }

    final packed = SfPackCodec.build(
      PackSource(character: buildCharacter()),
      privateKeyPem: privatePem,
    );
    final embeddedPem = packed.project.info!.authorSign!.publicKey;

    final dir = Directory.systemTemp.createTempSync('sfpack_match_');
    try {
      // 从私钥导出公钥
      final privateFile = File('${dir.path}/private.pem')
        ..writeAsStringSync(privatePem);
      final derivedFile = File('${dir.path}/derived.pem');
      final result = Process.runSync(opensslPath, <String>[
        'rsa',
        '-in',
        privateFile.path,
        '-pubout',
        '-out',
        derivedFile.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');

      // 比较 DER 内容（忽略 PEM 格式差异）
      final embeddedDer = _pemToDerBytes(embeddedPem);
      final derivedDer = _pemToDerBytes(derivedFile.readAsStringSync());
      expect(embeddedDer, derivedDer,
          reason: '包内公钥与私钥不匹配');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}

/// 提取 PEM 的 DER 字节。
List<int> _pemToDerBytes(String pem) {
  final lines = pem.split(RegExp(r'\r?\n'));
  final buffer = StringBuffer();
  var inBody = false;
  for (final line in lines) {
    final t = line.trim();
    if (t.isEmpty) continue;
    if (t.startsWith('-----BEGIN')) {
      inBody = true;
      continue;
    }
    if (t.startsWith('-----END')) break;
    if (inBody) buffer.write(t);
  }
  return base64.decode(buffer.toString());
}

bool _verify(String payload, String signature, String publicKey) {
  return RsaSignature.verify(payload, signature, publicKey).ok;
}
