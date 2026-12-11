import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 文档抽取结果。
class DocumentExtraction {
  const DocumentExtraction.ok(this.text, {this.truncated = false})
      : error = '';

  const DocumentExtraction.failure(this.error)
      : text = '',
        truncated = false;

  final String text;
  final String error;
  final bool truncated;

  bool get ok => error.isEmpty;
}

/// 把用户选中的文件抽成纯文本。
///
/// 只做「模型能读懂的最小转换」，不做排版还原：
/// - 文本类（txt/md/json/csv/代码…）直接按 UTF-8 解码
/// - docx 解开压缩包读 `word/document.xml`，按段落切行
/// - pdf 暂不支持（需要完整解析器，塞进来只会得到一个乱码字符串）
class DocumentExtractor {
  const DocumentExtractor._();

  /// 单个文档最多交给模型多少字。
  ///
  /// 一篇万字文档就能把上下文吃光，而附件大多数时候只是「给模型看一眼」。
  /// 超出的部分截断，并在气泡上标明「已截断」。
  static const int maxChars = 8000;

  static const List<String> textExtensions = <String>[
    'txt', 'md', 'markdown', 'text', 'log', 'json', 'jsonl', 'yaml', 'yml',
    'toml', 'ini', 'cfg', 'conf', 'csv', 'tsv', 'xml', 'html', 'htm', 'css',
    'scss', 'js', 'mjs', 'ts', 'jsx', 'tsx', 'dart', 'py', 'java', 'kt',
    'swift', 'c', 'h', 'cpp', 'hpp', 'cs', 'go', 'rs', 'rb', 'php', 'lua',
    'sh', 'bash', 'zsh', 'ps1', 'bat', 'sql', 'r', 'm',
  ];

  /// 可以尝试抽取的扩展名（含 docx / pdf，后两者有专门处理）。
  static const List<String> supportedExtensions = <String>[
    ...textExtensions, 'docx', 'pdf',
  ];

  static String extensionOf(String fileName) {
    final idx = fileName.lastIndexOf('.');
    if (idx < 0 || idx == fileName.length - 1) return '';
    return fileName.substring(idx + 1).toLowerCase();
  }

  static bool isSupported(String fileName) =>
      supportedExtensions.contains(extensionOf(fileName));

  static Future<DocumentExtraction> extract(String fileName, Uint8List bytes) async {
    if (bytes.isEmpty) return const DocumentExtraction.failure('文件是空的');

    final ext = extensionOf(fileName);
    switch (ext) {
      case 'docx':
        return _extractDocx(bytes);
      case 'pdf':
        return const DocumentExtraction.failure(
          '暂不支持 PDF：需要完整的 PDF 解析器。可以先把内容另存为 txt 或 docx 再发',
        );
      default:
        if (textExtensions.contains(ext)) return _extractPlainText(bytes, ext);
        return DocumentExtraction.failure(
          '不认识 .$ext 这种文件。支持文本类文件（txt/md/json/csv/代码）和 docx',
        );
    }
  }

  // ---------- 纯文本 ----------

  static DocumentExtraction _extractPlainText(Uint8List bytes, String ext) {
    String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      // 不是 UTF-8。中文用户手上最多的是 GBK，但解码 GBK 需要码表，
      // 这里不做（做错比不做更糟）：给出可操作的提示。
      final relaxed = utf8.decode(bytes, allowMalformed: true);
      final bad = _replacementRatio(relaxed);
      if (bad > 0.02) {
        return const DocumentExtraction.failure(
          '文件不是 UTF-8 编码（可能是 GBK/ANSI），请另存为 UTF-8 再发',
        );
      }
      text = relaxed;
    }

    if (ext == 'html' || ext == 'htm') text = _stripHtml(text);
    return _finish(text);
  }

  static double _replacementRatio(String text) {
    if (text.isEmpty) return 0;
    var bad = 0;
    for (final rune in text.runes) {
      if (rune == 0xFFFD) bad++;
    }
    return bad / text.length;
  }

  // ---------- docx ----------

  static DocumentExtraction _extractDocx(Uint8List bytes) {
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: false);
    } catch (_) {
      return const DocumentExtraction.failure('这个 docx 解不开，文件可能损坏了');
    }

    final entry = archive.files.firstWhere(
      (f) => f.name == 'word/document.xml',
      orElse: () => ArchiveFile('', 0, const <int>[]),
    );
    if (entry.name.isEmpty) {
      return const DocumentExtraction.failure('docx 里找不到正文（word/document.xml）');
    }

    String xml;
    try {
      xml = utf8.decode(entry.content as List<int>, allowMalformed: true);
    } catch (_) {
      // 压缩包头部声明的长度和实际数据对不上时，archive 会在这里抛异常。
      // 手工改过 / 传输损坏的 docx 很常见，不能让它把整个发送流程炸掉。
      return const DocumentExtraction.failure('docx 正文解压失败，文件可能损坏了');
    }
    return _finish(_docxXmlToText(xml));
  }

  /// 从 `word/document.xml` 里抠文字。
  ///
  /// 只需要处理四种标签：段落（换行）、制表、换行、文本节点。
  /// 用正则而不是 XML 解析器：docx 的正文 XML 结构极稳定，
  /// 而引一个解析器只为了取文字并不划算。
  static String _docxXmlToText(String xml) {
    var out = xml;

    // 段落 / 换行 / 制表 先换成占位符，免得被后面的去标签一起干掉
    out = out.replaceAll(RegExp(r'<w:tab[^>]*/>'), '\t');
    out = out.replaceAll(RegExp(r'<w:br[^>]*/>'), '\n');
    out = out.replaceAll(RegExp(r'</w:p>'), '\n');
    // 只保留 <w:t> 里的文本，其余标签全部去掉
    out = out.replaceAll(RegExp(r'<[^>]+>'), '');
    out = _decodeEntities(out);
    // 压掉连续空行（Word 里空段落很多，留着会白吃 token）
    out = out.replaceAll(RegExp(r'[ \t]+\n'), '\n');
    out = out.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim();
  }

  // ---------- HTML ----------

  static String _stripHtml(String html) {
    var out = html;
    out = out.replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '');
    out = out.replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '');
    out = out.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    out = out.replaceAll(RegExp(r'</(p|div|li|tr|h[1-6])>', caseSensitive: false), '\n');
    out = out.replaceAll(RegExp(r'<[^>]+>'), '');
    out = _decodeEntities(out);
    out = out.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim();
  }

  static String _decodeEntities(String text) {
    return text
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
  }

  // ---------- 收尾 ----------

  static DocumentExtraction _finish(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return const DocumentExtraction.failure('这个文件里没有可读的文字');
    if (text.length <= maxChars) return DocumentExtraction.ok(text);
    return DocumentExtraction.ok(
      '${text.substring(0, maxChars)}\n\n…（后 ${text.length - maxChars} 字已省略）',
      truncated: true,
    );
  }
}
