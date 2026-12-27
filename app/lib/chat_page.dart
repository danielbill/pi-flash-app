import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pf_client/pf_client.dart';

import 'app_icon.dart';
import 'connect_page.dart';
import 'message_view.dart';
import 'pf_theme.dart';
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

  /// 新建会话：远程在线时弹选择（默认本地）；否则直接本地。
  Future<void> _newSessionFlow() async {
    if (!c.remoteReady) {
      await c.newSession(backend: PfBackend.local);
      return;
    }
    final PfBackend? picked = await showDialog<PfBackend>(
      context: context,
      builder: (BuildContext ctx) => _NewSessionDialog(
        hostname: c.remoteServer?.hostname ?? '',
      ),
    );
    if (picked != null) {
      await c.newSession(backend: picked);
    }
  }

  bool get _online => c.status == PfConnectionStatus.ready;

  bool get _anyReady => c.localReady || c.remoteReady;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final PfColors pf = PfColors.of(context);
    final PfSnapshot? snap = c.snapshot;
    final String title = _title(snap);
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: pf.bg,
      drawer: _buildDrawer(context),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            _buildTopBar(pf, title),
            if (c.authMessage != null) _buildAuthBanner(theme),
            if (c.isLocal && c.localBusy) _buildEngineProgress(theme),
            if (snap != null && snap.busy) _buildBusyBar(theme, snap),
            Expanded(child: _buildBody(theme, snap)),
            _buildComposer(pf, snap),
          ],
        ),
      ),
    );
  }

  /// 顶栏：桌面 PF chrome 层（chrome 底 + 1px 分隔），图标钮 40 触屏命中区。
  Widget _buildTopBar(PfColors pf, String title) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: pf.chrome,
        border: Border(bottom: BorderSide(color: pf.border.withValues(alpha: 0.6))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp1),
      child: Row(
        children: <Widget>[
          _TopIconButton(
            icon: 'menu',
            tooltip: '打开导航菜单',
            onTap: () => _scaffoldKey.currentState?.openDrawer(),
          ),
          Expanded(
            child: Center(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: pf.text,
                ),
              ),
            ),
          ),
          _TopIconButton(
            icon: 'refresh',
            tooltip: '刷新会话',
            onTap: _online ? () => c.refreshSessions() : null,
          ),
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
            child: SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: AppIcon('ellipsis', size: AppIconSize.action, color: pf.textMuted),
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
      for (final PfSessionSummary s in c.activeSessions) {
        if (s.key == key) return s.displayTitle;
      }
    }
    return c.isLocal ? 'PiFlash' : 'PiFlash 远程';
  }

  Widget _buildAuthBanner(ThemeData theme) {
    return Container(
      width: double.infinity,
      color: theme.colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: <Widget>[
          AppIcon('circle-x', size: AppIconSize.inline, color: theme.colorScheme.onErrorContainer),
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

  /// 本地引擎安装/启动进度条（首启几十秒，只此一次）。
  Widget _buildEngineProgress(ThemeData theme) {
    final double? p = c.localProgress;
    final String label = c.localError != null
        ? '引擎启动失败：${c.localError}'
        : (p == null || p <= 0
            ? '正在准备本地引擎…'
            : p < 0.5
                ? '正在解压运行时… ${(p * 200).round()}%'
                : '正在启动引擎…');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: Row(
        children: <Widget>[
          if (c.localError == null)
            SizedBox(
              width: 12,
              height: 12,
              child: p != null && p > 0
                  ? CircularProgressIndicator(strokeWidth: 2, value: p)
                  : const CircularProgressIndicator(strokeWidth: 2),
            )
          else
            AppIcon('alert', size: 14, color: theme.colorScheme.error),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: theme.textTheme.bodySmall)),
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
              AppIcon(
                'messages-square',
                size: AppIconSize.display,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text('选择左侧会话，或新建一个会话', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: _newSessionFlow,
                icon: const AppIcon('icon-new-chat'),
                label: const Text('新建会话'),
              ),
            ],
          ),
        ),
      );
    }
    final List<Widget> children = <Widget>[];
    children.addAll(buildMessageChildren(context, snap, live: _online));
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: children,
    );
  }

  /// 输入栏：桌面 composer 胶囊（bgPanel 底 + 1px border + 圆角 16 + 圆形主色发送键）。
  Widget _buildComposer(PfColors pf, PfSnapshot? snap) {
    final bool enabled = _online;
    final bool busy = snap?.busy == true;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(PfSpace.sp4, PfSpace.sp2, PfSpace.sp4, PfSpace.sp4),
        padding: const EdgeInsets.fromLTRB(PfSpace.sp6, PfSpace.sp1, PfSpace.sp1, PfSpace.sp1),
        decoration: BoxDecoration(
          color: pf.bgPanel,
          borderRadius: BorderRadius.circular(PfRadius.rCapsule),
          border: Border.all(color: pf.border),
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
                style: TextStyle(fontSize: PfText.body, height: PfText.lineHeight, color: pf.text),
                decoration: InputDecoration(
                  hintText: busy ? '插话（steer）…' : '发消息给 Pi-Flash…',
                  border: InputBorder.none,
                  isDense: true,
                  hintStyle: TextStyle(fontSize: PfText.body, color: pf.textFaint),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
                ),
              ),
            ),
            if (busy)
              Padding(
                padding: const EdgeInsets.only(bottom: 1, right: 2),
                child: _CircleIconButton(
                  icon: 'stop',
                  tooltip: '中止',
                  onTap: enabled ? () => c.abort() : null,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Tooltip(
                message: busy ? '插话' : '发送',
                child: Material(
                  color: enabled
                      ? pf.accent
                      : pf.accent.withValues(alpha: 0.3),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: enabled ? _send : null,
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: AppIcon(
                          busy ? 'send' : 'arrow-up',
                          size: AppIconSize.action,
                          color: pf.accentContrast,
                        ),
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
                  const AppIcon('smartphone'),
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
                    onPressed: _anyReady ? () => c.refreshSessions() : null,
                    icon: const AppIcon('refresh'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: _anyReady
                      ? () {
                          Navigator.pop(context);
                          _newSessionFlow();
                        }
                      : null,
                  icon: const AppIcon('plus'),
                  label: const Text('新建会话'),
                ),
              ),
            ),
            const SizedBox(height: 6),
            if (c.loadingSessions) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: Builder(
                builder: (BuildContext ctx) {
                  final List<PfSessionSummary> local = c.localSessions;
                  final List<PfSessionSummary> remote = c.remoteSessions;
                  final bool showRemote = c.remoteReady || remote.isNotEmpty;
                  if (local.isEmpty && !showRemote) {
                    return Center(
                      child: _anyReady
                          ? Text(
                              '暂无会话',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            )
                          : const SizedBox.shrink(),
                    );
                  }
                  return ListView(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    children: <Widget>[
                      _drawerGroupTitle(theme, '本地'),
                      if (local.isEmpty)
                        _drawerGroupEmpty(theme, c.localReady ? '暂无会话' : '本地引擎连接中…')
                      else
                        for (final PfSessionSummary s in local)
                          _drawerSessionTile(ctx, theme, s, PfBackend.local),
                      if (showRemote) ...<Widget>[
                        _drawerGroupTitle(theme, '远程'),
                        if (remote.isEmpty)
                          _drawerGroupEmpty(theme, c.remoteReady ? '暂无会话' : '远程未连接')
                        else
                          for (final PfSessionSummary s in remote)
                            _drawerSessionTile(ctx, theme, s, PfBackend.remote),
                      ],
                    ],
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
                  if (c.remoteReady)
                    Text(
                      '电脑：${c.remoteServer?.hostname ?? '-'}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  Row(
                    children: <Widget>[
                      TextButton(onPressed: _openPairingSettings, child: const Text('配对设置')),
                      if (c.pairing != null)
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
  Widget _drawerGroupTitle(ThemeData theme, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _drawerGroupEmpty(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _drawerSessionTile(
    BuildContext context,
    ThemeData theme,
    PfSessionSummary s,
    PfBackend backend,
  ) {
    final bool selected = backend == c.backend && s.key == c.activeKey;
    return ListTile(
      selected: selected,
      dense: true,
      leading: s.running
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : AppIcon(s.loaded ? 'message-square' : 'file-text'),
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
              child: AppIcon('pin', size: AppIconSize.inline),
            ),
        ],
      ),
      subtitle: (s.preview.isEmpty || s.preview == s.displayTitle)
          ? null
          : Text(
              s.preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      onTap: () {
        Navigator.pop(context);
        c.openSession(s.key, backend: backend);
      },
    );
  }
}

/// 新建会话时的后端选择（远程在线才弹）：默认选「本地」。
class _NewSessionDialog extends StatefulWidget {
  const _NewSessionDialog({required this.hostname});

  final String hostname;

  @override
  State<_NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<_NewSessionDialog> {
  PfBackend _picked = PfBackend.local;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    Widget option(PfBackend b, String icon, String title, String? subtitle) {
      final bool sel = _picked == b;
      return ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: AppIcon(icon),
        title: Text(title),
        subtitle:
            subtitle == null ? null : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: sel ? AppIcon('circle-check', color: theme.colorScheme.primary) : null,
        selected: sel,
        onTap: () => setState(() => _picked = b),
      );
    }

    return AlertDialog(
      title: const Text('新建会话'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          option(PfBackend.local, 'smartphone', '本地', '在这台手机上运行'),
          option(
            PfBackend.remote,
            'monitor',
            '远程',
            widget.hostname.isEmpty ? '家里电脑上的 Pi-Flash' : '电脑 ${widget.hostname}',
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(context, _picked), child: const Text('新建')),
      ],
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({required this.icon, this.onTap, this.tooltip});

  final String icon;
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
          child: AppIcon(
            icon,
            size: AppIconSize.action,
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

class _TopIconButton extends StatelessWidget {
  const _TopIconButton({required this.icon, this.onTap, this.tooltip});

  final String icon;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final Widget button = InkWell(
      borderRadius: BorderRadius.circular(PfRadius.rCtrl),
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Center(
          child: AppIcon(
            icon,
            size: AppIconSize.action,
            color: onTap == null ? pf.textFaint : pf.textMuted,
          ),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}
