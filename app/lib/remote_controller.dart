import 'dart:async';

import 'package:flutter/foundation.dart';

import 'pf_env.dart';
import 'package:pf_client/pf_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_engine.dart';

/// 调试期免配对默认值：debug 构建且没有已保存配对时，自动用这组凭据连本地假 PF
/// （宿主机起 relay 19876 + fake-pf-host）。可用 --dart-define=PF_DEV_RELAY=... 覆盖；
/// release 构建不使用。
const String kDevRelay = String.fromEnvironment(
  'PF_DEV_RELAY',
  defaultValue: 'ws://10.0.2.2:19876/ws',
);
const String kDevCode = String.fromEnvironment(
  'PF_DEV_CODE',
  defaultValue: 'testcode_0123456789abcdef',
);
const String kDevPassword = String.fromEnvironment(
  'PF_DEV_PASSWORD',
  defaultValue: 'testpassword_0123456789abcdef',
);

/// 配对信息（中继地址 + 会话码 + 口令 + 设备名）。
class Pairing {
  const Pairing({
    required this.relay,
    required this.code,
    required this.password,
    this.deviceName = 'PiFlash Phone',
  });

  final String relay;
  final String code;
  final String password;
  final String deviceName;

  Pairing copyWith({
    String? relay,
    String? code,
    String? password,
    String? deviceName,
  }) =>
      Pairing(
        relay: relay ?? this.relay,
        code: code ?? this.code,
        password: password ?? this.password,
        deviceName: deviceName ?? this.deviceName,
      );
}

class PairingStore {
  static const _kRelay = 'pf_relay';
  static const _kCode = 'pf_code';
  static const _kPassword = 'pf_password';
  static const _kDevice = 'pf_device';

  Future<Pairing?> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? code = prefs.getString(_kCode);
    final String? password = prefs.getString(_kPassword);
    if (code == null || code.isEmpty || password == null || password.isEmpty) {
      return null;
    }
    return Pairing(
      relay: prefs.getString(_kRelay) ?? pfDefaultRelay,
      code: code,
      password: password,
      deviceName: prefs.getString(_kDevice) ?? 'PiFlash Phone',
    );
  }

  Future<void> save(Pairing p) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRelay, p.relay);
    await prefs.setString(_kCode, p.code);
    await prefs.setString(_kPassword, p.password);
    await prefs.setString(_kDevice, p.deviceName);
  }

  Future<void> clear() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    for (final String k in <String>[_kRelay, _kCode, _kPassword, _kDevice]) {
      await prefs.remove(k);
    }
  }
}

/// 连接后端：远程 PF（经中继）或本地引擎（手机内 pi）。
enum PfBackend { remote, local }

/// 单个后端的连接槽（远程、本地各一份，互不影响）。
class _Slot {
  _Slot(this.kind);

  final PfBackend kind;
  PfClient? client;
  PfConnectionStatus status = PfConnectionStatus.disconnected;
  List<PfSessionSummary> sessions = <PfSessionSummary>[];
  bool loadingSessions = false;
  String activeKey = '';
  PfSnapshot? snapshot;
  String? authMessage;

  StreamSubscription<PfConnectionStatus>? statusSub;
  StreamSubscription<PfSnapshot>? snapSub;
  StreamSubscription<String>? closedSub;
  StreamSubscription<PfAuthFail>? authSub;

  bool get ready => status == PfConnectionStatus.ready;

  Future<void> teardown() async {
    await statusSub?.cancel();
    await snapSub?.cancel();
    await closedSub?.cancel();
    await authSub?.cancel();
    statusSub = null;
    snapSub = null;
    closedSub = null;
    authSub = null;
    final PfClient? c = client;
    client = null;
    status = PfConnectionStatus.disconnected;
    loadingSessions = false;
    if (c != null) {
      try {
        await c.dispose();
      } catch (_) {}
    }
  }
}

/// 连接状态机（包着两个 [PfClient]：远程 + 本地；给 UI 用）。
///
/// 模式是会话属性（docs/本地引擎模式.md §10）：远程会话和本地会话可并存，
/// 当前「活动槽」决定对话页显示哪个后端的会话快照。
class RemoteController extends ChangeNotifier {
  RemoteController({PairingStore? store, LocalEngine? localEngine})
      : _store = store ?? PairingStore(),
        _local = localEngine ?? LocalEngine();

  final PairingStore _store;
  final LocalEngine _local;
  final StreamController<String> _toasts = StreamController<String>.broadcast();

  final _Slot _localSlot = _Slot(PfBackend.local);
  final _Slot _remoteSlot = _Slot(PfBackend.remote);

  /// 当前活动后端（默认本地；点会话时跟着该会话的后端走）。
  PfBackend activeBackend = PfBackend.local;

  Pairing? pairing;

  _Slot get _slot => activeBackend == PfBackend.local ? _localSlot : _remoteSlot;
  _Slot _slotOf(PfBackend b) => b == PfBackend.local ? _localSlot : _remoteSlot;

  /// 当前活动后端的连接状态。
  PfConnectionStatus get status => _slot.status;

  /// 当前活动后端的会话列表。
  List<PfSessionSummary> get activeSessions => _slot.sessions;

  String get activeKey => _slot.activeKey;
  PfSnapshot? get snapshot => _slot.snapshot;

  /// 本地会话（抽屉「本地」分组，按修改时间倒序）。
  List<PfSessionSummary> get localSessions => _sorted(_localSlot.sessions);

  /// 远程会话（抽屉「远程」分组，按修改时间倒序）。
  List<PfSessionSummary> get remoteSessions => _sorted(_remoteSlot.sessions);

  static List<PfSessionSummary> _sorted(List<PfSessionSummary> src) {
    final List<PfSessionSummary> out = List<PfSessionSummary>.of(src);
    out.sort((PfSessionSummary a, PfSessionSummary b) =>
        b.modifiedMs.compareTo(a.modifiedMs));
    return out;
  }

  /// 当前后端。
  PfBackend get backend => activeBackend;
  bool get isLocal => activeBackend == PfBackend.local;

  /// 菜单「手机 | 桌面」切换栏：只切视图（两后端并行、各槽状态保留）。
  /// 桌面未扫码配对前不可切过去。
  void switchBackend(PfBackend b) {
    if (b == PfBackend.remote && pairing == null) return;
    if (activeBackend == b) return;
    activeBackend = b;
    notifyListeners();
    final _Slot slot = _slotOf(b);
    if (slot.ready) unawaited(_refreshSessionsOf(slot));
  }

  /// 本地引擎安装/启动进度（UI 展示「正在准备引擎…」）。
  double? get localProgress => _local.progress;
  bool get localBusy => _local.installing || _local.starting;
  String? get localError => _local.error;

  /// 启动初始化是否完成（完成前显示启动页：黑屏 + PF logo）
  bool booted = false;

  /// 控制器已销毁（异步重试循环要停）
  bool _disposed = false;

  /// 本地引擎始终可用（手机本机模式），所以配不再决定能不能进主页。
  bool get configured => true;
  bool get isReady => _slot.ready;
  bool get localReady => _localSlot.ready;
  bool get remoteReady => _remoteSlot.ready;
  PfServerInfo? get server => _slot.client?.server;
  PfServerInfo? get remoteServer => _remoteSlot.client?.server;
  Stream<String> get toasts => _toasts.stream;

  /// 当前后端是否正在拉会话列表（就绪后、列表回来前 UI 保持加载态，不闪空态）。
  bool get loadingSessions => _slot.loadingSessions;

  String? get authMessage => _remoteSlot.authMessage;

  /// 启动页最短展示（对齐桌面 startup.rs MIN_SPLASH = 500ms）。
  static const Duration _minSplash = Duration(milliseconds: 500);

  Future<void> init() async {
    final Stopwatch sw = Stopwatch()..start();
    try {
      // dev 远程专用模式（集成测试）：只连假 PF，不启本地引擎
      final bool devRemoteOnly = pfIsDevEnv && pfDevUseRemote;
      Pairing? p = await _store.load();
      if (p == null && devRemoteOnly) {
        p = const Pairing(relay: kDevRelay, code: kDevCode, password: kDevPassword);
      }
      if (devRemoteOnly) activeBackend = PfBackend.remote;
      if (p != null) {
        pairing = p;
        unawaited(_connectRemote(p));
      }
      // 本地引擎始终在后台连（手机模式是主路线）；dev 远程专用模式除外
      if (!devRemoteOnly) {
        unawaited(_connectLocal());
      }
    } finally {
      final int remain = _minSplash.inMilliseconds - sw.elapsedMilliseconds;
      if (remain > 0) {
        await Future<void>.delayed(Duration(milliseconds: remain));
      }
      booted = true;
      notifyListeners();
    }
  }

  /// 配对并连远程（配对设置页提交）。[save]=false 用于启动恢复，不重复写盘。
  Future<void> connect(Pairing p, {bool save = true}) async {
    pairing = p;
    if (save) await _store.save(p);
    activeBackend = PfBackend.remote;
    await _connectRemote(p);
  }

  Future<void> _connectRemote(Pairing p) async {
    await _remoteSlot.teardown();
    _remoteSlot.authMessage = null;
    _remoteSlot.sessions = <PfSessionSummary>[];
    _remoteSlot.activeKey = '';
    _remoteSlot.snapshot = null;
    final PfClient client = PfClient(
      relay: _normalizeRelay(p.relay),
      code: p.code.trim(),
      password: p.password.trim(),
      deviceName:
          p.deviceName.trim().isEmpty ? 'PiFlash Phone' : p.deviceName.trim(),
      platform: defaultTargetPlatform.name,
    );
    _remoteSlot.client = client;
    _remoteSlot.statusSub =
        client.statusStream.listen((PfConnectionStatus s) => _onStatus(_remoteSlot, s));
    _remoteSlot.snapSub =
        client.snapshots.listen((PfSnapshot s) => _onSnapshot(_remoteSlot, s));
    _remoteSlot.closedSub =
        client.closedSessions.listen((String k) => _onClosed(_remoteSlot, k));
    _remoteSlot.authSub =
        client.authFailures.listen((PfAuthFail f) => _onAuthFail(_remoteSlot, f));
    _remoteSlot.status = PfConnectionStatus.disconnected;
    notifyListeners();
    client.connect();
  }

  /// 连本地引擎：装 runtime → 起 EngineService → 拿 bridge.json → 用 PfClient 连
  /// ws://127.0.0.1（契约 v0 同一套，UI 无感）。
  Future<void> _connectLocal() async {
    await _localSlot.teardown();
    _localSlot.authMessage = null;
    _localSlot.sessions = <PfSessionSummary>[];
    _localSlot.activeKey = '';
    _localSlot.snapshot = null;
    _localSlot.status = PfConnectionStatus.disconnected;
    notifyListeners();
    LocalBridgeInfo? bi = await _local.ensure();
    while (bi == null && !_disposed) {
      // 引擎拉起慢/崩溃重拉：隔 2s 重试，不自暴自弃停在转圈
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_disposed) return;
      bi = await _local.ensure();
    }
    if (bi == null) {
      _localSlot.status = PfConnectionStatus.disconnected;
      notifyListeners();
      return;
    }
    final PfClient client = PfClient(
      relay: bi.relay,
      code: LocalBridgeInfo.code,
      password: bi.token,
      deviceName: 'This phone',
      platform: defaultTargetPlatform.name,
      connectTimeout: const Duration(seconds: 3),
      handshakeTimeout: const Duration(seconds: 10),
      minBackoff: const Duration(milliseconds: 500),
    );
    _localSlot.client = client;
    _localSlot.statusSub = client.statusStream
        .listen((PfConnectionStatus s) => _onStatus(_localSlot, s));
    _localSlot.snapSub =
        client.snapshots.listen((PfSnapshot s) => _onSnapshot(_localSlot, s));
    _localSlot.closedSub =
        client.closedSessions.listen((String k) => _onClosed(_localSlot, k));
    _localSlot.status = PfConnectionStatus.disconnected;
    notifyListeners();
    client.connect();
  }

  String _normalizeRelay(String relay) {
    final String r = relay.trim();
    if (r.startsWith('ws://') || r.startsWith('wss://')) return r;
    return 'wss://$r/ws';
  }

  /// 修改口令（认证失败时用；连接保持，立刻重发 hello）。
  void updatePassword(String password) {
    final Pairing? p = pairing;
    final PfClient? c = _remoteSlot.client;
    if (p == null || c == null) return;
    pairing = p.copyWith(password: password);
    _store.save(pairing!);
    _remoteSlot.authMessage = null;
    c.updatePassword(password.trim());
    notifyListeners();
  }

  /// 断开并忘掉远程配对（本地引擎不受影响）。
  Future<void> forgetPairing() async {
    await _remoteSlot.teardown();
    pairing = null;
    _remoteSlot.authMessage = null;
    _remoteSlot.sessions = <PfSessionSummary>[];
    _remoteSlot.activeKey = '';
    _remoteSlot.snapshot = null;
    if (activeBackend == PfBackend.remote) activeBackend = PfBackend.local;
    await _store.clear();
    if (!_toasts.isClosed) _toasts.add('已清除配对信息');
    notifyListeners();
  }

  void _onStatus(_Slot slot, PfConnectionStatus s) {
    slot.status = s;
    if (s == PfConnectionStatus.ready) {
      slot.authMessage = null;
      notifyListeners();
      unawaited(_onReadyReconnected(slot));
    } else {
      // 断开时保留最后一份快照（陈旧消息仍可看），恢复后自动重订阅刷新
      notifyListeners();
    }
  }

  /// 连上（含断线重连）后：刷新该后端会话列表 + 自动重订阅它打开的会话。
  Future<void> _onReadyReconnected(_Slot slot) async {
    await _refreshSessionsOf(slot);
    final PfClient? c = slot.client;
    if (c == null || !c.isReady) return;
    final String key = slot.activeKey;
    if (key.isEmpty) return;
    try {
      final PfSnapshot snap = await c.subscribe(key);
      if (!identical(slot.client, c)) return;
      slot.activeKey = snap.key.isNotEmpty ? snap.key : key;
      slot.snapshot = snap;
      notifyListeners();
    } on PfRemoteError catch (e) {
      if (e.code == PfErrorCodes.notLoaded) {
        await openSession(key, backend: slot.kind);
      }
    } catch (_) {}
  }

  /// APP 回到前台：不等退避计时器，立刻重连（Android 后台会挂起网络）。
  void onAppResumed() {
    _localSlot.client?.reconnectNow();
    _remoteSlot.client?.reconnectNow();
  }

  void _onAuthFail(_Slot slot, PfAuthFail fail) {
    final String msg;
    switch (fail.code) {
      case PfErrorCodes.badPassword:
        msg = '口令错误，请检查后重试';
      case PfErrorCodes.throttled:
        final int? ms = fail.retryAfterMs;
        msg = ms != null && ms > 0
            ? '口令错误次数过多，${(ms / 1000).ceil()} 秒后再试'
            : '口令错误次数过多，请稍后再试';
      case PfErrorCodes.unsupportedVersion:
        msg = '协议版本不兼容（APP 过旧或 PF 过旧）';
      default:
        msg = fail.message.isEmpty ? '认证失败（${fail.code}）' : fail.message;
    }
    slot.authMessage = msg;
    notifyListeners();
  }

  void _onSnapshot(_Slot slot, PfSnapshot s) {
    if (slot.activeKey.isNotEmpty && s.key != slot.activeKey) {
      // draft → 文件 的池键迁移：同步更新
      slot.activeKey = s.key;
    }
    final PfSnapshot? prev = slot.snapshot;
    slot.snapshot = s;
    if (slot.activeKey.isEmpty) slot.activeKey = s.key;
    // 列表跟着消息走：消息数变了（新会话落盘/一轮回复结束）就刷一次，否则侧栏不更新
    final bool countChanged = prev == null || prev.messageCount != s.messageCount;
    final bool turnedIdle = prev != null && prev.running && !s.running;
    if (countChanged || turnedIdle) unawaited(_refreshSessionsOf(slot, autoOpen: false));
    notifyListeners();
  }

  void _onClosed(_Slot slot, String key) {
    if (key == slot.activeKey || key == slot.snapshot?.key) {
      slot.snapshot = null;
      notifyListeners();
    }
  }

  /// 刷新两个后端的会话列表（抽屉下拉/刷新钮用）。
  Future<void> refreshSessions() async {
    await Future.wait(<Future<void>>[
      _refreshSessionsOf(_localSlot),
      _refreshSessionsOf(_remoteSlot),
    ]);
  }

  Future<void> _refreshSessionsOf(_Slot slot, {bool autoOpen = true}) async {
    final PfClient? c = slot.client;
    if (c == null || !c.isReady) return;
    slot.loadingSessions = true;
    notifyListeners();
    try {
      final PfSessionsList list = await c.listSessions();
      slot.sessions = list.sessions;
      if (autoOpen && activeBackend == slot.kind && slot.activeKey.isEmpty) {
        final String want = list.activeKey.isNotEmpty
            ? list.activeKey
            : (slot.sessions.isNotEmpty ? slot.sessions.first.key : '');
        if (want.isNotEmpty) {
          await openSession(want, backend: slot.kind);
          return;
        }
      }
    } on PfRemoteError catch (e) {
      if (!_isNetworkError(e.code)) {
        _toast('刷新会话失败：${e.message}');
      }
    } catch (_) {
      // 网络抖动不刷屏：重连成功后会自动再刷
    } finally {
      slot.loadingSessions = false;
      notifyListeners();
    }
  }

  PfBackend? _backendOfKey(String key) {
    if (_localSlot.sessions.any((PfSessionSummary s) => s.key == key)) {
      return PfBackend.local;
    }
    if (_remoteSlot.sessions.any((PfSessionSummary s) => s.key == key)) {
      return PfBackend.remote;
    }
    return null;
  }

  Future<void> openSession(String key, {PfBackend? backend}) async {
    final PfBackend b = backend ?? _backendOfKey(key) ?? activeBackend;
    final _Slot slot = _slotOf(b);
    final PfClient? c = slot.client;
    if (c == null || !c.isReady) return;
    if (activeBackend != b) {
      activeBackend = b;
      notifyListeners();
    }
    try {
      final PfSnapshot first = await c.openSession(key);
      final PfSnapshot snap = await c.subscribe(key);
      slot.activeKey = snap.key.isNotEmpty ? snap.key : key;
      slot.snapshot = snap.key.isNotEmpty ? snap : first;
      slot.authMessage = null;
      notifyListeners();
    } on PfRemoteError catch (e) {
      if (!_isNetworkError(e.code)) _toast('打开会话失败：${e.message}');
    } catch (_) {}
  }

  /// 新建会话。默认用当前后端；从选择弹窗进来时显式传 backend。
  Future<void> newSession({PfBackend? backend}) async {
    final PfBackend b = backend ?? activeBackend;
    final _Slot slot = _slotOf(b);
    final PfClient? c = slot.client;
    if (c == null || !c.isReady) return;
    if (activeBackend != b) {
      activeBackend = b;
      notifyListeners();
    }
    try {
      final String key = await c.newSession();
      await _refreshSessionsOf(slot, autoOpen: false);
      if (key.isNotEmpty) {
        slot.activeKey = key;
        try {
          final PfSnapshot snap = await c.subscribe(key);
          slot.snapshot = snap;
        } catch (_) {
          slot.snapshot = null;
        }
        notifyListeners();
      }
    } on PfRemoteError catch (e) {
      if (!_isNetworkError(e.code)) _toast('新建会话失败：${e.message}');
    } catch (_) {}
  }

  static bool _isNetworkError(String code) =>
      code == 'disconnected' ||
      code == 'peer_lost' ||
      code == 'closed' ||
      code == PfErrorCodes.unauthenticated;

  /// 返回是否已被对端受理（false 时 UI 保留输入框文字，静默等重连）。
  Future<bool> sendText(String text) async {
    final _Slot slot = _slot;
    final PfClient? c = slot.client;
    final String t = text.trim();
    if (c == null || !c.isReady || t.isEmpty) return false;
    if (slot.activeKey.isEmpty) {
      await newSession(backend: slot.kind);
    }
    final String key = slot.activeKey;
    if (key.isEmpty) return false;
    debugPrint('[pf] send key=$key busy=${slot.snapshot?.busy} text=${t.length}ch');
    try {
      if (slot.snapshot?.busy == true) {
        await c.steer(key, t);
      } else if (slot.snapshot == null) {
        // 草稿会话还没订阅过：先 prompt，PF 会推送 update
        await c.prompt(key, t);
      } else {
        await c.prompt(key, t);
        // prompt 之后进入运行态；立即拉一次快照让 UI 有反馈
        unawaited(_refreshSnapshotSoon(slot, key));
      }
      return true;
    } on PfRemoteError catch (e) {
      // timeout：请求已送到桥接、pi 只是没在 30s 内回（模拟器 ARM 转译常见）——
      // 文字不退回，否则用户会重复发；只有「没送出去」的错误才退回。
      if (e.code == 'timeout') {
        debugPrint('[pf] send timeout (delivered, pi slow): ${e.message}');
        return true;
      }
      debugPrint('[pf] send failed ${e.code}: ${e.message}');
      if (!_isNetworkError(e.code)) _toast('发送失败：${e.message}');
      return false;
    } catch (e) {
      debugPrint('[pf] send error: $e');
      return false;
    }
  }

  Future<void> _refreshSnapshotSoon(_Slot slot, String key) async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final PfClient? c = slot.client;
    if (c == null || !c.isReady) return;
    try {
      final PfSnapshot s = await c.sessionHistory(key);
      if (key == slot.activeKey) {
        slot.snapshot = s;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> abort() async {
    final _Slot slot = _slot;
    final PfClient? c = slot.client;
    if (c == null || !c.isReady || slot.activeKey.isEmpty) return;
    try {
      await c.abort(slot.activeKey);
    } on PfRemoteError catch (e) {
      if (!_isNetworkError(e.code)) _toast('中止失败：${e.message}');
    } catch (_) {}
  }

  void _toast(String msg) {
    if (!_toasts.isClosed) _toasts.add(msg);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_teardownAll());
    _toasts.close();
    super.dispose();
  }

  Future<void> _teardownAll() async {
    await _localSlot.teardown();
    await _remoteSlot.teardown();
  }
}
