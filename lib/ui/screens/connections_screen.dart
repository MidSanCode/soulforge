import 'package:flutter/material.dart';

import '../../core/api/channel_http.dart';
import '../../core/api/llm_client.dart';
import '../../core/api/proxy_config.dart';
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
                        // 高级设置开了东西就在列表上标一下，否则「为什么连不上」
                        // 要逐个点进去才知道配了代理。
                        if (conn.httpProxy.trim().isNotEmpty || conn.skipSslVerify)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: <Widget>[
                                if (conn.httpProxy.trim().isNotEmpty)
                                  _MiniTag(
                                    '代理 ${parseProxyAddress(conn.httpProxy)?.authority ?? conn.httpProxy.trim()}',
                                  ),
                                if (conn.skipSslVerify) const _MiniTag('不校验证书'),
                              ],
                            ),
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
  late final TextEditingController _headers =
      TextEditingController(text: formatHeaderLines(_profile.extraHeaders));
  late final TextEditingController _proxy = TextEditingController(text: _profile.proxyUrl);
  late final TextEditingController _httpProxy =
      TextEditingController(text: _profile.httpProxy);
  late final TextEditingController _timeout =
      TextEditingController(text: _profile.requestTimeoutSeconds.toString());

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
    _headers.dispose();
    _proxy.dispose();
    _httpProxy.dispose();
    _timeout.dispose();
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
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('支持图片输入', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              '标记这个连接背后的模型能看图（gpt-4o / claude / gemini 等）。'
              '关掉也照发，只是聊天页会提醒你模型可能不认图',
              style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
            ),
            value: _profile.supportsVision,
            onChanged: (v) =>
                setState(() => _profile = _profile.copyWith(supportsVision: v)),
          ),

          // 高级项默认收起：绝大多数人只填 Base URL / Key / 模型，
          // 展开着一屏放不下，反而把「测试连接」挤到看不见。
          ExpansionTile(
            initiallyExpanded: _hasAdvancedConfig,
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            title: const Text(
              '高级设置',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: SoulForgeTheme.ember,
              ),
            ),
            subtitle: Text(
              _advancedSummary(),
              style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
            ),
            children: <Widget>[
              const SizedBox(height: 4),
              _advancedSection(),
            ],
          ),
          const SizedBox(height: 8),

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

  /// 有没有改过高级项（决定展开还是收起）。
  bool get _hasAdvancedConfig =>
      _profile.httpProxy.trim().isNotEmpty ||
      _profile.skipSslVerify ||
      _profile.proxyUrl.trim().isNotEmpty ||
      _profile.extraHeaders.isNotEmpty ||
      _profile.requestTimeoutSeconds != 180;

  /// 收起状态下也能一眼看到开了什么，不用点进去翻。
  String _advancedSummary() {
    final bits = <String>[];
    final proxy = _httpProxy.text.trim();
    if (proxy.isNotEmpty) {
      bits.add('代理 ${parseProxyAddress(proxy)?.authority ?? proxy}');
    }
    if (_profile.skipSslVerify) bits.add('不校验证书');
    if (_headers.text.trim().isNotEmpty) bits.add('自定义请求头');
    if (_profile.proxyUrl.trim().isNotEmpty) bits.add('跨域代理');
    if (_profile.requestTimeoutSeconds != 180) {
      bits.add('超时 ${_profile.requestTimeoutSeconds}s');
    }
    return bits.isEmpty ? '默认：直连、校验证书、超时 180s' : bits.join(' · ');
  }

  /// 代理地址写得不对时给一句人话，没填或没问题返回 null。
  String? get _proxyIssue {
    final text = _httpProxy.text.trim();
    if (text.isEmpty) return null;
    final parsed = parseProxyAddress(text);
    if (parsed == null) return '这个地址解析不出来，写成 `127.0.0.1:7890` 这样。';
    if (parsed.isSocks) {
      return '桌面端暂不支持 SOCKS（${parsed.scheme}），换成同一个客户端提供的 HTTP 端口。';
    }
    return null;
  }

  Widget _advancedSection() {
    final issue = _proxyIssue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (channelHttpSupportsAdvanced) ...<Widget>[
          LabeledField(
            label: 'HTTP 代理',
            description: '走真实代理（不是改写 URL）。HTTPS 目标会自动用 CONNECT 隧道。'
                '格式 `host:port`，需要认证就写 `user:pass@host:port`。留空直连。',
            child: TextField(
              controller: _httpProxy,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
              decoration: const InputDecoration(
                hintText: '127.0.0.1:7890',
                hintStyle: TextStyle(fontFamily: 'Consolas', fontSize: 12),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                _ProxyChip(
                  label: 'Clash :7890',
                  onTap: () => setState(() => _httpProxy.text = '127.0.0.1:7890'),
                ),
                _ProxyChip(
                  label: 'v2rayN :10809',
                  onTap: () => setState(() => _httpProxy.text = '127.0.0.1:10809'),
                ),
                _ProxyChip(
                  label: '清空（直连）',
                  onTap: () => setState(() => _httpProxy.text = ''),
                ),
              ],
            ),
          ),
          if (issue != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                issue,
                style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ember, height: 1.4),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('不校验 SSL 证书', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              '自签证书、或会做中间人解密的公司代理才需要打开。'
              '打开后这条渠道的流量不再能防中间人，确认你信任当前网络再开。',
              style: TextStyle(fontSize: 11, color: SoulForgeTheme.ash, height: 1.5),
            ),
            value: _profile.skipSslVerify,
            onChanged: (v) =>
                setState(() => _profile = _profile.copyWith(skipSslVerify: v)),
          ),
        ] else
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              '网页版用不了 HTTP 代理，证书校验也绕不过（都归浏览器管）。'
              '跨域请用下面的「跨域代理」，或者到桌面端运行。',
              style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash, height: 1.5),
            ),
          ),
        LabeledField(
          label: '请求超时',
          hint: '秒',
          description: '流式输出按「多久没收到新内容」算，慢模型可以调大。默认 180。',
          child: TextFormField(
            controller: _timeout,
            keyboardType: TextInputType.number,
            onChanged: (v) => _profile.requestTimeoutSeconds = int.tryParse(v) ?? 180,
          ),
        ),
        LabeledField(
          label: '自定义请求头',
          description: '一行一个，「名字: 值」或「名字=值」都行，也支持整段 JSON。'
              '这里的 Authorization 会覆盖上面 API Key 生成的默认头。',
          child: TextField(
            controller: _headers,
            minLines: 2,
            maxLines: 6,
            style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
            decoration: const InputDecoration(
              hintText: 'X-Title: SillyTavern\nHTTP-Referer: https://example.com',
              hintStyle: TextStyle(fontFamily: 'Consolas', fontSize: 12),
            ),
          ),
        ),
        LabeledField(
          label: '跨域代理（网页版用）',
          description: '浏览器直连厂商 API 会被跨域拦掉。填一个能转发的地址即可：'
              '带 {url} 占位符时会被替换成编码后的真实地址；'
              '不带占位符则按前缀拼接。桌面端留空就行。',
          child: TextField(
            controller: _proxy,
            style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
            decoration: const InputDecoration(
              hintText: 'https://cors.example.com/?url={url}',
              hintStyle: TextStyle(fontFamily: 'Consolas', fontSize: 12),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _ProxyChip(
                label: '清空（直连）',
                onTap: () => setState(() => _proxy.text = ''),
              ),
              _ProxyChip(
                label: 'corsproxy.io',
                onTap: () =>
                    setState(() => _proxy.text = 'https://corsproxy.io/?url={url}'),
              ),
              _ProxyChip(
                label: 'allorigins',
                onTap: () => setState(
                    () => _proxy.text = 'https://api.allorigins.win/raw?url={url}'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _backendHint(ApiBackend b) {
    switch (b) {
      case ApiBackend.openai:
        return '适用于 OpenAI、DeepSeek、Moonshot、OpenRouter、Groq、LM Studio、vLLM 等所有 /chat/completions 接口。';
      case ApiBackend.openaiResponses:
        return 'OpenAI 新版 Responses API（POST /v1/responses）。'
            '和 /chat/completions 不是同一个接口，Base URL 同样填到 /v1 即可。';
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
      extraHeaders: parseHeaderLines(_headers.text),
      proxyUrl: _proxy.text.trim(),
      httpProxy: _httpProxy.text.trim(),
      skipSslVerify: _profile.skipSslVerify,
      requestTimeoutSeconds: int.tryParse(_timeout.text.trim()) ?? 180,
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

/// 列表项上的小标记（「代理 127.0.0.1:7890」「不校验证书」）。
class _MiniTag extends StatelessWidget {
  const _MiniTag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: SoulForgeTheme.ember.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 9, color: SoulForgeTheme.ember),
      ),
    );
  }
}

/// 代理预设的小胶囊按钮。
class _ProxyChip extends StatelessWidget {
  const _ProxyChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 10)),
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
    );
  }
}
