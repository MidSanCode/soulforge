import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soulforge/core/lgdf/rsa_signature.dart';

/// RSA 实现的交叉验证测试。
///
/// `test/fixtures/` 下的密钥与签名由 OpenSSL 3.5.9 生成：
/// ```bash
/// openssl genrsa -out private.pem 2048
/// openssl rsa -in private.pem -pubout -out public.pem
/// openssl dgst -sha256 -sign private.pem -out sig.bin payload.json
/// ```
/// 这样能证明我们的 DER/PKCS#1 实现与标准工具互通。
void main() {
  late String privatePem;
  late String publicPem;
  late String signatureB64;
  late String payload;

  setUpAll(() {
    privatePem = File('test/fixtures/private.pem').readAsStringSync();
    publicPem = File('test/fixtures/public.pem').readAsStringSync();
    signatureB64 = File('test/fixtures/sig.b64').readAsStringSync().trim();
    payload = File('test/fixtures/payload.json').readAsStringSync();
  });

  group('RSA 交叉验证', () {
    test('验证 OpenSSL 生成的签名', () {
      final result = RsaSignature.verify(payload, signatureB64, publicPem);
      expect(result.ok, isTrue, reason: result.toString());
    });

    test('篡改消息后验签失败', () {
      final tampered = payload.replaceFirst('lyra', 'lyra2');
      final result = RsaSignature.verify(tampered, signatureB64, publicPem);
      expect(result.ok, isFalse);
      expect(result.status, RsaVerifyStatus.invalidSignature);
    });

    test('篡改签名后验签失败', () {
      final bytes = base64.decode(signatureB64);
      bytes[10] = bytes[10] ^ 0xFF;
      final tampered = base64.encode(bytes);
      final result = RsaSignature.verify(payload, tampered, publicPem);
      expect(result.ok, isFalse);
    });

    test('Dart 签名能被自己验证', () {
      final signature = RsaSignature.sign(payload, privatePem);
      final result = RsaSignature.verify(payload, signature, publicPem);
      expect(result.ok, isTrue, reason: result.toString());
    });

    test('Dart 签名与 OpenSSL 签名可互验（同一密钥）', () {
      // Dart 签的，用 OpenSSL 给的公钥验
      final dartSig = RsaSignature.sign(payload, privatePem);
      expect(RsaSignature.verify(payload, dartSig, publicPem).ok, isTrue);

      // OpenSSL 签的，用 Dart 验
      expect(RsaSignature.verify(payload, signatureB64, publicPem).ok, isTrue);
    });

    test('从私钥推导出的公钥可用于验签', () {
      final derived = RsaSignature.derivePublicKeyPem(privatePem);
      final result = RsaSignature.verify(payload, signatureB64, derived);
      expect(result.ok, isTrue, reason: result.toString());
    });

    test('错误公钥返回 invalidKey 而不是崩溃', () {
      final result = RsaSignature.verify(payload, signatureB64, 'not a key');
      expect(result.ok, isFalse);
      expect(result.status, RsaVerifyStatus.invalidKey);
    });

    test('非法 Base64 签名返回 invalidSignature', () {
      final result = RsaSignature.verify(payload, '!!!not-base64!!!', publicPem);
      expect(result.ok, isFalse);
      expect(result.status, RsaVerifyStatus.invalidSignature);
    });

    test('长度不符的签名被拒绝', () {
      final short = base64.encode(List<int>.filled(100, 0));
      final result = RsaSignature.verify(payload, short, publicPem);
      expect(result.ok, isFalse);
      expect(result.status, RsaVerifyStatus.invalidSignature);
    });

    test('不支持的算法抛异常', () {
      expect(
        () => RsaSignature.sign(payload, privatePem, algorithm: 'RSA-MD5'),
        throwsArgumentError,
      );
    });

    test('空消息也能正确签名验签', () {
      final sig = RsaSignature.sign('', privatePem);
      expect(RsaSignature.verify('', sig, publicPem).ok, isTrue);
    });

    test('UTF-8 中文消息正确签名验签', () {
      const msg = '{"name":"莱拉","description":"灰烬港的引航员"}';
      final sig = RsaSignature.sign(msg, privatePem);
      expect(RsaSignature.verify(msg, sig, publicPem).ok, isTrue);
    });
  });
}
