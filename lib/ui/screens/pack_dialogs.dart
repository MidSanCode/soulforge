import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/lgdf/lgdf_validator.dart';
import '../../core/models/character.dart';
import '../../state/app_state.dart';
import '../../state/pack_service.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';

/// 导出角色为 `.sfpack` 的对话框。
class ExportPackDialog extends StatefulWidget {
  const ExportPackDialog({
    super.key,
    required this.appState,
    required this.character,
  });

  final AppState appState;
  final CharacterCard character;

  @override
  State<ExportPackDialog> createState() => _ExportPackDialogState();
}

class _ExportPackDialogState extends State<ExportPackDialog> {
  final Set<String> _selectedWorlds = <String>{};
  bool _includePreset = true;
  bool _includeRegex = false;
  bool _includeQuickReplies = false;
  bool _sign = false;
  String _algorithm = 'RSA-SHA256';
  final TextEditingController _privateKey = TextEditingController();
  bool _busy = false;
  String? _error;
  PackResultPreview? _preview;

  AppState get app => widget.appState;

  @override
  void dispose() {
    _privateKey.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 780),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.inventory_2_outlined,
                      size: 18, color: SoulForgeTheme.ember),
                  const SizedBox(width: 10),
                  const Text('导出角色包',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: _busy ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        CharacterAvatar(
                          loader: () => app.characters.readAvatar(widget.character.id),
                          name: widget.character.name,
                          size: 52,
                          revision: app.avatarRevisionOf(widget.character.id),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(widget.character.name,
                                  style: const TextStyle(
                                      fontSize: 15, fontWeight: FontWeight.w600)),
                              Text(
                                '格式：.sfpack（LGDF character-pack v1）',
                                style: const TextStyle(
                                    fontSize: 11, color: SoulForgeTheme.ash),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    SectionHeader('打包内容'),
                    _checkRow(
                      title: '角色卡',
                      subtitle: 'spec/character.json（Character Card V2）',
                      value: true,
                      onChanged: null,
                    ),
                    _checkRow(
                      title: '头像',
                      subtitle: 'assets/images/avatar.png',
                      value: true,
                      onChanged: null,
                    ),
                    if (widget.character.characterBook != null &&
                        widget.character.characterBook!.entries.isNotEmpty)
                      _checkRow(
                        title: '内嵌世界书',
                        subtitle:
                            '${widget.character.characterBook!.name} · '
                            '${widget.character.characterBook!.entries.length} 条条目',
                        value: true,
                        onChanged: null,
                      ),
                    _checkRow(
                      title: '当前预设',
                      subtitle: app.activePreset.name,
                      value: _includePreset,
                      onChanged: (v) => setState(() => _includePreset = v),
                    ),
                    _checkRow(
                      title: '正则脚本',
                      subtitle: '${app.regexList.where((r) => !r.disabled).length} 条启用的规则',
                      value: _includeRegex,
                      onChanged: (v) => setState(() => _includeRegex = v),
                    ),
                    _checkRow(
                      title: '快捷回复',
                      subtitle: '${app.quickReplyList.length} 个按钮',
                      value: _includeQuickReplies,
                      onChanged: (v) => setState(() => _includeQuickReplies = v),
                    ),

                    if (app.worldList.isNotEmpty) ...<Widget>[
                      SectionHeader('附加世界书'),
                      Text(
                        '选择要一并打包的世界书。接收方导入后可在世界书库中管理。',
                        style: TextStyle(
                          fontSize: 11,
                          color: SoulForgeTheme.ash.withValues(alpha: 0.9),
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final book in app.worldList)
                        CheckboxListTile(
                          value: _selectedWorlds.contains(book.id),
                          title: Text(book.name, style: const TextStyle(fontSize: 13)),
                          subtitle: Text(
                            '${book.entries.length} 条条目',
                            style: const TextStyle(fontSize: 10),
                          ),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _selectedWorlds.add(book.id);
                            } else {
                              _selectedWorlds.remove(book.id);
                            }
                          }),
                        ),
                    ],

                    SectionHeader('作者签名'),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('使用 RSA 私钥签名', style: TextStyle(fontSize: 13)),
                      subtitle: const Text(
                        '签名可让接收方验证角色包来源与完整性',
                        style: TextStyle(fontSize: 11),
                      ),
                      value: _sign,
                      onChanged: (v) => setState(() => _sign = v),
                    ),
                    if (_sign) ...<Widget>[
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _algorithm,
                        decoration: const InputDecoration(labelText: '签名算法'),
                        items: const <DropdownMenuItem<String>>[
                          DropdownMenuItem(value: 'RSA-SHA256', child: Text('RSA-SHA256')),
                          DropdownMenuItem(value: 'RSA-SHA512', child: Text('RSA-SHA512')),
                        ],
                        onChanged: (v) => setState(() => _algorithm = v ?? 'RSA-SHA256'),
                      ),
                      const SizedBox(height: 12),
                      LabeledField(
                        label: 'RSA 私钥（PEM）',
                        hint: 'PKCS#1 或 PKCS#8',
                        description:
                            '粘贴 -----BEGIN RSA PRIVATE KEY----- 或 '
                            '-----BEGIN PRIVATE KEY----- 开头的内容。私钥不会被保存。',
                        child: TextField(
                          controller: _privateKey,
                          minLines: 4,
                          maxLines: 8,
                          style: const TextStyle(
                              fontFamily: 'Consolas', fontSize: 10, height: 1.4),
                          decoration: const InputDecoration(
                            hintText: '-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----',
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _loadKeyFromFile,
                        icon: const Icon(Icons.folder_open, size: 14),
                        label: const Text('从文件读取'),
                      ),
                    ],

                    if (_error != null) ...<Widget>[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: SoulForgeTheme.blood.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: SoulForgeTheme.blood.withValues(alpha: 0.4)),
                        ),
                        child: Text(_error!,
                            style: const TextStyle(fontSize: 12, height: 1.5)),
                      ),
                    ],

                    if (_preview != null) ...<Widget>[
                      const SizedBox(height: 12),
                      _PreviewCard(preview: _preview!),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: <Widget>[
                  TextButton(
                    onPressed: _busy ? null : _previewOnly,
                    child: const Text('预览'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _busy ? null : _export,
                    icon: _busy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.save_alt, size: 16),
                    label: Text(_busy ? '打包中…' : '导出 .sfpack'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _checkRow({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return CheckboxListTile(
      value: value,
      title: Text(title, style: const TextStyle(fontSize: 13)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 10)),
      dense: true,
      contentPadding: EdgeInsets.zero,
      onChanged: onChanged == null ? null : (v) => onChanged(v ?? false),
    );
  }

  Future<void> _loadKeyFromFile() async {
    final picked = await pickFileBytes(extensions: <String>['pem', 'key', 'txt']);
    if (picked == null) return;
    try {
      final content = utf8.decode(picked.bytes, allowMalformed: true);
      setState(() {
        _privateKey.text = content;
        _sign = true;
      });
    } catch (e) {
      setState(() => _error = '读取私钥失败：$e');
    }
  }

  Future<void> _previewOnly() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final service = PackService(app);
      final result = await service.exportCharacter(
        widget.character,
        worldIds: _selectedWorlds.toList(),
        includePreset: _includePreset,
        includeRegex: _includeRegex,
        includeQuickReplies: _includeQuickReplies,
        privateKeyPem: _sign ? _privateKey.text : null,
        signAlgorithm: _algorithm,
      );
      final report = LgdfValidator(appVersion: PackService.appVersion)
          .validate(result.project);
      setState(() {
        _preview = PackResultPreview(
          fileName: result.fileName,
          sizeBytes: result.bytes.length,
          digest: result.digest,
          report: report,
          fileCount: result.project.files.length,
          assetCount: result.project.assetPaths.length,
          worldCount: result.project.listUnder('spec/worlds').length,
        );
      });
    } catch (e) {
      setState(() => _error = '打包失败：$e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (_sign && _privateKey.text.trim().isEmpty) {
      setState(() => _error = '已启用签名但未提供私钥');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final service = PackService(app);
      final result = await service.exportCharacter(
        widget.character,
        worldIds: _selectedWorlds.toList(),
        includePreset: _includePreset,
        includeRegex: _includeRegex,
        includeQuickReplies: _includeQuickReplies,
        privateKeyPem: _sign ? _privateKey.text : null,
        signAlgorithm: _algorithm,
      );

      // 保存文件
      final path = await saveFileWithDialog(
        suggestedName: result.fileName,
        bytes: result.bytes,
      );

      if (!mounted) return;

      if (path == null) {
        setState(() => _busy = false);
        return;
      }

      // 写伴生校验文件（仅桌面端有真实路径时有效；Web 端跳过）
      try {
        await saveFileWithDialog(
          suggestedName: '${result.fileName}.sha256',
          bytes: utf8.encode(result.digest),
        );
      } catch (_) {}

      if (!mounted) return;
      Navigator.pop(context, path);
    } catch (e) {
      setState(() => _error = '导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// 导出预览数据。
class PackResultPreview {
  PackResultPreview({
    required this.fileName,
    required this.sizeBytes,
    required this.digest,
    required this.report,
    required this.fileCount,
    required this.assetCount,
    required this.worldCount,
  });

  final String fileName;
  final int sizeBytes;
  final String digest;
  final ValidationReport report;
  final int fileCount;
  final int assetCount;
  final int worldCount;
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.preview});

  final PackResultPreview preview;

  @override
  Widget build(BuildContext context) {
    final ok = !preview.report.hasFailure;
    final color = ok ? SoulForgeTheme.mint : SoulForgeTheme.blood;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                ok ? Icons.check_circle_outline : Icons.error_outline,
                size: 15,
                color: color,
              ),
              const SizedBox(width: 8),
              Text(
                preview.report.summary,
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600, color: color),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _kv('文件名', preview.fileName),
          _kv('大小', _formatBytes(preview.sizeBytes)),
          _kv('文件数', '${preview.fileCount} 个（资源 ${preview.assetCount}）'),
          if (preview.worldCount > 0) _kv('世界书', '${preview.worldCount} 本'),
          _kv('SHA-256', '${preview.digest.substring(0, 16)}…'),
          if (preview.report.hasFailure) ...<Widget>[
            const SizedBox(height: 8),
            for (final f in preview.report.failures.take(3))
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '· ${f.message}',
                  style: const TextStyle(fontSize: 11, color: SoulForgeTheme.blood),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 70,
            child: Text(k,
                style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash)),
          ),
          Expanded(
            child: Text(v, style: const TextStyle(fontSize: 11)),
          ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

/// 导入 `.sfpack` 的对话框。
class ImportPackDialog extends StatefulWidget {
  const ImportPackDialog({super.key, required this.appState, this.initialPath});

  final AppState appState;
  final String? initialPath;

  @override
  State<ImportPackDialog> createState() => _ImportPackDialogState();
}

class _ImportPackDialogState extends State<ImportPackDialog> {
  ImportConflictPolicy _policy = ImportConflictPolicy.rename;
  bool _strictSignature = false;
  bool _busy = false;
  String? _error;
  PackImportOutcome? _outcome;
  ValidationReport? _report;

  /// 选中的文件。Web 端没有真实路径，所以内容存字节，
  /// 路径只在桌面端从 [ImportPackDialog.initialPath] 传进来时才有。
  String? _selectedPath;
  Uint8List? _bytes;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    if (widget.initialPath != null) {
      _selectedPath = widget.initialPath;
      WidgetsBinding.instance.addPostFrameCallback((_) => _validate());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.unarchive_outlined,
                      size: 18, color: SoulForgeTheme.ember),
                  const SizedBox(width: 10),
                  const Text('导入角色包',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: _busy ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // 文件选择
                    InkWell(
                      onTap: _busy ? null : _pickFile,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: SoulForgeTheme.coalLighter,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF323A4C)),
                        ),
                        child: Row(
                          children: <Widget>[
                            const Icon(Icons.upload_file,
                                size: 20, color: SoulForgeTheme.ember),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _selectedPath == null
                                    ? '点击选择 .sfpack 文件'
                                    : _selectedPath!.split(RegExp(r'[\\/]')).last,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: _selectedPath == null
                                      ? SoulForgeTheme.ash
                                      : null,
                                ),
                              ),
                            ),
                            const Icon(Icons.chevron_right,
                                size: 18, color: SoulForgeTheme.ash),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),
                    SectionHeader('冲突处理'),
                    DropdownButtonFormField<ImportConflictPolicy>(
                      isExpanded: true,
                      initialValue: _policy,
                      decoration: const InputDecoration(
                        labelText: '角色 id 已存在时',
                      ),
                      items: const <DropdownMenuItem<ImportConflictPolicy>>[
                        DropdownMenuItem(
                          value: ImportConflictPolicy.rename,
                          child: Text('创建为新角色（推荐）'),
                        ),
                        DropdownMenuItem(
                          value: ImportConflictPolicy.skip,
                          child: Text('跳过不导入'),
                        ),
                        DropdownMenuItem(
                          value: ImportConflictPolicy.overwrite,
                          child: Text('覆盖已有角色'),
                        ),
                      ],
                      onChanged: (v) =>
                          setState(() => _policy = v ?? ImportConflictPolicy.rename),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('要求有效签名', style: TextStyle(fontSize: 13)),
                      subtitle: const Text(
                        '开启后，未签名或签名无效的包会被拒绝',
                        style: TextStyle(fontSize: 11),
                      ),
                      value: _strictSignature,
                      onChanged: (v) => setState(() => _strictSignature = v),
                    ),

                    if (_error != null) ...<Widget>[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: SoulForgeTheme.blood.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: SoulForgeTheme.blood.withValues(alpha: 0.4)),
                        ),
                        child: Text(_error!,
                            style: const TextStyle(fontSize: 12, height: 1.5)),
                      ),
                    ],

                    if (_outcome != null && _outcome!.ok) ...<Widget>[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: SoulForgeTheme.mint.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: SoulForgeTheme.mint.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          children: <Widget>[
                            const Icon(Icons.check_circle_outline,
                                size: 15, color: SoulForgeTheme.mint),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(_outcome!.message,
                                  style: const TextStyle(fontSize: 12, height: 1.5)),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (_report != null) ...<Widget>[
                      const SizedBox(height: 16),
                      SectionHeader('校验结果'),
                      _CheckList(report: _report!),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: <Widget>[
                  TextButton(
                    onPressed: _busy || _selectedPath == null ? null : _validate,
                    child: const Text('仅校验'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: const Text('关闭'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _busy || _selectedPath == null ? null : _import,
                    icon: _busy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.download, size: 16),
                    label: Text(_busy ? '导入中…' : '导入'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickFile() async {
    final picked = await pickFileBytes(extensions: <String>['sfpack']);
    if (picked == null) {
      final reason = lastFilePickerError;
      if (reason != null && mounted) {
        setState(() => _error = '选择文件失败：$reason');
      }
      return;
    }
    setState(() {
      _bytes = picked.bytes;
      _selectedPath = picked.name;
      _report = null;
      _outcome = null;
      _error = null;
    });
    await _validate();
  }

  Future<void> _validate() async {
    final bytes = _bytes;
    final path = _selectedPath;
    if (bytes == null && path == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _outcome = null;
    });
    try {
      final report = bytes != null
          ? PackService(app).validateBytes(bytes)
          : await PackService(app).validateFile(path!);
      if (report == null) {
        setState(() => _error = '无法解析该文件，可能不是有效的 .sfpack');
      } else {
        setState(() => _report = report);
      }
    } catch (e) {
      setState(() => _error = '校验失败：$e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final bytes = _bytes;
    final path = _selectedPath;
    if (bytes == null && path == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final outcome = bytes != null
          ? await PackService(app).importFromBytes(
              bytes,
              onConflict: _policy,
              verifySignatureStrict: _strictSignature,
            )
          : await PackService(app).importFromFile(
              path!,
              onConflict: _policy,
              verifySignatureStrict: _strictSignature,
            );
      setState(() {
        _outcome = outcome;
        _report = outcome.report ?? _report;
        if (!outcome.ok) _error = outcome.message;
      });
    } catch (e) {
      setState(() => _error = '导入失败：$e');
    } finally {
      setState(() => _busy = false);
    }
  }
}

/// 校验结果列表。
class _CheckList extends StatelessWidget {
  const _CheckList({required this.report});

  final ValidationReport report;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        for (final item in report.items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 22,
                  child: Text(
                    '${item.step}',
                    style: const TextStyle(
                        fontSize: 10,
                        fontFamily: 'Consolas',
                        color: SoulForgeTheme.ash),
                  ),
                ),
                Icon(_iconFor(item.level), size: 13, color: _colorFor(item.level)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        item.title,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                      if (item.message.isNotEmpty)
                        Text(
                          item.message,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.4,
                            color: _colorFor(item.level),
                          ),
                        ),
                      if (item.detail != null && item.detail!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            item.detail!,
                            style: const TextStyle(
                              fontSize: 10,
                              fontFamily: 'Consolas',
                              color: SoulForgeTheme.ash,
                              height: 1.4,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  IconData _iconFor(CheckLevel level) => switch (level) {
        CheckLevel.pass => Icons.check_circle,
        CheckLevel.warn => Icons.warning_amber,
        CheckLevel.fail => Icons.cancel,
      };

  Color _colorFor(CheckLevel level) => switch (level) {
        CheckLevel.pass => SoulForgeTheme.mint,
        CheckLevel.warn => SoulForgeTheme.ember,
        CheckLevel.fail => SoulForgeTheme.blood,
      };
}
