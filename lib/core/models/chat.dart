import 'dart:convert';

/// 消息角色，与 ST 的 `is_user` / `is_system` 语义对齐。
enum MessageRole { system, user, assistant }

/// 单条消息。
///
/// 支持「滑动」候选（swipes）：同一位置可以有多条备选回复，
/// [swipeIndex] 指向当前展示的那一条。
class ChatMessage {
  ChatMessage({
    required this.id,
    required this.role,
    required this.content,
    List<String>? swipes,
    this.swipeIndex = 0,
    this.name = '',
    this.sendDate = 0,
    this.isEdited = false,
    this.extra = const <String, dynamic>{},
    this.hidden = false,
  }) : swipes = swipes ?? <String>[content];

  String id;
  MessageRole role;
  String content;

  /// 备选回复集合，[content] 始终等于 `swipes[swipeIndex]`。
  List<String> swipes;
  int swipeIndex;

  /// 群聊时的发言者名字。
  String name;
  int sendDate;
  bool isEdited;
  Map<String, dynamic> extra;

  /// 从提示词构建中排除（ST 的 hide message）。
  bool hidden;

  bool get isUser => role == MessageRole.user;
  bool get isAssistant => role == MessageRole.assistant;
  bool get isSystem => role == MessageRole.system;

  /// 是否有多个候选。
  bool get hasMultipleSwipes => swipes.length > 1;

  /// 切换到下一个候选。
  bool nextSwipe() {
    if (swipes.length < 2) return false;
    swipeIndex = (swipeIndex + 1) % swipes.length;
    content = swipes[swipeIndex];
    return true;
  }

  bool prevSwipe() {
    if (swipes.length < 2) return false;
    swipeIndex = (swipeIndex - 1 + swipes.length) % swipes.length;
    content = swipes[swipeIndex];
    return true;
  }

  /// 追加一条新候选并切换过去。
  void addSwipe(String text) {
    swipes.add(text);
    swipeIndex = swipes.length - 1;
    content = text;
  }

  void setContent(String text) {
    content = text;
    if (swipes.isEmpty) {
      swipes.add(text);
      swipeIndex = 0;
    } else {
      swipes[swipeIndex.clamp(0, swipes.length - 1)] = text;
    }
  }

  ChatMessage copyWith({
    String? id,
    MessageRole? role,
    String? content,
    List<String>? swipes,
    int? swipeIndex,
    String? name,
    int? sendDate,
    bool? isEdited,
    Map<String, dynamic>? extra,
    bool? hidden,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      role: role ?? this.role,
      content: content ?? this.content,
      swipes: swipes ?? List<String>.from(this.swipes),
      swipeIndex: swipeIndex ?? this.swipeIndex,
      name: name ?? this.name,
      sendDate: sendDate ?? this.sendDate,
      isEdited: isEdited ?? this.isEdited,
      extra: extra ?? Map<String, dynamic>.from(this.extra),
      hidden: hidden ?? this.hidden,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'role': role.name,
        'content': content,
        'swipes': swipes,
        'swipeIndex': swipeIndex,
        'name': name,
        'sendDate': sendDate,
        'isEdited': isEdited,
        'extra': extra,
        'hidden': hidden,
      };

  /// 兼容 SillyTavern 的 chat 行格式：
  /// `{name, is_user, is_system, mes, swipes, swipe_id, send_date, extra}`
  Map<String, dynamic> toStJson() => <String, dynamic>{
        'name': name,
        'is_user': isUser,
        'is_system': isSystem,
        'send_date': sendDate,
        'mes': content,
        'extra': extra,
        if (swipes.length > 1) 'swipes': swipes,
        if (swipes.length > 1) 'swipe_id': swipeIndex,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final roleRaw = json['role'];
    MessageRole role;
    if (roleRaw is String) {
      role = MessageRole.values.firstWhere(
        (e) => e.name == roleRaw.toLowerCase(),
        orElse: () => MessageRole.assistant,
      );
    } else if (json['is_system'] == true) {
      role = MessageRole.system;
    } else if (json['is_user'] == true) {
      role = MessageRole.user;
    } else {
      role = MessageRole.assistant;
    }

    final rawSwipes = json['swipes'];
    final swipes = rawSwipes is List
        ? rawSwipes.map((e) => e?.toString() ?? '').toList()
        : <String>[];
    final content = (json['content'] ?? json['mes'] ?? '').toString();
    if (swipes.isEmpty) swipes.add(content);

    return ChatMessage(
      id: (json['id'] ?? DateTime.now().microsecondsSinceEpoch.toString()).toString(),
      role: role,
      content: content,
      swipes: swipes,
      swipeIndex: (json['swipeIndex'] as num?)?.toInt() ?? (json['swipe_id'] as num?)?.toInt() ?? 0,
      name: (json['name'] ?? '').toString(),
      sendDate: json['sendDate'] is int
          ? json['sendDate'] as int
          : int.tryParse((json['send_date'] ?? '').toString()) ??
              (json['send_date'] is num ? (json['send_date'] as num).toInt() : 0),
      isEdited: json['isEdited'] == true,
      extra: json['extra'] is Map ? Map<String, dynamic>.from(json['extra'] as Map) : <String, dynamic>{},
      hidden: json['hidden'] == true,
    );
  }
}

/// 一段对话。
class ChatSession {
  ChatSession({
    required this.id,
    required this.characterId,
    this.characterName = '',
    this.title = '',
    List<ChatMessage>? messages,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.personaId,
    this.presetId,
    this.worldIds = const <String>[],
    this.groupId,
    Map<String, dynamic>? metadata,
    this.folder = '',
  })  : messages = messages ?? <ChatMessage>[],
        metadata = metadata ?? <String, dynamic>{};

  String id;

  /// 主角色 id；群聊时指向群组 id。
  String characterId;
  String characterName;
  String title;
  List<ChatMessage> messages;
  int createdAt;
  int updatedAt;

  /// 使用的用户人格（null = 用全局默认）。
  String? personaId;
  String? presetId;

  /// 附加世界书（角色卡内嵌世界书之外的）。
  List<String> worldIds;

  String? groupId;
  Map<String, dynamic> metadata;
  String folder;

  int get messageCount => messages.length;

  String get displayTitle {
    if (title.trim().isNotEmpty) return title;
    if (characterName.trim().isNotEmpty) return characterName;
    return '未命名对话';
  }

  /// 最后一条可见消息，用于列表预览。
  ChatMessage? get lastMessage {
    for (var i = messages.length - 1; i >= 0; i--) {
      if (!messages[i].hidden && messages[i].content.trim().isNotEmpty) {
        return messages[i];
      }
    }
    return null;
  }

  void touch() => updatedAt = DateTime.now().millisecondsSinceEpoch;

  /// 从某个消息位置 fork 出一份新对话（ST 的 branch）。
  ChatSession fork(String newId, {int? upToIndex, String? newTitle}) {
    final end = (upToIndex ?? messages.length - 1).clamp(0, messages.length - 1);
    final copied = messages
        .take(end + 1)
        .map((m) => ChatMessage.fromJson(m.toJson()))
        .toList();
    return ChatSession(
      id: newId,
      characterId: characterId,
      characterName: characterName,
      title: newTitle ?? '$displayTitle (分支)',
      messages: copied,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      personaId: personaId,
      presetId: presetId,
      worldIds: List<String>.from(worldIds),
      groupId: groupId,
      metadata: Map<String, dynamic>.from(metadata),
      folder: folder,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'characterId': characterId,
        'characterName': characterName,
        'title': title,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'personaId': personaId,
        'presetId': presetId,
        'worldIds': worldIds,
        'groupId': groupId,
        'metadata': metadata,
        'folder': folder,
        'messages': messages.map((m) => m.toJson()).toList(),
      };

  String toJsonString() => jsonEncode(toJson());

  factory ChatSession.fromJson(Map<String, dynamic> json) {
    return ChatSession(
      id: (json['id'] ?? '').toString(),
      characterId: (json['characterId'] ?? '').toString(),
      characterName: (json['characterName'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      messages: (json['messages'] is List)
          ? (json['messages'] as List)
              .whereType<Map>()
              .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : <ChatMessage>[],
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      personaId: json['personaId']?.toString(),
      presetId: json['presetId']?.toString(),
      worldIds: (json['worldIds'] is List)
          ? (json['worldIds'] as List).map((e) => e.toString()).toList()
          : <String>[],
      groupId: json['groupId']?.toString(),
      metadata: json['metadata'] is Map
          ? Map<String, dynamic>.from(json['metadata'] as Map)
          : <String, dynamic>{},
      folder: (json['folder'] ?? '').toString(),
    );
  }

  /// 解析 SillyTavern 的 chat 文件（JSONL，每行一条消息）。
  static ChatSession fromStJsonl(
    String jsonl, {
    required String id,
    required String characterId,
    String characterName = '',
    String title = '',
  }) {
    final messages = <ChatMessage>[];
    for (final line in const LineSplitter().convert(jsonl)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          messages.add(ChatMessage.fromJson(Map<String, dynamic>.from(decoded)));
        }
      } catch (_) {
        // 忽略损坏的行
      }
    }
    return ChatSession(
      id: id,
      characterId: characterId,
      characterName: characterName,
      title: title,
      messages: messages,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 导出为 SillyTavern 的 JSONL。
  String toStJsonl() {
    final buffer = StringBuffer();
    for (final m in messages) {
      buffer.writeln(jsonEncode(m.toStJson()));
    }
    return buffer.toString();
  }
}

/// 群聊定义。
class CharacterGroup {
  CharacterGroup({
    required this.id,
    required this.name,
    List<String>? memberIds,
    this.activationStrategy = 'natural',
    this.allowSelfResponse = false,
    List<String>? disabledMembers,
    Map<String, dynamic>? metadata,
  })  : memberIds = memberIds ?? <String>[],
        disabledMembers = disabledMembers ?? <String>[],
        metadata = metadata ?? <String, dynamic>{};

  String id;
  String name;
  List<String> memberIds;

  /// natural / list / manual / pooled
  String activationStrategy;
  bool allowSelfResponse;
  List<String> disabledMembers;
  Map<String, dynamic> metadata;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'memberIds': memberIds,
        'activationStrategy': activationStrategy,
        'allowSelfResponse': allowSelfResponse,
        'disabledMembers': disabledMembers,
        'metadata': metadata,
      };

  factory CharacterGroup.fromJson(Map<String, dynamic> json) => CharacterGroup(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? 'Group').toString(),
        memberIds: (json['memberIds'] is List)
            ? (json['memberIds'] as List).map((e) => e.toString()).toList()
            : <String>[],
        activationStrategy: (json['activationStrategy'] ?? 'natural').toString(),
        allowSelfResponse: json['allowSelfResponse'] == true,
        disabledMembers: (json['disabledMembers'] is List)
            ? (json['disabledMembers'] as List).map((e) => e.toString()).toList()
            : <String>[],
        metadata: json['metadata'] is Map
            ? Map<String, dynamic>.from(json['metadata'] as Map)
            : <String, dynamic>{},
      );
}
