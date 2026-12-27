/// PF 远程外壳线协议 v0 常量（镜像 PF 侧 `crates/pi-link/src/remoting.rs`）。
///
/// 单一事实源在 PF 侧；本文件是 Dart 侧消费视图，改协议两边同步。
library;

/// 线协议版本；hello.v 必须等于它。
const int pfProtoVersion = 0;

/// 默认中继（自营 CF Worker 自定义域）。
const String pfDefaultRelay = 'wss://piflash.dpdns.org/ws';

/// 单帧上限（字节）。
const int pfMaxFrameBytes = 1024 * 1024;

/// 会话码：`[A-Za-z0-9_-]`，16..=128。
const int pfCodeMinLen = 16;
const int pfCodeMaxLen = 128;

/// 口令最短长度。
const int pfPasswordMinLen = 16;

/// hello 连续口令错误达到此次数 → 冷却。
const int pfAuthMaxFails = 3;
const Duration pfAuthCooldown = Duration(seconds: 30);

/// PF 每 20s 发 ping；65s 无任何入站 → 断开重连。
const Duration pfPingInterval = Duration(seconds: 20);
const Duration pfIdleTimeout = Duration(seconds: 65);

/// method 名（v0）。
abstract final class PfMethods {
  static const String sessionsList = 'sessions.list';
  static const String sessionOpen = 'session.open';
  static const String sessionHistory = 'session.history';
  static const String sessionSubscribe = 'session.subscribe';
  static const String sessionUnsubscribe = 'session.unsubscribe';
  static const String sessionPrompt = 'session.prompt';
  static const String sessionSteer = 'session.steer';
  static const String sessionAbort = 'session.abort';
  static const String sessionNew = 'session.new';
}

/// 错误码。
abstract final class PfErrorCodes {
  static const String badRequest = 'bad_request';
  static const String unauthenticated = 'unauthenticated';
  static const String badPassword = 'bad_password';
  static const String unsupportedVersion = 'unsupported_version';
  static const String throttled = 'throttled';
  static const String unknownMethod = 'unknown_method';
  static const String notFound = 'not_found';
  static const String notLoaded = 'not_loaded';
  static const String internal = 'internal';
}

/// 事件类型。
abstract final class PfEventTypes {
  static const String sessionUpdate = 'session.update';
  static const String sessionClosed = 'session.closed';
}

final RegExp _codePattern = RegExp(r'^[A-Za-z0-9_-]+$');

/// 会话码合法性（对齐 relay-worker）。
bool pfValidCode(String code) =>
    code.length >= pfCodeMinLen &&
    code.length <= pfCodeMaxLen &&
    _codePattern.hasMatch(code);
