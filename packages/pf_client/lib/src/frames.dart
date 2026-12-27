/// 线协议帧：APP→PF 构造器 + PF→APP 解析。
library;

// ignore_for_file: use_null_aware_elements

import 'dart:convert';

import 'contract.dart';

/// PF 侧业务错误（`res.error` / 客户端本地错误）。
class PfRemoteError implements Exception {
  PfRemoteError(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'PfRemoteError($code: $message)';
}

/// 认证失败（`auth_fail` 帧；连接保持，可改口令重发 hello）。
class PfAuthFail {
  PfAuthFail({required this.code, required this.message, this.retryAfterMs});

  final String code;
  final String message;
  final int? retryAfterMs;
}

class PfServerInfo {
  PfServerInfo({required this.name, required this.version, required this.hostname});

  final String name;
  final String version;
  final String hostname;

  factory PfServerInfo.fromJson(Map<String, dynamic> json) => PfServerInfo(
        name: (json['name'] as String?) ?? '',
        version: (json['version'] as String?) ?? '',
        hostname: (json['hostname'] as String?) ?? '',
      );
}

/// PF→APP 帧。
sealed class PfServerFrame {
  const PfServerFrame();

  /// 解析一条 PF 二进制帧的 JSON 文本；非法抛 [FormatException]。
  static PfServerFrame parse(String text) {
    final Object? decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('frame must be a json object');
    }
    final String t = (decoded['t'] as String?) ?? '';
    switch (t) {
      case 'welcome':
        return PfWelcome(
          version: (decoded['v'] as num?)?.toInt() ?? 0,
          server: PfServerInfo.fromJson(
            (decoded['server'] as Map<String, dynamic>?) ?? const {},
          ),
        );
      case 'auth_fail':
        return PfAuthFailFrame(
          PfAuthFail(
            code: (decoded['code'] as String?) ?? '',
            message: (decoded['message'] as String?) ?? '',
            retryAfterMs: (decoded['retryAfterMs'] as num?)?.toInt(),
          ),
        );
      case 'res':
        final bool ok = decoded['ok'] == true;
        PfRemoteError? err;
        if (!ok) {
          final Map<String, dynamic> e =
              (decoded['error'] as Map<String, dynamic>?) ?? const {};
          err = PfRemoteError(
            (e['code'] as String?) ?? 'internal',
            (e['message'] as String?) ?? '',
          );
        }
        return PfResponse(
          id: (decoded['id'] as String?) ?? '',
          ok: ok,
          result: decoded['result'],
          error: err,
        );
      case 'evt':
        return PfEvent(
          seq: (decoded['seq'] as num?)?.toInt() ?? 0,
          event: (decoded['event'] as Map<String, dynamic>?) ?? const {},
        );
      case 'ping':
        return PfPing((decoded['ts'] as num?)?.toInt());
      case 'pong':
        return PfPong((decoded['ts'] as num?)?.toInt());
      default:
        throw FormatException('unknown frame type: $t');
    }
  }
}

class PfWelcome extends PfServerFrame {
  const PfWelcome({required this.version, required this.server});
  final int version;
  final PfServerInfo server;
}

class PfAuthFailFrame extends PfServerFrame {
  const PfAuthFailFrame(this.fail);
  final PfAuthFail fail;
}

class PfResponse extends PfServerFrame {
  const PfResponse({
    required this.id,
    required this.ok,
    this.result,
    this.error,
  });
  final String id;
  final bool ok;
  final Object? result;
  final PfRemoteError? error;
}

class PfEvent extends PfServerFrame {
  const PfEvent({required this.seq, required this.event});
  final int seq;
  final Map<String, dynamic> event;
}

class PfPing extends PfServerFrame {
  const PfPing(this.ts);
  final int? ts;
}

class PfPong extends PfServerFrame {
  const PfPong(this.ts);
  final int? ts;
}

/// relay 文本控制帧。
sealed class PfRelayControl {
  const PfRelayControl();
  static PfRelayControl? tryParse(String text) {
    try {
      final Object? decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) return null;
      switch (decoded['type']) {
        case 'paired':
          return const PfPaired();
        case 'peer-lost':
          return const PfPeerLost();
        default:
          return null;
      }
    } on FormatException {
      return null;
    }
  }
}

class PfPaired extends PfRelayControl {
  const PfPaired();
}

class PfPeerLost extends PfRelayControl {
  const PfPeerLost();
}

// ---------------------------------------------------------------------------
// APP→PF 帧构造器
// ---------------------------------------------------------------------------

Map<String, dynamic> pfHelloFrame({
  required String password,
  String? deviceName,
  String? platform,
  int version = pfProtoVersion,
}) {
  final Map<String, dynamic> v = <String, dynamic>{
    't': 'hello',
    'v': version,
    'password': password,
  };
  if (deviceName != null || platform != null) {
    v['device'] = <String, dynamic>{
      if (deviceName != null) 'name': deviceName,
      if (platform != null) 'platform': platform,
    };
  }
  return v;
}

Map<String, dynamic> pfRequestFrame({
  required String id,
  required String method,
  Map<String, dynamic>? params,
}) =>
    <String, dynamic>{
      't': 'req',
      'id': id,
      'method': method,
      'params': params ?? <String, dynamic>{},
    };

Map<String, dynamic> pfPingFrame({int? ts}) => <String, dynamic>{
      't': 'ping',
      if (ts != null) 'ts': ts,
    };

Map<String, dynamic> pfPongFrame({int? ts}) => <String, dynamic>{
      't': 'pong',
      if (ts != null) 'ts': ts,
    };
