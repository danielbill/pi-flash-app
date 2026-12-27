/// PF 远程外壳客户端（纯 Dart；`dart:io` WebSocket）。
///
/// 拓扑：`PfClient(guest)` ──WSS──► relay ──WSS── PF(host)。
/// 连接后等 relay 控制帧 `{"type":"paired"}` 再发 `hello`；收到 `welcome`
/// 进入 `ready`。断线自动重连（指数退避 1s→30s），心跳 65s 无入站断开重连。
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'contract.dart';
import 'frames.dart';
import 'models.dart';

enum PfConnectionStatus { disconnected, connecting, authenticating, ready }

/// 可注入的 WS 连接器（测试/自定义网络层用）。
typedef PfWsConnector = Future<WebSocket> Function(String url, Duration timeout);

Future<WebSocket> _defaultConnector(String url, Duration timeout) async {
  final HttpClient client = HttpClient()..connectionTimeout = timeout;
  try {
    return await WebSocket.connect(url, customClient: client).timeout(timeout);
  } catch (_) {
    client.close(force: true);
    rethrow;
  }
}

Map<String, dynamic> _asMap(Object? r, String what) {
  if (r is Map<String, dynamic>) return r;
  throw PfRemoteError(PfErrorCodes.internal, '$what 返回形状异常');
}

class PfClient {
  PfClient({
    String relay = pfDefaultRelay,
    required String code,
    required String password,
    String? deviceName,
    String platform = 'android',
    PfWsConnector? connector,
    Duration connectTimeout = const Duration(seconds: 12),
    Duration handshakeTimeout = const Duration(seconds: 15),
    Duration requestTimeout = const Duration(seconds: 30),
    Duration minBackoff = const Duration(seconds: 1),
    Duration maxBackoff = const Duration(seconds: 30),
  })  : _relay = relay,
        _code = code,
        _password = password,
        _deviceName = deviceName,
        _platform = platform,
        _connector = connector ?? _defaultConnector,
        _connectTimeout = connectTimeout,
        _handshakeTimeout = handshakeTimeout,
        _requestTimeout = requestTimeout,
        _minBackoff = minBackoff,
        _maxBackoff = maxBackoff,
        _backoff = minBackoff;

  final String _relay;
  final String _code;
  String _password;
  final String? _deviceName;
  final String _platform;
  final PfWsConnector _connector;
  final Duration _connectTimeout;
  final Duration _handshakeTimeout;
  final Duration _requestTimeout;
  final Duration _minBackoff;
  final Duration _maxBackoff;

  Duration _backoff;
  WebSocket? _ws;
  bool _closedByUser = false;
  bool _opening = false;
  bool _paired = false;
  int _gen = 0;
  int _reqSeq = 0;
  int _lastInboundMs = 0;
  Timer? _reconnectTimer;
  Timer? _handshakeTimer;
  Timer? _idleTimer;
  PfConnectionStatus _status = PfConnectionStatus.disconnected;
  PfServerInfo? _server;
  int? _lastEventSeq;

  final Map<String, Completer<Object?>> _pending = {};
  final StreamController<PfConnectionStatus> _statusCtrl =
      StreamController<PfConnectionStatus>.broadcast();
  final StreamController<PfSnapshot> _snapshotCtrl =
      StreamController<PfSnapshot>.broadcast();
  final StreamController<String> _closedCtrl = StreamController<String>.broadcast();
  final StreamController<PfAuthFail> _authFailCtrl =
      StreamController<PfAuthFail>.broadcast();
  final StreamController<Map<String, dynamic>> _eventCtrl =
      StreamController<Map<String, dynamic>>.broadcast();

  PfConnectionStatus get status => _status;
  bool get isReady => _status == PfConnectionStatus.ready;
  PfServerInfo? get server => _server;
  String get code => _code;
  String get relay => _relay;
  int? get lastEventSeq => _lastEventSeq;

  Stream<PfConnectionStatus> get statusStream => _statusCtrl.stream;

  /// `session.update` 推送的快照（每次全量替换）。
  Stream<PfSnapshot> get snapshots => _snapshotCtrl.stream;

  /// `session.closed` 的会话 key。
  Stream<String> get closedSessions => _closedCtrl.stream;

  /// `auth_fail`（口令错误/版本不匹配/节流）。
  Stream<PfAuthFail> get authFailures => _authFailCtrl.stream;

  /// 所有 `evt` 的原始 event 对象。
  Stream<Map<String, dynamic>> get events => _eventCtrl.stream;

  String _buildUrl() {
    final String sep = _relay.contains('?') ? '&' : '?';
    return '$_relay${sep}code=$_code&role=guest';
  }

  /// 开始连接（自动重连直到 [close]）。
  void connect() {
    if (_closedByUser) return;
    if (_opening || _ws != null || _reconnectTimer != null) return;
    if (_status != PfConnectionStatus.disconnected) return;
    unawaited(_open());
  }

  /// 更新口令：连接仍在且已配对时立即重发 `hello`。
  void updatePassword(String password) {
    _password = password;
    if (_ws != null && _paired) {
      _sendHello();
    }
  }

  /// 立即丢弃当前连接并重连（APP 回到前台/网络恢复时调用，不等退避计时）。
  void reconnectNow() {
    if (_closedByUser) return;
    _gen++; // 作废旧连接的后续回调
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    _idleTimer?.cancel();
    _idleTimer = null;
    _opening = false;
    _paired = false;
    _backoff = _minBackoff;
    final WebSocket? ws = _ws;
    _ws = null;
    _failPending(PfRemoteError('disconnected', '主动重连'));
    _setStatus(PfConnectionStatus.disconnected);
    if (ws != null) {
      try {
        unawaited(ws.close());
      } catch (_) {}
    }
    unawaited(_open());
  }

  /// 关闭并停止重连。
  Future<void> close() async {
    _closedByUser = true;
    _gen++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    _idleTimer?.cancel();
    _idleTimer = null;
    _paired = false;
    _opening = false;
    _failPending(PfRemoteError('closed', '客户端已关闭'));
    final WebSocket? ws = _ws;
    _ws = null;
    _setStatus(PfConnectionStatus.disconnected);
    if (ws != null) {
      try {
        await ws.close();
      } catch (_) {}
    }
  }

  /// 关闭并释放流控制器（测试/页面销毁用）。
  Future<void> dispose() async {
    await close();
    await _statusCtrl.close();
    await _snapshotCtrl.close();
    await _closedCtrl.close();
    await _authFailCtrl.close();
    await _eventCtrl.close();
  }

  Future<void> _open() async {
    _opening = true;
    final int gen = ++_gen;
    _reconnectTimer = null;
    _paired = false;
    _lastEventSeq = null;
    _setStatus(PfConnectionStatus.connecting);
    WebSocket ws;
    try {
      ws = await _connector(_buildUrl(), _connectTimeout);
    } catch (_) {
      if (gen == _gen) {
        _opening = false;
        if (!_closedByUser) {
          _setStatus(PfConnectionStatus.disconnected);
          _scheduleReconnect();
        }
      }
      return;
    }
    _opening = false;
    if (gen != _gen || _closedByUser) {
      unawaited(ws.close());
      return;
    }
    _ws = ws;
    _lastInboundMs = DateTime.now().millisecondsSinceEpoch;
    ws.listen(
      (Object? data) => _onData(gen, data),
      onDone: () => _onSocketDown(gen, 'relay 连接关闭'),
      onError: (Object _) => _onSocketDown(gen, 'relay 连接错误'),
      cancelOnError: true,
    );
    _startIdleWatch(gen);
  }

  void _scheduleReconnect() {
    if (_closedByUser || _reconnectTimer != null) return;
    final Duration delay = _backoff;
    _backoff = _backoff * 2 > _maxBackoff ? _maxBackoff : _backoff * 2;
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      if (_closedByUser || _status != PfConnectionStatus.disconnected) return;
      unawaited(_open());
    });
  }

  void _startIdleWatch(int gen) {
    _idleTimer?.cancel();
    _idleTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (gen != _gen) return;
      final int idle = DateTime.now().millisecondsSinceEpoch - _lastInboundMs;
      if (idle > pfIdleTimeout.inMilliseconds) {
        _onSocketDown(gen, '心跳超时');
      }
    });
  }

  void _onSocketDown(int gen, String reason) {
    if (gen != _gen) return;
    _gen++; // 作废本连接的后续回调
    _ws = null;
    _opening = false;
    _paired = false;
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    _idleTimer?.cancel();
    _idleTimer = null;
    _failPending(PfRemoteError('disconnected', reason));
    _setStatus(PfConnectionStatus.disconnected);
    if (_closedByUser) return;
    _scheduleReconnect();
  }

  void _onData(int gen, Object? data) {
    if (gen != _gen) return;
    _lastInboundMs = DateTime.now().millisecondsSinceEpoch;
    if (data is String) {
      final PfRelayControl? ctl = PfRelayControl.tryParse(data);
      if (ctl is PfPaired) {
        _onPaired(gen);
      } else if (ctl is PfPeerLost) {
        _onPeerLost();
      }
      return;
    }
    if (data is List<int>) {
      if (data.length > pfMaxFrameBytes) return;
      final String text;
      try {
        text = utf8.decode(data);
      } catch (_) {
        return;
      }
      final PfServerFrame frame;
      try {
        frame = PfServerFrame.parse(text);
      } catch (_) {
        return;
      }
      _onFrame(frame);
    }
  }

  void _onPaired(int gen) {
    if (gen != _gen) return;
    _paired = true;
    _setStatus(PfConnectionStatus.authenticating);
    _sendHello();
    _handshakeTimer?.cancel();
    _handshakeTimer = Timer(_handshakeTimeout, () {
      if (gen != _gen || _status == PfConnectionStatus.ready) return;
      _onSocketDown(gen, '认证超时');
    });
  }

  void _onPeerLost() {
    _paired = false;
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    _failPending(PfRemoteError('peer_lost', '电脑端已断开'));
    if (_ws != null &&
        (_status == PfConnectionStatus.ready ||
            _status == PfConnectionStatus.authenticating)) {
      // relay 连接还在：等电脑端重新出现 → 再收 paired → 重发 hello
      _setStatus(PfConnectionStatus.connecting);
    }
  }

  void _sendHello() {
    _sendFrame(pfHelloFrame(
      password: _password,
      deviceName: _deviceName,
      platform: _platform,
    ));
  }

  void _sendFrame(Map<String, dynamic> frame) {
    final WebSocket? ws = _ws;
    if (ws == null) return;
    try {
      // 数据面一律二进制帧（relay 只原样转发二进制）
      ws.add(utf8.encode(jsonEncode(frame)));
    } catch (_) {}
  }

  void _onFrame(PfServerFrame frame) {
    switch (frame) {
      case PfWelcome():
        _handshakeTimer?.cancel();
        _handshakeTimer = null;
        _server = frame.server;
        _backoff = _minBackoff;
        _setStatus(PfConnectionStatus.ready);
      case PfAuthFailFrame():
        _handshakeTimer?.cancel();
        _handshakeTimer = null;
        _authFailCtrl.add(frame.fail);
      case PfResponse():
        final Completer<Object?>? c = _pending.remove(frame.id);
        if (c == null) return;
        if (frame.ok) {
          c.complete(frame.result);
        } else {
          c.completeError(frame.error ?? PfRemoteError(PfErrorCodes.internal, ''));
        }
      case PfEvent():
        _lastEventSeq = frame.seq;
        final Map<String, dynamic> ev = frame.event;
        _eventCtrl.add(ev);
        final String type = (ev['type'] as String?) ?? '';
        if (type == PfEventTypes.sessionUpdate) {
          final Object? snap = ev['snapshot'];
          if (snap is Map<String, dynamic>) {
            _snapshotCtrl.add(PfSnapshot.fromJson(snap));
          }
        } else if (type == PfEventTypes.sessionClosed) {
          _closedCtrl.add((ev['key'] as String?) ?? '');
        }
      case PfPing():
        _sendFrame(pfPongFrame(ts: frame.ts));
      case PfPong():
        break;
    }
  }

  void _setStatus(PfConnectionStatus s) {
    if (_status == s) return;
    _status = s;
    if (!_statusCtrl.isClosed) _statusCtrl.add(s);
  }

  void _failPending(PfRemoteError err) {
    if (_pending.isEmpty) return;
    final List<Completer<Object?>> list = _pending.values.toList(growable: false);
    _pending.clear();
    for (final Completer<Object?> c in list) {
      if (!c.isCompleted) c.completeError(err);
    }
  }

  // -------------------------------------------------------------------------
  // RPC helpers
  // -------------------------------------------------------------------------

  /// 发一条 `req`，等对应 `res`；业务失败抛 [PfRemoteError]。
  Future<Object?> request(String method, [Map<String, dynamic>? params]) {
    if (_status != PfConnectionStatus.ready || _ws == null) {
      return Future<Object?>.error(
        PfRemoteError('not_ready', '尚未连接/认证'),
      );
    }
    final String id = (++_reqSeq).toString();
    final Completer<Object?> c = Completer<Object?>();
    _pending[id] = c;
    _sendFrame(pfRequestFrame(id: id, method: method, params: params));
    return c.future.timeout(_requestTimeout, onTimeout: () {
      _pending.remove(id);
      throw PfRemoteError('timeout', '请求超时: $method');
    });
  }

  Future<PfSessionsList> listSessions() async {
    final Object? r = await request(PfMethods.sessionsList);
    return PfSessionsList.fromJson(_asMap(r, PfMethods.sessionsList));
  }

  Future<PfSnapshot> openSession(String key) async {
    final Object? r = await request(PfMethods.sessionOpen, {'key': key});
    return PfSnapshot.fromJson(_asMap(r, PfMethods.sessionOpen));
  }

  Future<PfSnapshot> sessionHistory(String key) async {
    final Object? r = await request(PfMethods.sessionHistory, {'key': key});
    return PfSnapshot.fromJson(_asMap(r, PfMethods.sessionHistory));
  }

  Future<PfSnapshot> subscribe(String key) async {
    final Object? r = await request(PfMethods.sessionSubscribe, {'key': key});
    return PfSnapshot.fromJson(_asMap(r, PfMethods.sessionSubscribe));
  }

  Future<void> unsubscribe() async {
    await request(PfMethods.sessionUnsubscribe);
  }

  Future<void> prompt(String key, String text) async {
    await request(PfMethods.sessionPrompt, {'key': key, 'text': text});
  }

  Future<void> steer(String key, String text) async {
    await request(PfMethods.sessionSteer, {'key': key, 'text': text});
  }

  Future<void> abort(String key) async {
    await request(PfMethods.sessionAbort, {'key': key});
  }

  /// 新建草稿会话，返回其 key（形如 `draft-N`）。
  Future<String> newSession() async {
    final Map<String, dynamic> r = _asMap(
      await request(PfMethods.sessionNew),
      PfMethods.sessionNew,
    );
    return (r['key'] as String?) ?? '';
  }
}
