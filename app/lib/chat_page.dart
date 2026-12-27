import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pf_client/pf_client.dart';

import 'app_icon.dart';
import 'connect_page.dart';
import 'menu_drawer.dart';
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

  void _openPairingSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ConnectPage(controller: c)),
    );
  }

  /// 新建会话：在当前视图的后端（手机/桌面）里建。
  Future<void> _newSession() async {
    if (!c.isReady) return;
    await c.newSession(backend: c.backend);
  }

  void _openSettingsFromDrawer() {
    _scaffoldKey.currentState?.closeEndDrawer();
    _openPairingSettings();
  }

  bool get _online => c.status == PfConnectionStatus.ready;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final PfColors pf = PfColors.of(context);
    final PfSnapshot? snap = c.snapshot;
    final String title = _title(snap);
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: pf.bg,
      endDrawer: AppMenuDrawer(
        controller: c,
        onClose: () => _scaffoldKey.currentState?.closeEndDrawer(),
        onOpenSettings: _openSettingsFromDrawer,
      ),
      drawerScrimColor: Colors.black.withValues(alpha: 0.32),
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

  /// 顶栏：chrome 底；左侧留空 40，标题居中，右侧两杠菜单钮（010 菜单定稿）。
  Widget _buildTopBar(PfColors pf, String title) {
    return Container(
      height: 48,
      color: pf.chrome,
      padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp1),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 40),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp3),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: PfText.heading2,
                    fontWeight: FontWeight.w600,
                    color: pf.text,
                  ),
                ),
              ),
            ),
          ),
          _TwoBarMenuButton(
            onTap: () => _scaffoldKey.currentState?.openEndDrawer(),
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
      if (!_online || c.loadingSessions) {
        // 连接态/列表未回来不打扰用户：静默重连，只给一个无文字的加载指示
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
              Text('还没有会话，新建一个开始', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: _newSession,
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

/// 顶栏菜单钮：两杠 icon（豆包同款，上长下短）。
class _TwoBarMenuButton extends StatelessWidget {
  const _TwoBarMenuButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    return Tooltip(
      message: '打开导航菜单',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(PfRadius.rCtrl),
          splashFactory: NoSplash.splashFactory,
          highlightColor: pf.bgHover,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: SizedBox(
                width: 20,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Container(
                      width: 20,
                      height: 2,
                      decoration: BoxDecoration(
                        color: pf.text,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                    const SizedBox(height: PfSpace.sp3),
                    Container(
                      width: 14,
                      height: 2,
                      decoration: BoxDecoration(
                        color: pf.text,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
