import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pf_client/pf_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// 远程连接状态机（包着 [PfClient]，给 UI 用）。
class RemoteController extends ChangeNotifier {
  RemoteController({PairingStore? store}) : _store = store ?? PairingStore();

  final PairingStore _store;
  final StreamController<String> _toasts = StreamController<String>.broadcast();

  Pairing? pairing;
  PfClient? _client;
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

  bool get configured => pairing != null && _client != null;
  bool get isReady => status == PfConnectionStatus.ready;
  PfServerInfo? get server => _client?.server;
  Stream<String> get toasts => _toasts.stream;

  Future<void> init() async {
    final Pairing? p = await _store.load();
    if (p == null) return;
    await connect(p, save: false);
  }

  /// 连接（先拆旧连接）。[save]=false 用于启动恢复，不重复写盘。
  Future<void> connect(Pairing p, {bool save = true}) async {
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
      refreshSessions();
    } else {
      if (s == PfConnectionStatus.disconnected) {
        snapshot = null;
      }
      notifyListeners();
    }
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
      _toast('刷新会话失败：${e.message}');
    } catch (e) {
      _toast('刷新会话失败：$e');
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
      _toast('打开会话失败：${e.message}');
    } catch (e) {
      _toast('打开会话失败：$e');
    }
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
      _toast('新建会话失败：${e.message}');
    } catch (e) {
      _toast('新建会话失败：$e');
    }
  }

  Future<void> sendText(String text) async {
    final PfClient? c = _client;
    final String t = text.trim();
    if (c == null || !c.isReady || t.isEmpty) return;
    if (activeKey.isEmpty) {
      await newSession();
    }
    final String key = activeKey;
    if (key.isEmpty) return;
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
    } on PfRemoteError catch (e) {
      _toast('发送失败：${e.message}');
    } catch (e) {
      _toast('发送失败：$e');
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
      _toast('中止失败：${e.message}');
    } catch (e) {
      _toast('中止失败：$e');
    }
  }

  void _toast(String msg) {
    if (!_toasts.isClosed) _toasts.add(msg);
  }

  @override
  void dispose() {
    _teardownClient();
    _toasts.close();
    super.dispose();
  }
}
