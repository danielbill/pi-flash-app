import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 本地引擎（手机里跑 pi）的宿主桥：通过 MethodChannel 调 Kotlin
/// RuntimeInstaller / EngineService，再把 bridge.json 读回来给 PfClient 用。
///
/// 契约 v0 不变：本地 bridge 监听 `ws://127.0.0.1:PORT/ws`，PfClient 像连远程
/// 一样连它——UI/协议层零改动。
class LocalEngine extends ChangeNotifier {
  static const MethodChannel _ch = MethodChannel('com.danielbill.pi_flash_app/engine');

  /// 安装/启动进度：0..1；null = 未开始。
  double? progress;
  bool installing = false;
  bool starting = false;
  String? error;

  /// 已就绪的本地连接信息（bridge.json）。
  LocalBridgeInfo? info;

  bool get isReady => info != null;

  /// 确保引擎可用：没装就装，没起就起。幂等。
  Future<LocalBridgeInfo?> ensure() async {
    if (info != null) return info;
    try {
      final Map<dynamic, dynamic> st = await _ch.invokeMethod('runtime.status') as Map<dynamic, dynamic>;
      if (st['installed'] != true) {
        await install();
      }
      return await start();
    } on PlatformException catch (e) {
      error = e.message ?? e.code;
      notifyListeners();
      return null;
    } catch (e) {
      error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<void> install() async {
    installing = true;
    progress = 0;
    error = null;
    notifyListeners();
    try {
      final bool ok = await _ch.invokeMethod('runtime.install') as bool;
      if (!ok) throw StateError('runtime install failed');
    } finally {
      installing = false;
      progress = 1;
      notifyListeners();
    }
  }

  Future<LocalBridgeInfo?> start() async {
    starting = true;
    error = null;
    notifyListeners();
    try {
      await _ch.invokeMethod('engine.start');
      // 等 bridge.json 出现且可连（首次/重启后引擎拉起要十几秒，给够 30s）
      for (var i = 0; i < 120; i++) {
        final Map<dynamic, dynamic>? m = await _ch.invokeMethod('engine.info') as Map<dynamic, dynamic>?;
        final int? port = m?['port'] as int?;
        final String? token = m?['token'] as String?;
        if (port != null && token != null && port > 0) {
          final LocalBridgeInfo bi = LocalBridgeInfo(port: port, token: token);
          if (await bi.probe()) {
            info = bi;
            return bi;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      error = '引擎启动超时';
      return null;
    } on PlatformException catch (e) {
      error = e.message ?? e.code;
      return null;
    } finally {
      starting = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    await _ch.invokeMethod('engine.stop');
    info = null;
    notifyListeners();
  }
}

class LocalBridgeInfo {
  const LocalBridgeInfo({required this.port, required this.token});

  final int port;
  final String token;

  String get relay => 'ws://127.0.0.1:$port/ws';

  /// 本地不走中继，code 任意合法串即可（bridge 不校验 code）。
  static const String code = 'local_engine_000000';

  Future<bool> probe() async {
    try {
      final HttpClient c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
      final HttpClientRequest r = await c.getUrl(Uri.parse('http://127.0.0.1:$port/health'));
      final HttpClientResponse resp = await r.close();
      await resp.drain<void>();
      c.close();
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> toJson() => <String, dynamic>{'port': port, 'token': token};

  static LocalBridgeInfo? fromJson(Map<dynamic, dynamic>? m) {
    if (m == null) return null;
    final int? port = m['port'] as int?;
    final String? token = m['token'] as String?;
    if (port == null || token == null) return null;
    return LocalBridgeInfo(port: port, token: token);
  }

  @override
  String toString() => 'LocalBridgeInfo($relay)';
}

/// 本地引擎日志（engine.log）尾部，给设置页/排障用。
Future<String> readEngineLogTail(File filesDir) async {
  try {
    final File f = File('${filesDir.path}/engine.log');
    if (!await f.exists()) return '';
    final List<String> lines = await f.readAsLines();
    return lines.length > 200 ? lines.sublist(lines.length - 200).join('\n') : lines.join('\n');
  } catch (_) {
    return '';
  }
}

/// 调试：把 bridge.json 内容打出来（dart:io 文件路径由 Kotlin 侧决定，Dart 侧只拿 port/token）。
String debugBridgeInfo(LocalBridgeInfo? i) => i == null ? 'none' : jsonEncode(i.toJson());
