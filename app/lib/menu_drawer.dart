import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pf_client/pf_client.dart';

import 'app_icon.dart';
import 'pf_theme.dart';
import 'remote_controller.dart';

/// APP 右侧抽屉菜单（docs/设计/UI设计/010-app-菜单-原型.html 定稿）。
///
/// 三段结构：
/// 1. 手机 | 桌面 切换栏（只切视图，两个后端并行）
/// 2. 面板内容区：tab1 项目/会话面板（控制栏 + 会话列表，列表方式三选）
/// 3. 底部 tab 栏（项目/会话、消息占位 disabled）+ 设置钮
class AppMenuDrawer extends StatefulWidget {
  const AppMenuDrawer({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    this.onClose,
  });

  final RemoteController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback? onClose;

  @override
  State<AppMenuDrawer> createState() => _AppMenuDrawerState();
}

enum _ListMode { grouped, flat, marked }

// 组件尺寸（原型 010-app-菜单-原型.html 实测值）
const double _kDrawerWidth = 330;
const double _kRowH = 48;
const double _kCtrlH = 44;
const double _kCtrlBtnH = 40;
const double _kIconBtn = 40;
const double _kListMenuW = 204;
const double _kRowBarRadius = 4;

class _AppMenuDrawerState extends State<AppMenuDrawer> {
  final TextEditingController _q = TextEditingController();
  final FocusNode _qFocus = FocusNode();
  _ListMode _mode = _ListMode.flat;
  bool _searchOpen = false;
  bool _lmenuOpen = false;
  final Set<String> _collapsed = <String>{};

  RemoteController get c => widget.controller;

  @override
  void dispose() {
    _q.dispose();
    _qFocus.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  List<PfSessionSummary> _sessions() => c.isLocal ? c.localSessions : c.remoteSessions;

  String get _modeIcon => switch (_mode) {
        _ListMode.grouped => 'icon-folder-list',
        _ListMode.flat => 'icon-flat',
        _ListMode.marked => 'bookmark',
      };

  Future<void> _newSession() async {
    if (!c.isReady) {
      _toast('连接中，稍候再试');
      return;
    }
    widget.onClose?.call();
    await c.newSession(backend: c.backend);
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) _q.clear();
    });
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _qFocus.requestFocus();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final bool remoteEnabled = c.pairing != null;
    return Drawer(
      width: _kDrawerWidth,
      elevation: 0,
      backgroundColor: pf.nav,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: pf.border)),
        ),
        child: SafeArea(
          child: Column(
            children: <Widget>[
              _buildSeg(pf, remoteEnabled),
              Expanded(
                child: Stack(
                  children: <Widget>[
                    Positioned.fill(child: _buildSessionPanel(pf)),
                    if (_lmenuOpen) ...<Widget>[
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () => setState(() => _lmenuOpen = false),
                        ),
                      ),
                      Positioned(top: 52, right: PfSpace.sp5, child: _buildListMenu(pf)),
                    ],
                  ],
                ),
              ),
              _buildTabs(pf),
            ],
          ),
        ),
      ),
    );
  }

  // ── ① 手机 | 桌面 切换栏 ──
  Widget _buildSeg(PfColors pf, bool remoteEnabled) {
    Widget segBtn({
      required String icon,
      required String label,
      required bool active,
      required bool enabled,
      required VoidCallback onTap,
      String? tip,
    }) {
      final Color fg = !enabled ? pf.textSoft : (active ? pf.text : pf.textMuted);
      final Widget body = Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AppIcon(icon, size: 18, color: fg),
            const SizedBox(width: PfSpace.sp3),
            Text(
              label,
              style: TextStyle(
                fontSize: PfText.code,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                color: fg,
              ),
            ),
          ],
        ),
      );
      final Widget btn = _TapArea(
        color: active ? pf.bgSelected : pf.bgPanel,
        highlight: pf.bgHover,
        onTap: enabled && !active ? onTap : null,
        child: body,
      );
      return Expanded(child: tip == null ? btn : Tooltip(message: tip, child: btn));
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(PfSpace.sp6, PfSpace.sp6, PfSpace.sp6, 0),
      height: 40,
      decoration: BoxDecoration(
        color: pf.bgPanel,
        border: Border.all(color: pf.border),
        borderRadius: BorderRadius.circular(PfRadius.rCtrl),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: <Widget>[
          segBtn(
            icon: 'smartphone',
            label: '手机',
            active: c.isLocal,
            enabled: true,
            onTap: () => c.switchBackend(PfBackend.local),
          ),
          segBtn(
            icon: 'monitor',
            label: '桌面',
            active: !c.isLocal,
            enabled: remoteEnabled,
            onTap: () => c.switchBackend(PfBackend.remote),
            tip: remoteEnabled ? null : '未扫码配对',
          ),
        ],
      ),
    );
  }

  // ── ② 项目/会话面板 ──
  Widget _buildSessionPanel(PfColors pf) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(PfSpace.sp5, PfSpace.sp4, PfSpace.sp5, 0),
          child: Column(
            children: <Widget>[
              SizedBox(
                height: _kCtrlH,
                child: Row(
                  children: <Widget>[
                    _CtrlBtn(
                      icon: 'icon-new-chat',
                      iconSize: 19,
                      label: '会话',
                      onTap: _newSession,
                    ),
                    _CtrlBtn(
                      icon: 'icon-project',
                      label: '项目',
                      onTap: () => _toast('项目选择器暂未实现'),
                    ),
                    const _CtrlBtn(icon: 'calendar-clock', label: '任务'),
                    const Spacer(),
                    SizedBox(
                      width: _kIconBtn * 2 - 5,
                      height: _kIconBtn,
                      child: Stack(
                        children: <Widget>[
                          Positioned(
                            left: 0,
                            top: 0,
                            child: _IconBtn(
                              icon: 'search',
                              tooltip: '搜索',
                              onTap: _toggleSearch,
                            ),
                          ),
                          Positioned(
                            left: _kIconBtn - 5,
                            top: 0,
                            child: _IconBtn(
                              icon: _modeIcon,
                              tooltip: '列表方式',
                              onTap: () => setState(() => _lmenuOpen = !_lmenuOpen),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_searchOpen)
                Padding(
                  padding: const EdgeInsets.only(top: PfSpace.sp2),
                  child: Container(
                    height: _kCtrlBtnH,
                    padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp6),
                    decoration: BoxDecoration(
                      color: pf.bgPanel,
                      borderRadius: BorderRadius.circular(PfRadius.rInline),
                    ),
                    child: Row(
                      children: <Widget>[
                        AppIcon('search', size: 18, color: pf.textFaint),
                        const SizedBox(width: PfSpace.sp4),
                        Expanded(
                          child: TextField(
                            controller: _q,
                            focusNode: _qFocus,
                            onChanged: (_) => setState(() {}),
                            textAlignVertical: TextAlignVertical.center,
                            style: TextStyle(fontSize: PfText.small, color: pf.text),
                            cursorColor: pf.accent,
                            decoration: InputDecoration(
                              hintText: '搜索会话',
                              hintStyle: TextStyle(
                                fontSize: PfText.small,
                                color: pf.textFaint,
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(child: _buildList(pf)),
      ],
    );
  }

  Widget _buildListMenu(PfColors pf) {
    const List<(_ListMode, String, String)> items = <(_ListMode, String, String)>[
      (_ListMode.grouped, 'icon-folder-list', '项目分组列表'),
      (_ListMode.flat, 'icon-flat', '最近会话列表'),
      (_ListMode.marked, 'bookmark', '标记会话列表'),
    ];
    return Container(
      width: _kListMenuW,
      decoration: BoxDecoration(
        color: pf.bg,
        border: Border.all(color: pf.border),
        borderRadius: BorderRadius.circular(PfRadius.rMenu),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: pf.text.withValues(alpha: 0.16),
            blurRadius: 34,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.all(PfSpace.sp2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final (mode, icon, label) in items)
            _TapArea(
              onTap: () => setState(() {
                _mode = mode;
                _lmenuOpen = false;
              }),
              highlight: pf.bgHover,
              borderRadius: BorderRadius.circular(PfRadius.rInline),
              color: _mode == mode ? pf.bgSelected : Colors.transparent,
              child: SizedBox(
                height: 44,
                child: Padding(
                  padding: const EdgeInsets.only(left: PfSpace.sp6, right: PfSpace.sp5),
                  child: Row(
                    children: <Widget>[
                      AppIcon(icon, size: 18, color: pf.textDim),
                      const SizedBox(width: PfSpace.sp5),
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(fontSize: PfText.small, color: pf.text),
                        ),
                      ),
                      if (_mode == mode) AppIcon('check', size: 16, color: pf.text),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildList(PfColors pf) {
    final String q = _q.text.trim().toLowerCase();
    final PfBackend backend = c.backend;
    final List<PfSessionSummary> all = _sessions();
    List<PfSessionSummary> pool = all;
    if (_mode == _ListMode.marked) {
      // 契约暂无「标记」字段，标记列表按置顶（收藏）会话展示
      pool = all.where((s) => s.pinned).toList();
    }
    final List<PfSessionSummary> match = pool
        .where((s) => q.isEmpty || _matches(s, q))
        .toList(growable: false);

    final List<Widget> rows = <Widget>[];
    if (_mode == _ListMode.grouped && q.isEmpty) {
      final List<PfSessionSummary> pins =
          match.where((s) => s.pinned).toList(growable: false);
      if (pins.isNotEmpty) {
        rows.add(const _PinnedHeader());
        rows.addAll(pins.map((s) => _sessionRow(pf, s, backend)));
      }
      final Map<String, List<PfSessionSummary>> groups =
          <String, List<PfSessionSummary>>{};
      for (final PfSessionSummary s in match) {
        if (s.pinned) continue;
        groups.putIfAbsent(_projectKey(s), () => <PfSessionSummary>[]).add(s);
      }
      final String activeProject = _activeProject(all);
      for (final MapEntry<String, List<PfSessionSummary>> g in groups.entries) {
        final bool collapsed = _collapsed.contains(g.key);
        rows.add(
          _ProjectRow(
            name: _projectLabel(g.key),
            expanded: !collapsed,
            active: g.key == activeProject,
            onTap: () => setState(() {
              if (collapsed) {
                _collapsed.remove(g.key);
              } else {
                _collapsed.add(g.key);
              }
            }),
            onPlus: _newSession,
          ),
        );
        if (!collapsed) {
          rows.addAll(g.value.map((s) => _sessionRow(pf, s, backend)));
        }
      }
    } else {
      final List<PfSessionSummary> pins =
          match.where((s) => s.pinned).toList(growable: false);
      final List<PfSessionSummary> rest =
          match.where((s) => !s.pinned).toList(growable: false);
      rows.addAll(pins.map((s) => _sessionRow(pf, s, backend)));
      rows.addAll(rest.map((s) => _sessionRow(pf, s, backend)));
    }

    if (rows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: PfSpace.sp7),
        children: <Widget>[
          Column(
            children: <Widget>[
              AppIcon('messages-square', size: AppIconSize.display, color: pf.textFaint),
              const SizedBox(height: PfSpace.sp5),
              Text(
                '无匹配会话',
                style: TextStyle(fontSize: PfText.micro, color: pf.textSoft),
              ),
            ],
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(PfSpace.sp5, PfSpace.sp3, PfSpace.sp5, PfSpace.sp5),
      children: rows,
    );
  }

  bool _matches(PfSessionSummary s, String q) {
    final String title = s.displayTitle.toLowerCase();
    final String preview = s.preview.toLowerCase();
    final String project = _projectLabel(_projectKey(s)).toLowerCase();
    return title.contains(q) || preview.contains(q) || project.contains(q);
  }

  Widget _sessionRow(PfColors pf, PfSessionSummary s, PfBackend backend) {
    final bool selected = c.backend == backend && s.key == c.activeKey;
    final String t = s.displayTitle.trim();
    return _SessionRow(
      title: t.isEmpty ? '（空会话）' : t,
      time: _fmtAgo(s.modifiedMs),
      running: s.running,
      unread: s.unread,
      selected: selected,
      onTap: () {
        widget.onClose?.call();
        unawaited(c.openSession(s.key, backend: backend));
      },
    );
  }

  String _projectKey(PfSessionSummary s) => s.cwd.trim();

  String _projectLabel(String cwd) {
    final String s = cwd.replaceAll(RegExp(r'[\\/]+$'), '');
    if (s.isEmpty) return '默认';
    final List<String> parts = s.split(RegExp(r'[\\/]'));
    final String last = parts.isEmpty ? '' : parts.last;
    return last.isEmpty ? s : last;
  }

  String _activeProject(List<PfSessionSummary> sessions) {
    if (c.activeKey.isEmpty) return '';
    for (final PfSessionSummary s in sessions) {
      if (s.key == c.activeKey) return _projectKey(s);
    }
    return '';
  }

  // ── ③ 底部 tab 栏 ──
  Widget _buildTabs(PfColors pf) {
    return Container(
      height: 40,
      color: pf.chrome,
      padding: const EdgeInsets.only(left: PfSpace.sp6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _TabBtn(
            icon: 'icon-project',
            active: true,
            tooltip: '项目/会话',
            onTap: () {},
          ),
          const SizedBox(width: PfSpace.sp1),
          const _TabBtn(icon: 'mail', tooltip: '消息'),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: _TapArea(
                onTap: widget.onOpenSettings,
                highlight: pf.bgHover,
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(
                  width: 30,
                  height: 30,
                  child: Center(
                    child: AppIcon('sliders-horizontal', size: 18, color: pf.textMuted),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _fmtAgo(int ms) {
  if (ms <= 0) return '';
  final int diff = DateTime.now().millisecondsSinceEpoch - ms;
  if (diff < 60 * 1000) return '刚刚';
  final int m = diff ~/ (60 * 1000);
  if (m < 60) return '$m分钟';
  final int h = m ~/ 60;
  if (h < 24) return '$h小时';
  final int d = h ~/ 24;
  if (d == 1) return '昨天';
  if (d < 30) return '$d天';
  final DateTime dt = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${dt.month}-${dt.day}';
}

/// 按下反馈容器（手机端只有 click 反应，无 hover）：Material + InkWell，
/// 高亮色由调用方传入。
class _TapArea extends StatelessWidget {
  const _TapArea({
    required this.child,
    this.onTap,
    this.highlight,
    this.borderRadius,
    this.color,
  });

  final Widget child;
  final VoidCallback? onTap;
  final Color? highlight;
  final BorderRadius? borderRadius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color ?? Colors.transparent,
      borderRadius: borderRadius,
      clipBehavior: borderRadius == null ? Clip.none : Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: borderRadius,
        splashFactory: NoSplash.splashFactory,
        highlightColor: highlight ?? Colors.transparent,
        child: child,
      ),
    );
  }
}

class _CtrlBtn extends StatelessWidget {
  const _CtrlBtn({
    required this.icon,
    required this.label,
    this.iconSize = 18,
    this.onTap,
  });

  final String icon;
  final String label;
  final double iconSize;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final bool enabled = onTap != null;
    final Color fg = enabled ? pf.textMuted : pf.textSoft;
    final Widget content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AppIcon(icon, size: iconSize, color: fg),
          const SizedBox(width: PfSpace.sp3),
          Text(label, style: TextStyle(fontSize: PfText.small, color: fg)),
        ],
      ),
    );
    if (!enabled) return SizedBox(height: _kCtrlBtnH, child: content);
    return _TapArea(
      onTap: onTap,
      highlight: pf.bgHover,
      borderRadius: BorderRadius.circular(PfRadius.rCtrl),
      child: SizedBox(height: _kCtrlBtnH, child: content),
    );
  }
}

class _IconBtn extends StatelessWidget {
  const _IconBtn({required this.icon, this.onTap, this.tooltip});

  final String icon;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final Widget btn = _TapArea(
      onTap: onTap,
      highlight: pf.bgHover,
      borderRadius: BorderRadius.circular(PfRadius.rCtrl),
      child: SizedBox(
        width: _kIconBtn,
        height: _kIconBtn,
        child: Center(
          child: AppIcon(icon, size: AppIconSize.action, color: pf.textMuted),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

class _TabBtn extends StatelessWidget {
  const _TabBtn({required this.icon, required this.tooltip, this.active = false, this.onTap});

  final String icon;
  final String tooltip;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final bool enabled = onTap != null;
    final Color fg = active ? pf.accent : (enabled ? pf.textMuted : pf.textSoft);
    final Widget inner = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        splashFactory: NoSplash.splashFactory,
        highlightColor: pf.bgHover,
        child: SizedBox(
          width: 46,
          height: 36,
          child: Center(child: AppIcon(icon, size: 18, color: fg)),
        ),
      ),
    );
    final Widget tab = active
        ? SizedBox(
            width: 46,
            height: 36,
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(9)),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: pf.nav,
                  border: Border(
                    left: BorderSide(color: pf.border.withValues(alpha: 0.55)),
                    right: BorderSide(color: pf.border.withValues(alpha: 0.55)),
                    bottom: BorderSide(color: pf.border.withValues(alpha: 0.55)),
                  ),
                ),
                child: inner,
              ),
            ),
          )
        : inner;
    return Tooltip(message: tooltip, child: tab);
  }
}

class _PinnedHeader extends StatelessWidget {
  const _PinnedHeader();

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    return SizedBox(
      height: _kRowH,
      child: Padding(
        padding: const EdgeInsets.only(left: PfSpace.sp1, right: PfSpace.sp5),
        child: Row(
          children: <Widget>[
            AppIcon('folder-bookmark', size: AppIconSize.inline, color: pf.textDim),
            const SizedBox(width: PfSpace.sp4),
            Text(
              '置顶',
              style: TextStyle(
                fontSize: PfText.micro,
                fontWeight: FontWeight.w500,
                color: pf.textDim,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({
    required this.name,
    required this.expanded,
    required this.active,
    required this.onTap,
    required this.onPlus,
  });

  final String name;
  final bool expanded;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: _kRowH,
        child: Padding(
          padding: const EdgeInsets.only(left: PfSpace.sp1),
          child: Row(
            children: <Widget>[
              AppIcon(
                expanded ? 'folder-open' : 'folder',
                size: AppIconSize.inline,
                color: pf.textDim,
              ),
              const SizedBox(width: PfSpace.sp4),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: PfText.micro,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? pf.accent : pf.textDim,
                  ),
                ),
              ),
              const SizedBox(width: PfSpace.sp4),
              _TapArea(
                onTap: onPlus,
                highlight: pf.bgHover,
                borderRadius: BorderRadius.circular(PfRadius.rCtrl),
                child: SizedBox(
                  width: 26,
                  height: 26,
                  child: Center(
                    child: AppIcon('icon-new-chat', size: AppIconSize.inline, color: pf.textDim),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SessionRow extends StatefulWidget {
  const _SessionRow({
    required this.title,
    required this.time,
    required this.running,
    required this.unread,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String time;
  final bool running;
  final bool unread;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SessionRow> createState() => _SessionRowState();
}

class _SessionRowState extends State<_SessionRow> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final bool showBar = widget.selected || _pressed;
    final Widget slot;
    if (widget.running) {
      slot = SizedBox(
        width: 12,
        height: 12,
        child: CircularProgressIndicator(strokeWidth: 2, color: pf.accent),
      );
    } else if (widget.unread) {
      slot = Container(
        width: 7,
        height: 7,
        decoration: const BoxDecoration(color: PfColors.notice, shape: BoxShape.circle),
      );
    } else {
      slot = const SizedBox.shrink();
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: widget.onTap,
      child: SizedBox(
        height: _kRowH,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            if (showBar)
              Positioned(
                left: -4,
                right: -4,
                top: 1,
                bottom: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: pf.text.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(_kRowBarRadius),
                    border: widget.selected ? Border.all(color: pf.accent) : null,
                  ),
                ),
              ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.only(left: PfSpace.sp1, right: PfSpace.sp5),
                child: Row(
                  children: <Widget>[
                    SizedBox(width: 15, child: Center(child: slot)),
                    const SizedBox(width: PfSpace.sp4),
                    Expanded(
                      child: _FadingTitle(
                        text: widget.title,
                        style: TextStyle(fontSize: PfText.micro, color: pf.text),
                      ),
                    ),
                    const SizedBox(width: PfSpace.sp4),
                    SizedBox(
                      width: 38,
                      child: Text(
                        widget.time,
                        maxLines: 1,
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: PfText.caption, color: pf.textFaint),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单行标题：量宽确认溢出才挂尾部 24px 渐隐（对齐桌面 psp session_title_overflows）。
class _FadingTitle extends StatelessWidget {
  const _FadingTitle({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final Widget child = Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
      style: style,
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints cs) {
        final TextPainter tp = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: 1,
          textDirection: TextDirection.ltr,
        )..layout();
        final bool over = tp.width > cs.maxWidth;
        tp.dispose();
        if (!over) return child;
        final double w = cs.maxWidth;
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (Rect bounds) => LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: <Color>[pf.text, pf.text, pf.text.withValues(alpha: 0)],
            stops: <double>[0, (w - 24) / w, 1],
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}
