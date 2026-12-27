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

/// 远程连接状态机（包着 [PfClient]，给 UI 用）。
class RemoteController extends ChangeNotifier {
  RemoteController({PairingStore? store, LocalEngine? localEngine})
      : _store = store ?? PairingStore(),
        _local = localEngine ?? LocalEngine();

  final PairingStore _store;
  final LocalEngine _local;
  final StreamController<String> _toasts = StreamController<String>.broadcast();

  Pairing? pairing;
  PfClient? _client;
  PfBackend _backend = PfBackend.remote;
  StreamSubscription<PfConnectionStatus>? _statusSub;
  StreamSubscription<PfSnapshot>? _snapSub;
  StreamSubscription<String>? _closedSub;
  StreamSubscription<PfAuthFail>? _authSub;

  PfConnectionStatus status = PfConnectionStatus.disconnected;
  List<PfSessionSummary> sessions = <PfSessionSummary>[];
  String activeKey = '';
  PfSnapshot? snapshot;
  bool loadingSessions = false;
  String? authMessage;
  String? pairingNote;

  /// 当前后端（远程 / 本地）。
  PfBackend get backend => _backend;
  bool get isLocal => _backend == PfBackend.local;

  /// 本地引擎安装/启动进度（UI 展示「正在准备引擎…」）。
  double? get localProgress => _local.progress;
  bool get localBusy => _local.installing || _local.starting;
  String? get localError => _local.error;

  /// 启动初始化是否完成（完成前显示启动页：黑屏 + PF logo）
  bool booted = false;

  /// 控制器已销毁（异步重试循环要停）
  bool _disposed = false;

  bool get configured => _client != null || isLocal;
  bool get isReady => status == PfConnectionStatus.ready;
  PfServerInfo? get server => _client?.server;
  Stream<String> get toasts => _toasts.stream;

  /// 启动页最短展示（对齐桌面 startup.rs MIN_SPLASH = 500ms）。
  static const Duration _minSplash = Duration(milliseconds: 500);

  Future<void> init() async {
    final Stopwatch sw = Stopwatch()..start();
    try {
      final Pairing? p = await _store.load();
      if (p != null) {
        await connect(p, save: false);
        return;
      }
      if (pfIsDevEnv && pfDevUseRemote) {
        await connect(
          const Pairing(relay: kDevRelay, code: kDevCode, password: kDevPassword),
          save: false,
        );
        return;
      }
      // 没配对：走本地引擎（手机里跑 pi）。不 await：安装要几十秒，让主页显示进度。
      _backend = PfBackend.local;
      unawaited(connectLocal());
    } finally {
      final int remain = _minSplash.inMilliseconds - sw.elapsedMilliseconds;
      if (remain > 0) {
        await Future<void>.delayed(Duration(milliseconds: remain));
      }
      booted = true;
      notifyListeners();
    }
  }

  /// 连接（先拆旧连接）。[save]=false 用于启动恢复，不重复写盘。
  Future<void> connect(Pairing p, {bool save = true}) async {
    _backend = PfBackend.remote;
    await _teardownClient();
    pairing = p;
    pairingNote = null;
    authMessage = null;
    sessions = <PfSessionSummary>[];
    snapshot = null;
    activeKey = '';
    if (save) await _store.save(p);
    final PfClient client = PfClient(
      relay: _normalizeRelay(p.relay),
      code: p.code.trim(),
      password: p.password.trim(),
      deviceName: p.deviceName.trim().isEmpty ? 'PiFlash Phone' : p.deviceName.trim(),
      platform: defaultTargetPlatform.name,
    );
    _client = client;
    _statusSub = client.statusStream.listen(_onStatus);
    _snapSub = client.snapshots.listen(_onSnapshotUpdate);
    _closedSub = client.closedSessions.listen(_onSessionClosed);
    _authSub = client.authFailures.listen(_onAuthFail);
    status = PfConnectionStatus.disconnected;
    notifyListeners();
    client.connect();
  }

  /// 连本地引擎：装 runtime → 起 EngineService → 拿 bridge.json → 用 PfClient 连
  /// ws://127.0.0.1（契约 v0 同一套，UI 无感）。
  Future<void> connectLocal() async {
    _backend = PfBackend.local;
    await _teardownClient();
    pairing = null;
    pairingNote = null;
    authMessage = null;
    sessions = <PfSessionSummary>[];
    snapshot = null;
    activeKey = '';
    status = PfConnectionStatus.disconnected;
    notifyListeners();
    LocalBridgeInfo? bi = await _local.ensure();
    while (bi == null && _backend == PfBackend.local && !_disposed) {
      // 引擎拉起慢/崩溃重拉：隔 2s 重试，不自暴自弃停在转圈
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_backend != PfBackend.local) return;
      bi = await _local.ensure();
    }
    if (bi == null || _backend != PfBackend.local) {
      status = PfConnectionStatus.disconnected;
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
    _client = client;
    _statusSub = client.statusStream.listen(_onStatus);
    _snapSub = client.snapshots.listen(_onSnapshotUpdate);
    _closedSub = client.closedSessions.listen(_onSessionClosed);
    _authSub = client.authFailures.listen(_onAuthFail);
    notifyListeners();
    client.connect();
  }

  /// 切后端：远程优先（有配对就用远程），否则本地。
  Future<void> switchBackend(PfBackend b) async {
    if (b == PfBackend.remote && pairing != null) {
      await connect(pairing!, save: false);
    } else {
      await connectLocal();
    }
  }

  String _normalizeRelay(String relay) {
    final String r = relay.trim();
    if (r.startsWith('ws://') || r.startsWith('wss://')) return r;
    return 'wss://$r/ws';
  }

  /// 修改口令（认证失败时用；连接保持，立刻重发 hello）。
  void updatePassword(String password) {
    final Pairing? p = pairing;
    final PfClient? c = _client;
    if (p == null || c == null) return;
    pairing = p.copyWith(password: password);
    _store.save(pairing!);
    authMessage = null;
    c.updatePassword(password.trim());
    notifyListeners();
  }

  /// 断开并忘掉配对（回到连接页）。
  Future<void> forgetPairing() async {
    await _teardownClient();
    pairing = null;
    sessions = <PfSessionSummary>[];
    snapshot = null;
    activeKey = '';
    status = PfConnectionStatus.disconnected;
    authMessage = null;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove('pf_code');
    await prefs.remove('pf_password');
    await _store.clear();
    if (!_toasts.isClosed) _toasts.add('已清除配对信息');
    notifyListeners();
  }

  Future<void> _teardownClient() async {
    await _statusSub?.cancel();
    await _snapSub?.cancel();
    await _closedSub?.cancel();
    await _authSub?.cancel();
    _statusSub = null;
    _snapSub = null;
    _closedSub = null;
    _authSub = null;
    final PfClient? c = _client;
    _client = null;
    if (c != null) {
      try {
        await c.dispose();
      } catch (_) {}
    }
  }

  void _onStatus(PfConnectionStatus s) {
    status = s;
    if (s == PfConnectionStatus.ready) {
      pairingNote = null;
      authMessage = null;
      notifyListeners();
      unawaited(_onReadyReconnected());
    } else {
      // 断开时保留最后一份快照（陈旧消息仍可看），恢复后自动重订阅刷新
      notifyListeners();
    }
  }

  /// 连上（含断线重连）后：刷新会话列表 + 自动重订阅当前会话。
  Future<void> _onReadyReconnected() async {
    await refreshSessions();
    final PfClient? c = _client;
    if (c == null || !c.isReady) return;
    final String key = activeKey.isNotEmpty ? activeKey : (snapshot?.key ?? '');
    if (key.isEmpty) return;
    try {
      final PfSnapshot snap = await c.subscribe(key);
      if (!identical(_client, c)) return;
      activeKey = snap.key.isNotEmpty ? snap.key : key;
      snapshot = snap;
      notifyListeners();
    } on PfRemoteError catch (e) {
      if (e.code == PfErrorCodes.notLoaded) {
        await openSession(key);
      }
    } catch (_) {}
  }

  /// APP 回到前台：不等退避计时器，立刻重连（Android 后台会挂起网络）。
  void onAppResumed() {
    final PfClient? c = _client;
    if (c == null) return;
    c.reconnectNow();
  }

  void _onAuthFail(PfAuthFail fail) {
    switch (fail.code) {
      case PfErrorCodes.badPassword:
        authMessage = '口令错误，请检查后重试';
      case PfErrorCodes.throttled:
        final int? ms = fail.retryAfterMs;
        authMessage = ms != null && ms > 0
            ? '口令错误次数过多，${(ms / 1000).ceil()} 秒后再试'
            : '口令错误次数过多，请稍后再试';
      case PfErrorCodes.unsupportedVersion:
        authMessage = '协议版本不兼容（APP 过旧或 PF 过旧）';
      default:
        authMessage = fail.message.isEmpty ? '认证失败（${fail.code}）' : fail.message;
    }
    notifyListeners();
  }

  void _onSnapshotUpdate(PfSnapshot s) {
    if (activeKey.isNotEmpty && s.key != activeKey) {
      // draft → 文件 的池键迁移：同步更新
      activeKey = s.key;
    }
    snapshot = s;
    if (activeKey.isEmpty) activeKey = s.key;
    notifyListeners();
  }

  void _onSessionClosed(String key) {
    if (key == activeKey || key == snapshot?.key) {
      snapshot = null;
      notifyListeners();
    }
  }

  Future<void> refreshSessions() async {
    final PfClient? c = _client;
    if (c == null || !c.isReady) return;
    loadingSessions = true;
    notifyListeners();
    try {
      final PfSessionsList list = await c.listSessions();
      sessions = list.sessions;
      if (activeKey.isEmpty) {
        final String want = list.activeKey.isNotEmpty
            ? list.activeKey
            : (sessions.isNotEmpty ? sessions.first.key : '');
        if (want.isNotEmpty) {
          loadingSessions = false;
          notifyListeners();
          await openSession(want);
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
      loadingSessions = false;
      notifyListeners();
    }
  }

  Future<void> openSession(String key) async {
    final PfClient? c = _client;
    if (c == null || !c.isReady) return;
    try {
      final PfSnapshot first = await c.openSession(key);
      final PfSnapshot snap = await c.subscribe(key);
      activeKey = snap.key.isNotEmpty ? snap.key : key;
      snapshot = snap.key.isNotEmpty ? snap : first;
      authMessage = null;
      notifyListeners();
    } on PfRemoteError catch (e) {
      if (!_isNetworkError(e.code)) _toast('打开会话失败：${e.message}');
    } catch (_) {}
  }

  Future<void> newSession() async {
    final PfClient? c = _client;
    if (c == null || !c.isReady) return;
    try {
      final String key = await c.newSession();
      await refreshSessions();
      if (key.isNotEmpty) {
        activeKey = key;
        try {
          final PfSnapshot snap = await c.subscribe(key);
          snapshot = snap;
        } catch (_) {
          snapshot = null;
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

  /// 返回是否已被电脑端受理（false 时 UI 保留输入框文字，静默等重连）。
  Future<bool> sendText(String text) async {
    final PfClient? c = _client;
    final String t = text.trim();
    if (c == null || !c.isReady || t.isEmpty) return false;
    if (activeKey.isEmpty) {
      await newSession();
    }
    final String key = activeKey;
    if (key.isEmpty) return false;
    try {
      if (snapshot?.busy == true) {
        await c.steer(key, t);
      } else if (snapshot == null) {
        // 草稿会话还没订阅过：先 prompt，PF 会推送 update
        await c.prompt(key, t);
      } else {
        await c.prompt(key, t);
        // prompt 之后进入运行态；立即拉一次快照让 UI 有反馈
        unawaited(_refreshSnapshotSoon(key));
      }
      return true;
    } on PfRemoteError catch (e) {
      if (!_isNetworkError(e.code)) _toast('发送失败：${e.message}');
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _refreshSnapshotSoon(String key) async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final PfClient? c = _client;
    if (c == null || !c.isReady) return;
    try {
      final PfSnapshot s = await c.sessionHistory(key);
      if (key == activeKey) {
        snapshot = s;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> abort() async {
    final PfClient? c = _client;
    if (c == null || !c.isReady || activeKey.isEmpty) return;
    try {
      await c.abort(activeKey);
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
    _teardownClient();
    _toasts.close();
    super.dispose();
  }
}
