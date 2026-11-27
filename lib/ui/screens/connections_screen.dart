import 'package:flutter/material.dart';

import '../../core/api/llm_client.dart';
import '../../core/models/settings.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// API 连接管理。
class ConnectionsScreen extends StatefulWidget {
  const ConnectionsScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends State<ConnectionsScreen> {
  AppState get app => widget.appState;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('API 连接'),
        actions: <Widget>[
          IconButton(
            tooltip: '新建连接',
            icon: const Icon(Icons.add),
            onPressed: () => _editConnection(null),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: app.connectionList.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final conn = app.connectionList[i];
          final isActive = app.settings.activeConnectionId == conn.id;
          return Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: (isActive ? SoulForgeTheme.mint : SoulForgeTheme.ash)
                          .withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      _iconFor(conn.backend),
                      size: 19,
                      color: isActive ? SoulForgeTheme.mint : SoulForgeTheme.ash,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(conn.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 14, fontWeight: FontWeight.w600)),
                            ),
                            if (isActive) ...<Widget>[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: SoulForgeTheme.mint.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text('使用中',
                                    style: TextStyle(
                                        fontSize: 9, color: SoulForgeTheme.mint)),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${conn.backend.label} · ${conn.model}',
                          style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
                        ),
                        Text(
                          conn.effectiveBaseUrl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10, color: Color(0xFF5A6275)),
                        ),
                      ],
                    ),
                  ),
                  RowActions(
                    actions: <RowAction>[
                      if (!isActive)
                        RowAction(
                          icon: Icons.check_circle_outline,
                          label: '设为当前',
                          onPressed: () async {
                            app.settings.activeConnectionId = conn.id;
                            await app.saveSettings();
                            setState(() {});
                          },
                        ),
                      RowAction(
                        icon: Icons.edit_outlined,
                        label: '编辑',
                        onPressed: () => _editConnection(conn),
                      ),
                      RowAction(
                        icon: Icons.delete_outline,
                        label: '删除',
                        destructive: true,
                        onPressed: () async {
                          if (app.connectionList.length <= 1) {
                            showSnack(context, '至少保留一个连接', error: true);
                            return;
                          }
                          final ok = await confirmDialog(context,
                              title: '删除连接',
                              message: '确定删除「${conn.name}」吗？',
                              confirmLabel: '删除',
                              destructive: true);
                          if (!ok) return;
                          await app.deleteConnection(conn.id);
                          setState(() {});
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  IconData _iconFor(ApiBackend b) {
    switch (b) {
      case ApiBackend.claude:
        return Icons.auto_awesome;
      case ApiBackend.gemini:
        return Icons.diamond_outlined;
      case ApiBackend.ollama:
        return Icons.computer;
      case ApiBackend.kobold:
        return Icons.local_fire_department_outlined;
      default:
        return Icons.cloud_outlined;
    }
  }

  Future<void> _editConnection(ConnectionProfile? existing) async {
    final profile = existing ??
        ConnectionProfile(
          id: 'conn_${DateTime.now().microsecondsSinceEpoch}',
          name: '新连接',
        );
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectionEditScreen(appState: app, profile: profile, isNew: existing == null),
      ),
    );
    if (mounted) setState(() {});
  }
}

/// 连接编辑页。
class ConnectionEditScreen extends StatefulWidget {
  const ConnectionEditScreen({
    super.key,
    required this.appState,
    required this.profile,
    this.isNew = false,
  });

  final AppState appState;
  final ConnectionProfile profile;
  final bool isNew;

  @override
  State<ConnectionEditScreen> createState() => _ConnectionEditScreenState();
}

class _ConnectionEditScreenState extends State<ConnectionEditScreen> {
  late ConnectionProfile _profile = widget.profile;
  late final TextEditingController _name = TextEditingController(text: _profile.name);
  late final TextEditingController _baseUrl = TextEditingController(text: _profile.baseUrl);
  late final TextEditingController _model = TextEditingController(text: _profile.model);
  late final TextEditingController _apiKey = TextEditingController(text: _profile.apiKey);

  bool _testing = false;
  String? _testResult;
  bool _testOk = false;
  List<String> _models = <String>[];
  bool _loadingModels = false;

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? '新建连接' : '编辑连接'),
        actions: <Widget>[
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined, size: 16),
            label: const Text('保存'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        children: <Widget>[
          LabeledField(
            label: '名称',
            child: TextField(controller: _name),
          ),
          LabeledField(
            label: '后端类型',
            description: _backendHint(_profile.backend),
            child: DropdownButtonFormField<ApiBackend>(
   isExpanded: true,
              initialValue: _profile.backend,
              items: ApiBackend.values
                  .map((b) => DropdownMenuItem<ApiBackend>(
                        value: b,
                        child: Text(b.label),
                      ))
                  .toList(),
              onChanged: (b) {
                if (b == null) return;
                setState(() {
                  _profile = _profile.copyWith(
                    backend: b,
                    baseUrl: b.defaultBaseUrl,
                    model: b.defaultModel,
                  );
                  _baseUrl.text = b.defaultBaseUrl;
                  _model.text = b.defaultModel;
                  _testResult = null;
                });
              },
            ),
          ),
          LabeledField(
            label: 'Base URL',
            hint: _profile.backend.defaultBaseUrl,
            child: TextField(
              controller: _baseUrl,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
              decoration: const InputDecoration(hintText: 'https://api.openai.com/v1'),
            ),
          ),
          LabeledField(
            label: '模型',
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _model,
                    style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: '从服务端拉取模型列表',
                  onPressed: _loadingModels ? null : _fetchModels,
                  icon: _loadingModels
                      ? const SizedBox(
                          width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh, size: 18),
                ),
              ],
            ),
          ),
          if (_models.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _models
                    .take(40)
                    .map((m) => ActionChip(
                          label: Text(m, style: const TextStyle(fontSize: 10)),
                          onPressed: () {
                            _model.text = m;
                            setState(() => _profile = _profile.copyWith(model: m));
                          },
                        ))
                    .toList(),
              ),
            ),
          if (_profile.backend.needsApiKey)
            LabeledField(
              label: 'API Key',
              description: '仅保存在本地 settings.json，不会上传。',
              child: TextField(
                controller: _apiKey,
                obscureText: true,
                style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
                decoration: const InputDecoration(hintText: 'sk-...'),
              ),
            ),
          Row(
            children: <Widget>[
              Expanded(
                child: LabeledField(
                  label: '上下文窗口',
                  hint: 'tokens',
                  child: TextFormField(
                    initialValue: _profile.maxContextTokens.toString(),
                    keyboardType: TextInputType.number,
                    onChanged: (v) => _profile.maxContextTokens = int.tryParse(v) ?? 8192,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: LabeledField(
                  label: '回复上限',
                  hint: 'tokens',
                  child: TextFormField(
                    initialValue: _profile.maxResponseTokens.toString(),
                    keyboardType: TextInputType.number,
                    onChanged: (v) => _profile.maxResponseTokens = int.tryParse(v) ?? 512,
                  ),
                ),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('启用流式输出', style: TextStyle(fontSize: 13)),
            value: _profile.streaming,
            onChanged: (v) => setState(() => _profile = _profile.copyWith(streaming: v)),
          ),

          SectionHeader('连接测试'),
          Row(
            children: <Widget>[
              ElevatedButton.icon(
                onPressed: _testing ? null : _test,
                icon: _testing
                    ? const SizedBox(
                        width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_tethering, size: 16),
                label: Text(_testing ? '测试中…' : '测试连接'),
              ),
            ],
          ),
          if (_testResult != null) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (_testOk ? SoulForgeTheme.mint : SoulForgeTheme.blood)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: (_testOk ? SoulForgeTheme.mint : SoulForgeTheme.blood)
                      .withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    _testOk ? Icons.check_circle_outline : Icons.error_outline,
                    size: 16,
                    color: _testOk ? SoulForgeTheme.mint : SoulForgeTheme.blood,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SelectableText(
                      _testResult!,
                      style: const TextStyle(fontSize: 12, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _backendHint(ApiBackend b) {
    switch (b) {
      case ApiBackend.openai:
        return '适用于 OpenAI、DeepSeek、Moonshot、OpenRouter、Groq、LM Studio、vLLM 等所有 /chat/completions 接口。';
      case ApiBackend.claude:
        return 'Anthropic 官方 Messages API。system 会自动单独传递。';
      case ApiBackend.gemini:
        return 'Google Gemini API，安全过滤会自动放开以适配角色扮演。';
      case ApiBackend.ollama:
        return '本地 Ollama 服务，默认 http://localhost:11434。';
      case ApiBackend.kobold:
        return 'KoboldCpp 的 /api/v1/generate 接口，使用单字符串 prompt。';
      case ApiBackend.textgen:
        return 'Text Generation WebUI 的 OpenAI 兼容接口。';
      case ApiBackend.custom:
        return '自定义 OpenAI 兼容端点。';
    }
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final profile = _buildProfile();
      final client = LlmClient();
      final result = await client.testConnection(profile);
      client.dispose();
      setState(() {
        _testOk = true;
        _testResult = '连接成功！\n模型返回：${result.isEmpty ? "(空)" : result}';
      });
    } catch (e) {
      setState(() {
        _testOk = false;
        _testResult = '连接失败：\n$e';
      });
    } finally {
      setState(() => _testing = false);
    }
  }

  Future<void> _fetchModels() async {
    setState(() => _loadingModels = true);
    try {
      final client = LlmClient();
      final models = await client.listModels(_buildProfile());
      client.dispose();
      setState(() {
        _models = models;
        if (models.isEmpty) {
          _testResult = '服务端未返回模型列表，请手动填写模型名。';
          _testOk = false;
        }
      });
    } catch (e) {
      setState(() {
        _testResult = '拉取模型失败：$e';
        _testOk = false;
      });
    } finally {
      setState(() => _loadingModels = false);
    }
  }

  ConnectionProfile _buildProfile() {
    return _profile.copyWith(
      name: _name.text.trim().isEmpty ? 'Connection' : _name.text.trim(),
      baseUrl: _baseUrl.text.trim(),
      model: _model.text.trim(),
      apiKey: _apiKey.text.trim(),
    );
  }

  Future<void> _save() async {
    if (_model.text.trim().isEmpty) {
      showSnack(context, '模型名不能为空', error: true);
      return;
    }
    await widget.appState.saveConnection(_buildProfile());
    if (!mounted) return;
    showSnack(context, '已保存');
    Navigator.pop(context);
  }
}
