import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pf_client/pf_client.dart';

import 'connect_page.dart';
import 'remote_controller.dart';

/// 远程对话主页：会话抽屉 + 消息流 + 输入栏。
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.controller});

  final RemoteController controller;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  StreamSubscription<String>? _toastSub;
  String _lastSig = '';

  RemoteController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _toastSub = c.toasts.listen(_showToast);
    c.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _toastSub?.cancel();
    c.removeListener(_onControllerChanged);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _showToast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final String sig = _signature(c.snapshot);
    final bool snapChanged = sig != _lastSig;
    _lastSig = sig;
    setState(() {});
    if (snapChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    }
  }

  String _signature(PfSnapshot? s) {
    if (s == null) return 'null';
    final StringBuffer b = StringBuffer()
      ..write(s.key)
      ..write('|')
      ..write(s.messageCount)
      ..write('|')
      ..write(s.messages.length)
      ..write('|')
      ..write(s.running)
      ..write(s.streaming)
      ..write(s.waiting)
      ..write(s.bashRunning)
      ..write('|')
      ..write(s.status)
      ..write('|')
      ..write(s.title);
    if (s.messages.isNotEmpty) {
      final PfMessage m = s.messages.last;
      b.write('|');
      b.write(m.blocks.length);
      for (final PfBlock blk in m.blocks) {
        switch (blk) {
          case PfTextBlock(:final String text):
            b.write(text.length);
          case PfThinkingBlock(:final String text):
            b.write(text.length);
          case PfToolCallBlock(:final String args, :final String result):
            b.write(args.length + result.length);
          case PfImageBlock():
            b.write(0);
        }
        b.write(',');
      }
    }
    return b.toString();
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    final double max = _scroll.position.maxScrollExtent;
    if ((max - _scroll.position.pixels).abs() < 8) return;
    _scroll.animateTo(
      max,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  Future<void> _send() async {
    final String text = _input.text.trim();
    if (text.isEmpty || !c.isReady) return;
    _input.clear();
    await c.sendText(text);
  }

  Future<void> _editPassword() async {
    final TextEditingController pw = TextEditingController(text: c.pairing?.password ?? '');
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('修改口令'),
        content: TextField(
          controller: pw,
          obscureText: true,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: '口令 password',
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('重连')),
        ],
      ),
    );
    if (ok == true && mounted) {
      final String v = pw.text.trim();
      if (v.length < pfPasswordMinLen) {
        _showToast('口令至少 $pfPasswordMinLen 位');
      } else {
        c.updatePassword(v);
      }
    }
  }

  Future<void> _confirmForget() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('清除配对？'),
        content: const Text('会断开当前连接并删除手机里保存的会话码和口令。'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清除')),
        ],
      ),
    );
    if (ok == true && mounted) {
      await c.forgetPairing();
    }
  }

  void _openPairingSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ConnectPage(controller: c)),
    );
  }

  String _statusText() {
    switch (c.status) {
      case PfConnectionStatus.ready:
        final PfServerInfo? s = c.server;
        return s == null ? '在线' : '在线 · ${s.hostname} · v${s.version}';
      case PfConnectionStatus.authenticating:
        return '认证中…';
      case PfConnectionStatus.connecting:
        return '连接中…';
      case PfConnectionStatus.disconnected:
        return '已断开，自动重连中…';
    }
  }

  bool get _online => c.status == PfConnectionStatus.ready;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final PfSnapshot? snap = c.snapshot;
    final String title = _title(snap);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              _statusText(),
              style: theme.textTheme.bodySmall?.copyWith(
                color: _online ? Colors.green.shade400 : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新会话',
            onPressed: _online ? () => c.refreshSessions() : null,
            icon: const Icon(Icons.refresh),
          ),
          PopupMenuButton<String>(
            onSelected: (String v) {
              if (v == 'pairing') _openPairingSettings();
              if (v == 'forget') _confirmForget();
            },
            itemBuilder: (BuildContext ctx) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(value: 'pairing', child: Text('配对设置')),
              PopupMenuItem<String>(value: 'forget', child: Text('清除配对')),
            ],
          ),
        ],
      ),
      drawer: _buildDrawer(context),
      body: Column(
        children: <Widget>[
          if (c.authMessage != null) _buildAuthBanner(theme),
          if (snap != null && snap.busy) _buildBusyBar(theme, snap),
          Expanded(child: _buildBody(theme, snap)),
          _buildComposer(theme, snap),
        ],
      ),
    );
  }

  String _title(PfSnapshot? snap) {
    if (snap != null && snap.title != null && snap.title!.trim().isNotEmpty) {
      return snap.title!.trim();
    }
    final String key = c.activeKey;
    if (key.isNotEmpty) {
      for (final PfSessionSummary s in c.sessions) {
        if (s.key == key) return s.displayTitle;
      }
    }
    return 'PiFlash 远程';
  }

  Widget _buildAuthBanner(ThemeData theme) {
    return Container(
      width: double.infinity,
      color: theme.colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline, size: 18, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              c.authMessage ?? '',
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
          TextButton(onPressed: _editPassword, child: const Text('修改口令')),
        ],
      ),
    );
  }

  Widget _buildBusyBar(ThemeData theme, PfSnapshot snap) {
    final String label = snap.status.trim().isNotEmpty ? snap.status.trim() : snap.phase;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: Row(
        children: <Widget>[
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label.isEmpty ? '思考中…' : label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme, PfSnapshot? snap) {
    if (snap == null) {
      final bool offline = !_online;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (offline) ...<Widget>[
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(_statusText(), style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  '确认电脑上的 Pi-Flash 已用 PI_FLASH_REMOTE=1 启动，且手机与电脑填的是同一份配对信息。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ] else ...<Widget>[
                Icon(
                  Icons.forum_outlined,
                  size: 48,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text('选择左侧会话，或新建一个会话', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: () => c.newSession(),
                  icon: const Icon(Icons.add_comment_outlined),
                  label: const Text('新建会话'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final List<Widget> children = <Widget>[];
    if (snap.messagesTruncated) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            '仅显示最近 ${snap.messages.length} 条消息（共 ${snap.messageCount} 条）',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    if (snap.messages.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 48),
          child: Text(
            '还没有消息，发一句试试',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    for (final PfMessage m in snap.messages) {
      children.add(_MessageView(message: m));
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      children: children,
    );
  }

  Widget _buildComposer(ThemeData theme, PfSnapshot? snap) {
    final bool enabled = _online;
    final bool busy = snap?.busy == true;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4)),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _input,
                enabled: enabled,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: enabled
                      ? (busy ? '插话（steer）…' : '发消息给 Pi-Flash…')
                      : '未连接…',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
            ),
            if (busy)
              IconButton(
                tooltip: '中止',
                onPressed: enabled ? () => c.abort() : null,
                icon: const Icon(Icons.stop_circle_outlined),
              ),
            IconButton(
              tooltip: busy ? '插话' : '发送',
              onPressed: enabled ? _send : null,
              icon: Icon(busy ? Icons.forward_to_inbox_outlined : Icons.send),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawer(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Drawer(
      child: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.phone_android, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'PiFlash 会话',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新',
                    onPressed: _online ? () => c.refreshSessions() : null,
                    icon: const Icon(Icons.refresh, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: _online
                      ? () {
                          Navigator.pop(context);
                          c.newSession();
                        }
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('新建会话'),
                ),
              ),
            ),
            const SizedBox(height: 6),
            if (c.loadingSessions) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: c.sessions.isEmpty
                  ? Center(
                      child: Text(
                        _online ? '暂无会话' : _statusText(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: c.sessions.length,
                      itemBuilder: (BuildContext ctx, int i) {
                        final PfSessionSummary s = c.sessions[i];
                        final bool selected = s.key == c.activeKey;
                        return ListTile(
                          selected: selected,
                          dense: true,
                          leading: s.running
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Icon(
                                  s.loaded ? Icons.chat_bubble_outline : Icons.description_outlined,
                                  size: 18,
                                ),
                          title: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  s.displayTitle.isEmpty ? '（空会话）' : s.displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (s.unread)
                                Container(
                                  margin: const EdgeInsets.only(left: 6),
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              if (s.pinned)
                                const Padding(
                                  padding: EdgeInsets.only(left: 4),
                                  child: Icon(Icons.push_pin_outlined, size: 14),
                                ),
                            ],
                          ),
                          subtitle: Text(
                            s.preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            c.openSession(s.key);
                          },
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    _online
                        ? '电脑：${c.server?.hostname ?? '-'} · v${c.server?.version ?? '-'}'
                        : _statusText(),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      TextButton(onPressed: _openPairingSettings, child: const Text('配对设置')),
                      TextButton(onPressed: _confirmForget, child: const Text('清除配对')),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 消息渲染
// ---------------------------------------------------------------------------

class _MessageView extends StatelessWidget {
  const _MessageView({required this.message});

  final PfMessage message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final PfBashInfo? bash = message.bash;
    if (bash != null || message.role == 'bash') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: _BashCard(bash: bash),
      );
    }
    final bool isUser = message.role == 'user';
    final List<Widget> blocks = <Widget>[];
    for (final PfBlock b in message.blocks) {
      final Widget? w = _blockView(context, theme, b, isUser);
      if (w != null) blocks.add(w);
    }
    if (message.errorMessage != null && message.errorMessage!.trim().isNotEmpty) {
      blocks.add(
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            message.errorMessage!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onErrorContainer,
            ),
          ),
        ),
      );
    }
    if (message.stallNotice != null && message.stallNotice!.trim().isNotEmpty) {
      blocks.add(
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            message.stallNotice!,
            style: theme.textTheme.bodySmall?.copyWith(color: Colors.orange),
          ),
        ),
      );
    }
    if (blocks.isEmpty) {
      return const SizedBox.shrink();
    }
    if (isUser) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(14),
                  topRight: Radius.circular(14),
                  bottomLeft: Radius.circular(14),
                  bottomRight: Radius.circular(4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: blocks,
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: blocks,
      ),
    );
  }

  Widget? _blockView(
    BuildContext context,
    ThemeData theme,
    PfBlock block,
    bool isUser,
  ) {
    switch (block) {
      case PfTextBlock(:final String text):
        if (text.trim().isEmpty) return null;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: SelectableText(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
        );
      case PfThinkingBlock(:final String text):
        if (text.trim().isEmpty) return null;
        return _ThinkingTile(text: text);
      case PfImageBlock():
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.image_outlined, size: 16, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                '图片（v0 暂不显示）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      case PfToolCallBlock():
        return _ToolCallCard(block: block);
    }
  }
}

class _ThinkingTile extends StatelessWidget {
  const _ThinkingTile({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        dense: true,
        title: Text(
          '思考过程',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        children: <Widget>[
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontStyle: FontStyle.italic,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolCallCard extends StatelessWidget {
  const _ToolCallCard({required this.block});

  final PfToolCallBlock block;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool pending = !block.resultArrived;
    final bool failed = block.isError;
    final Color accent = failed
        ? theme.colorScheme.error
        : (pending ? theme.colorScheme.primary : Colors.green.shade400);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.build_outlined, size: 16, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  block.name.isEmpty ? '工具调用' : block.name,
                  style: theme.textTheme.labelLarge,
                ),
              ),
              if (pending)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  failed ? Icons.error_outline : Icons.check_circle_outline,
                  size: 16,
                  color: accent,
                ),
            ],
          ),
          if (block.args.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                block.args,
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ),
          if (block.resultArrived && block.result.trim().isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                block.result,
                maxLines: 12,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: failed ? theme.colorScheme.error : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BashCard extends StatelessWidget {
  const _BashCard({required this.bash});

  final PfBashInfo? bash;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final PfBashInfo? b = bash;
    if (b == null) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.terminal_outlined, size: 16, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  b.command,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                ),
              ),
              if (b.running)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (b.exitCode != null)
                Text(
                  '退出 ${b.exitCode}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: (b.exitCode == 0 && !b.cancelled)
                        ? theme.colorScheme.onSurfaceVariant
                        : theme.colorScheme.error,
                  ),
                ),
            ],
          ),
          if (b.output.trim().isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                b.output,
                maxLines: 14,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ),
        ],
      ),
    );
  }
}
