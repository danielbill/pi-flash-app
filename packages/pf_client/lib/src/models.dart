/// 快照/清单模型（`sessions.list` 与 Snapshot 的强类型视图）。
library;

Map<String, dynamic> _map(Object? v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};
List<dynamic> _list(Object? v) => v is List<dynamic> ? v : const <dynamic>[];

/// 侧栏会话摘要。
class PfSessionSummary {
  PfSessionSummary({
    required this.key,
    required this.id,
    required this.cwd,
    this.name,
    required this.preview,
    required this.messageCount,
    required this.modifiedMs,
    required this.running,
    required this.loaded,
    required this.pinned,
    required this.unread,
  });

  final String key;
  final String id;
  final String cwd;
  final String? name;
  final String preview;
  final int messageCount;
  final int modifiedMs;
  final bool running;
  final bool loaded;
  final bool pinned;
  final bool unread;

  String get displayTitle =>
      (name != null && name!.trim().isNotEmpty) ? name! : preview;

  factory PfSessionSummary.fromJson(Map<String, dynamic> j) => PfSessionSummary(
        key: (j['key'] as String?) ?? '',
        id: (j['id'] as String?) ?? '',
        cwd: (j['cwd'] as String?) ?? '',
        name: j['name'] as String?,
        preview: (j['preview'] as String?) ?? '',
        messageCount: (j['messageCount'] as num?)?.toInt() ?? 0,
        modifiedMs: (j['modifiedMs'] as num?)?.toInt() ?? 0,
        running: j['running'] == true,
        loaded: j['loaded'] == true,
        pinned: j['pinned'] == true,
        unread: j['unread'] == true,
      );
}

class PfSessionsList {
  PfSessionsList({required this.activeKey, required this.sessions});
  final String activeKey;
  final List<PfSessionSummary> sessions;

  factory PfSessionsList.fromJson(Map<String, dynamic> j) => PfSessionsList(
        activeKey: (j['activeKey'] as String?) ?? '',
        sessions: _list(j['sessions'])
            .map((e) => PfSessionSummary.fromJson(_map(e)))
            .toList(growable: false),
      );
}

class PfModelInfo {
  PfModelInfo({
    required this.id,
    required this.name,
    required this.provider,
    this.contextWindow,
  });

  final String id;
  final String name;
  final String provider;
  final int? contextWindow;

  factory PfModelInfo.fromJson(Map<String, dynamic> j) => PfModelInfo(
        id: (j['id'] as String?) ?? '',
        name: (j['name'] as String?) ?? '',
        provider: (j['provider'] as String?) ?? '',
        contextWindow: (j['contextWindow'] as num?)?.toInt(),
      );
}

class PfBashInfo {
  PfBashInfo({
    required this.command,
    required this.output,
    this.exitCode,
    required this.cancelled,
    required this.running,
    required this.excluded,
  });

  final String command;
  final String output;
  final int? exitCode;
  final bool cancelled;
  final bool running;
  final bool excluded;

  factory PfBashInfo.fromJson(Map<String, dynamic> j) => PfBashInfo(
        command: (j['command'] as String?) ?? '',
        output: (j['output'] as String?) ?? '',
        exitCode: (j['exitCode'] as num?)?.toInt(),
        cancelled: j['cancelled'] == true,
        running: j['running'] == true,
        excluded: j['excluded'] == true,
      );
}

/// 消息内容块。
sealed class PfBlock {
  const PfBlock();

  static PfBlock fromJson(Map<String, dynamic> j) {
    switch (j['type']) {
      case 'text':
        return PfTextBlock((j['text'] as String?) ?? '');
      case 'thinking':
        return PfThinkingBlock((j['text'] as String?) ?? '');
      case 'toolCall':
        return PfToolCallBlock(
          id: (j['id'] as String?) ?? '',
          name: (j['name'] as String?) ?? '',
          args: (j['args'] as String?) ?? '',
          result: (j['result'] as String?) ?? '',
          isError: j['isError'] == true,
          argsPartial: j['argsPartial'] == true,
          resultArrived: j['resultArrived'] == true,
        );
      case 'image':
        return PfImageBlock(
          mime: (j['mime'] as String?) ?? '',
          data: (j['data'] as String?) ?? '',
          omitted: j['omitted'] == true,
        );
      default:
        return PfTextBlock('');
    }
  }
}

class PfTextBlock extends PfBlock {
  const PfTextBlock(this.text);
  final String text;
}

class PfThinkingBlock extends PfBlock {
  const PfThinkingBlock(this.text);
  final String text;
}

class PfToolCallBlock extends PfBlock {
  const PfToolCallBlock({
    required this.id,
    required this.name,
    required this.args,
    required this.result,
    required this.isError,
    required this.argsPartial,
    required this.resultArrived,
  });
  final String id;
  final String name;
  final String args;
  final String result;
  final bool isError;
  final bool argsPartial;
  final bool resultArrived;
}

class PfImageBlock extends PfBlock {
  const PfImageBlock({
    required this.mime,
    required this.data,
    required this.omitted,
  });
  final String mime;
  final String data;
  final bool omitted;
}

class PfMessage {
  PfMessage({
    required this.role,
    this.ts,
    this.endTs,
    required this.blocks,
    this.bash,
    this.stopReason,
    this.errorMessage,
    this.customType,
    this.stallNotice,
  });

  final String role;
  final int? ts;
  final int? endTs;
  final List<PfBlock> blocks;
  final PfBashInfo? bash;
  final String? stopReason;
  final String? errorMessage;
  final String? customType;
  final String? stallNotice;

  factory PfMessage.fromJson(Map<String, dynamic> j) {
    final Object? bash = j['bash'];
    return PfMessage(
      role: (j['role'] as String?) ?? 'assistant',
      ts: (j['ts'] as num?)?.toInt(),
      endTs: (j['endTs'] as num?)?.toInt(),
      blocks:
          _list(j['blocks']).map((b) => PfBlock.fromJson(_map(b))).toList(growable: false),
      bash: bash is Map<String, dynamic> ? PfBashInfo.fromJson(bash) : null,
      stopReason: j['stopReason'] as String?,
      errorMessage: j['errorMessage'] as String?,
      customType: j['customType'] as String?,
      stallNotice: j['stallNotice'] as String?,
    );
  }
}

/// 单会话全量快照（`session.history` / `session.subscribe` 结果与
/// `session.update` 事件的 snapshot）。
class PfSnapshot {
  PfSnapshot({
    required this.key,
    this.file,
    required this.cwd,
    required this.running,
    required this.streaming,
    required this.waiting,
    required this.bashRunning,
    required this.phase,
    required this.status,
    this.model,
    this.title,
    required this.toolsPreset,
    required this.planEnabled,
    required this.messagesLoaded,
    required this.messageCount,
    required this.messagesTruncated,
    required this.messages,
  });

  final String key;
  final String? file;
  final String cwd;
  final bool running;
  final bool streaming;
  final bool waiting;
  final bool bashRunning;
  final String phase;
  final String status;
  final PfModelInfo? model;
  final String? title;
  final String toolsPreset;
  final bool planEnabled;
  final bool messagesLoaded;
  final int messageCount;
  final bool messagesTruncated;
  final List<PfMessage> messages;

  bool get busy => running || streaming || waiting || bashRunning;

  factory PfSnapshot.fromJson(Map<String, dynamic> j) {
    final Object? model = j['model'];
    return PfSnapshot(
      key: (j['key'] as String?) ?? '',
      file: j['file'] as String?,
      cwd: (j['cwd'] as String?) ?? '',
      running: j['running'] == true,
      streaming: j['streaming'] == true,
      waiting: j['waiting'] == true,
      bashRunning: j['bashRunning'] == true,
      phase: (j['phase'] as String?) ?? '',
      status: (j['status'] as String?) ?? '',
      model: model is Map<String, dynamic> ? PfModelInfo.fromJson(model) : null,
      title: j['title'] as String?,
      toolsPreset: (j['toolsPreset'] as String?) ?? '',
      planEnabled: j['planEnabled'] == true,
      messagesLoaded: j['messagesLoaded'] == true,
      messageCount: (j['messageCount'] as num?)?.toInt() ?? 0,
      messagesTruncated: j['messagesTruncated'] == true,
      messages: _list(j['messages'])
          .map((m) => PfMessage.fromJson(_map(m)))
          .toList(growable: false),
    );
  }
}
