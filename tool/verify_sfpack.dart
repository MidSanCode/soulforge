import 'dart:convert';
import 'dart:io';

import 'package:soulforge/core/lgdf/lgdf.dart';
import 'package:soulforge/core/lgdf/lgdf_project.dart';
import 'package:soulforge/core/lgdf/rsa_signature.dart';

/// 诊断：输出签名对象的确切字节，并本地验签。
///
/// 用法：`dart run tool/verify_sfpack.dart <包路径>`
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('用法: dart run tool/verify_sfpack.dart <包路径>');
    exitCode = 2;
    return;
  }

  final bytes = File(args.first).readAsBytesSync();
  final project = LgdfProject.fromZipBytes(bytes);
  final info = project.info;
  if (info == null) {
    stderr.writeln('缺少 info.json');
    exitCode = 1;
    return;
  }
  final registry = project.registry;
  if (registry == null) {
    stderr.writeln('缺少 registry.json');
    exitCode = 1;
    return;
  }

  final payload = Lgdf.canonicalJson(info.signingPayload(registry.registeredFiles));
  stdout.writeln('=== 签名对象（规范化 JSON） ===');
  stdout.writeln(payload);
  stdout.writeln('');
  stdout.writeln('字节长度: ${utf8.encode(payload).length}');

  // 写文件供 OpenSSL 使用
  final outFile = File('${args.first}.payload.json');
  outFile.writeAsStringSync(payload);
  stdout.writeln('已写出: ${outFile.path}');

  final sign = info.authorSign;
  if (sign == null) {
    stdout.writeln('\n未签名');
    return;
  }

  stdout.writeln('');
  stdout.writeln('=== 签名信息 ===');
  stdout.writeln('算法: ${sign.algorithm}');
  stdout.writeln('签名 Base64 长度: ${sign.signature.length}');

  // 写公钥与签名供 OpenSSL 使用
  File('${args.first}.pub.pem').writeAsStringSync(sign.publicKey);
  File('${args.first}.sig.bin').writeAsBytesSync(base64.decode(sign.signature));
  stdout.writeln('公钥: ${args.first}.pub.pem');
  stdout.writeln('签名: ${args.first}.sig.bin');

  stdout.writeln('');
  stdout.writeln('=== Dart 本地验签 ===');
  final result = RsaSignature.verify(payload, sign.signature, sign.publicKey,
      algorithm: sign.algorithm);
  stdout.writeln(result.toString());
  if (!result.ok) exitCode = 1;
}
