import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:pf_client/pf_client.dart';

import 'connect_page.dart';
import 'markdown_view.dart';
import 'remote_controller.dart';

/// 远程对话主页：会话抽屉 + 消息流 + 输入栏。
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.controller});

  final RemoteController controller;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  StreamSubscription<String>? _toastSub;
  String _lastSig = '';

  RemoteController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _toastSub = c.toasts.listen(_showToast);
    c.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _toastSub?.cancel();
    c.removeListener(_onControllerChanged);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// APP 从后台切回前台：Android 会挂起后台网络，立刻重连不等退避。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      c.onAppResumed();
    }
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
    final bool ok = await c.sendText(text);
    if (ok) _input.clear();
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

  bool get _online => c.status == PfConnectionStatus.ready;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final PfSnapshot? snap = c.snapshot;
    final String title = _title(snap);
    final bool dark = theme.brightness == Brightness.dark;
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: Colors.transparent,
      drawer: _buildDrawer(context),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: dark
                ? <Color>[
                    Color.alphaBlend(
                      theme.colorScheme.primary.withValues(alpha: 0.10),
                      theme.colorScheme.surface,
                    ),
                    theme.colorScheme.surface,
                  ]
                : const <Color>[Color(0xFFF2F7FF), Color(0xFFEDF2FB)],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              _buildTopBar(theme, title),
              if (c.authMessage != null) _buildAuthBanner(theme),
              if (snap != null && snap.busy) _buildBusyBar(theme, snap),
              Expanded(child: _buildBody(theme, snap)),
              _buildComposer(theme, snap),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(ThemeData theme, String title) {
    final List<BoxShadow> shadow = <BoxShadow>[
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.05),
        blurRadius: 10,
        offset: const Offset(0, 2),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Row(
        children: <Widget>[
          _CircleIconButton(
            icon: Icons.menu_rounded,
            tooltip: 'Open navigation menu',
            onTap: () => _scaffoldKey.currentState?.openDrawer(),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: shadow,
                ),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _CircleIconButton(
            icon: Icons.refresh_rounded,
            tooltip: '刷新会话',
            onTap: _online ? () => c.refreshSessions() : null,
          ),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: '更多',
            padding: EdgeInsets.zero,
            onSelected: (String v) {
              if (v == 'pairing') _openPairingSettings();
              if (v == 'forget') _confirmForget();
            },
            itemBuilder: (BuildContext ctx) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(value: 'pairing', child: Text('配对设置')),
              PopupMenuItem<String>(value: 'forget', child: Text('清除配对')),
            ],
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.92),
                shape: BoxShape.circle,
                boxShadow: shadow,
              ),
              child: Icon(
                Icons.more_horiz_rounded,
                size: 20,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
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
      if (!_online) {
        // 连接态不打扰用户：静默重连，只给一个无文字的加载指示
        return const Center(child: CircularProgressIndicator());
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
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
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: children,
    );
  }

  Widget _buildComposer(ThemeData theme, PfSnapshot? snap) {
    final bool enabled = _online;
    final bool busy = snap?.busy == true;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 14,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                style: theme.textTheme.bodyMedium?.copyWith(fontSize: 15),
                decoration: InputDecoration(
                  hintText: busy ? '插话（steer）…' : '发消息给 Pi-Flash…',
                  border: InputBorder.none,
                  isDense: true,
                  hintStyle: theme.textTheme.bodyMedium?.copyWith(
                    color:
                        theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
                  ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                ),
              ),
            ),
            if (busy)
              Padding(
                padding: const EdgeInsets.only(bottom: 2, right: 2),
                child: _CircleIconButton(
                  icon: Icons.stop_rounded,
                  tooltip: '中止',
                  onTap: enabled ? () => c.abort() : null,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 2),
              child: Tooltip(
                message: busy ? '插话' : '发送',
                child: Material(
                  color: enabled
                      ? theme.colorScheme.primary
                      : theme.colorScheme.primary.withValues(alpha: 0.3),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: enabled ? _send : null,
                    child: SizedBox(
                      width: 42,
                      height: 42,
                      child: Icon(
                        busy
                            ? Icons.double_arrow_rounded
                            : Icons.arrow_upward_rounded,
                        size: 22,
                        color: theme.colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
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
                      child: _online
                          ? Text(
                              '暂无会话',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            )
                          : const SizedBox.shrink(),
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
                  if (_online)
                    Text(
                      '电脑：${c.server?.hostname ?? '-'}',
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

class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({required this.icon, this.onTap, this.tooltip});

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Widget button = Material(
      color: theme.colorScheme.surface.withValues(alpha: 0.92),
      shape: const CircleBorder(),
      elevation: 0,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(
            icon,
            size: 20,
            color: onTap == null
                ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4)
                : theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: tooltip == null ? button : Tooltip(message: tooltip!, child: button),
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
        padding: const EdgeInsets.symmetric(vertical: 5),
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
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(12),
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
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.12),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(6),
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
      padding: const EdgeInsets.symmetric(vertical: 8),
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
        if (isUser) {
          return SelectableText(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 15,
              height: 1.5,
            ),
          );
        }
        // 桌面侧消息正文走 TextView markdown；手机端同语义渲染
        return MarkdownView(text: text);
      case PfThinkingBlock(:final String text):
        if (text.trim().isEmpty) return null;
        return _ThinkingTile(text: text);
      case PfImageBlock():
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.image_outlined,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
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

class _ThinkingTile extends StatefulWidget {
  const _ThinkingTile({required this.text});

  final String text;

  @override
  State<_ThinkingTile> createState() => _ThinkingTileState();
}

class _ThinkingTileState extends State<_ThinkingTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _open = !_open),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.psychology_outlined,
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '思考过程',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    _open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                widget.text,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontStyle: FontStyle.italic,
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String _prettyArgs(String raw) {
  final String t = raw.trim();
  if (t.isEmpty) return '';
  try {
    final Object? v = jsonDecode(t);
    if (v is Map || v is List) {
      return const JsonEncoder.withIndent('  ').convert(v);
    }
  } catch (_) {}
  return raw;
}

/// 等宽文本块（工具结果 / 命令输出）：超过 [maxLines] 折叠，可展开。
class _MonoBlock extends StatefulWidget {
  const _MonoBlock({
    required this.text,
    this.maxLines = 12,
    this.failed = false,
  });

  final String text;
  final int maxLines;
  final bool failed;

  @override
  State<_MonoBlock> createState() => _MonoBlockState();
}

class _MonoBlockState extends State<_MonoBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<String> lines = widget.text.split('\n');
    final bool long = lines.length > widget.maxLines;
    final String shown = (!long || _expanded)
        ? widget.text
        : lines.take(widget.maxLines).join('\n');
    final TextStyle style = (theme.textTheme.bodySmall ?? const TextStyle())
        .copyWith(
          fontFamily: 'monospace',
          fontFamilyFallback: const <String>['Courier New'],
          fontSize: 12.5,
          height: 1.5,
          color: widget.failed
              ? theme.colorScheme.error
              : theme.colorScheme.onSurface.withValues(alpha: 0.85),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              shown,
              style: style,
              softWrap: false,
            ),
          ),
        ),
        if (long)
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(
                _expanded ? '收起' : '展开全部（${lines.length} 行）',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ),
      ],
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
        : (pending ? theme.colorScheme.primary : Colors.green.shade600);
    final String name = block.name.trim().isEmpty ? '工具调用' : block.name.trim();
    final String args = _prettyArgs(block.args);
    final bool isBash =
        name.toLowerCase() == 'bash' || name.toLowerCase() == 'terminal';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(
              children: <Widget>[
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isBash ? Icons.terminal_rounded : Icons.handyman_outlined,
                    size: 15,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    name,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (pending)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                  )
                else
                  Icon(
                    failed ? Icons.error_outline : Icons.check_circle_outline,
                    size: 17,
                    color: accent,
                  ),
              ],
            ),
          ),
          if (args.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
              child: _MonoBlock(text: args, maxLines: 8),
            ),
          if (block.resultArrived && block.result.trim().isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: _MonoBlock(text: block.result.trimRight(), failed: failed),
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
    final bool failed =
        !b.running && ((b.exitCode != null && b.exitCode != 0) || b.cancelled);
    final Color accent =
        failed ? theme.colorScheme.error : theme.colorScheme.primary;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.terminal_rounded, size: 15, color: accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    b.command,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      fontFamilyFallback: const <String>['Courier New'],
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (b.running)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (b.excluded)
                  Text(
                    '!!',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                else if (b.exitCode != null)
                  Text(
                    '退出 ${b.exitCode}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: failed
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (b.output.trim().isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: _MonoBlock(text: b.output.trimRight(), failed: failed),
            ),
        ],
      ),
    );
  }
}
