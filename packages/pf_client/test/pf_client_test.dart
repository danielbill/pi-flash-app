import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pf_client/pf_client.dart';
import 'package:test/test.dart';

const String kPassword = 'test-password-0123456789';
const String kCode = 'test-code-0123456789abcd';

Map<String, dynamic> snapshotJson(
  String key, {
  List<Map<String, dynamic>> messages = const [],
  String? title,
  bool running = false,
}) =>
    <String, dynamic>{
      'key': key,
      'file': '/tmp/$key.jsonl',
      'cwd': 'D:/proj',
      'running': running,
      'streaming': false,
      'waiting': false,
      'bashRunning': false,
      'phase': running ? 'working' : 'idle',
      'status': running ? 'running' : 'idle',
      'model': {
        'id': 'm1',
        'name': 'Model 1',
        'provider': 'prov',
        'contextWindow': 128000,
      },
      'title': title,
      'toolsPreset': 'full',
      'planEnabled': false,
      'messagesLoaded': true,
      'messageCount': messages.length,
      'messagesTruncated': false,
      'messages': messages,
    };

Map<String, dynamic> sampleMessage() => <String, dynamic>{
      'role': 'assistant',
      'ts': 1000,
      'endTs': 2000,
      'blocks': [
        {'type': 'thinking', 'text': 'hmm'},
        {'type': 'text', 'text': '你好'},
        {
          'type': 'toolCall',
          'id': 't1',
          'name': 'bash',
          'args': '{"command":"ls"}',
          'result': 'file.txt',
          'isError': false,
          'argsPartial': false,
          'resultArrived': true,
        },
        {'type': 'image', 'mime': 'image/png', 'data': '', 'omitted': true},
      ],
      'stopReason': 'stop',
    };

/// 假 PF：本地 WS 服务端，模拟 relay 的 paired 文本帧 + PF 的二进制 JSON 帧。
class FakePf {
  FakePf({this.expectedPassword = kPassword});

  String expectedPassword;
  bool sendWelcomeOnHello = true;
  late HttpServer _server;
  final List<WebSocket> sockets = <WebSocket>[];
  final List<Map<String, dynamic>> received = <Map<String, dynamic>>[];
  final List<String> textFrames = <String>[];
  int helloCount = 0;
  int pongCount = 0;
  String? lastPassword;
  Map<String, dynamic>? lastPrompt;
  int _seq = 0;

  int get port => _server.port;
  String get url => 'ws://127.0.0.1:${_server.port}/ws';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((HttpRequest req) async {
      final WebSocket ws = await WebSocketTransformer.upgrade(req);
      sockets.add(ws);
      // relay 控制面：有 host 在 → guest 一连上就配对
      ws.add('{"type":"paired"}');
      ws.listen((Object? data) {
        if (data is String) {
          textFrames.add(data);
          return;
        }
        if (data is List<int>) {
          final Map<String, dynamic> frame =
              jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
          received.add(frame);
          _handle(ws, frame);
        }
      });
    });
  }

  Future<void> stop() async {
    for (final WebSocket ws in sockets) {
      await ws.close();
    }
    await _server.close(force: true);
  }

  void sendBinary(WebSocket ws, Map<String, dynamic> frame) {
    ws.add(utf8.encode(jsonEncode(frame)));
  }

  void pushEvent(Map<String, dynamic> event) {
    _seq++;
    sendBinary(sockets.last, <String, dynamic>{
      't': 'evt',
      'seq': _seq,
      'event': event,
    });
  }

  void sendText(String text) {
    sockets.last.add(text);
  }

  void _handle(WebSocket ws, Map<String, dynamic> frame) {
    switch (frame['t']) {
      case 'hello':
        helloCount++;
        lastPassword = frame['password'] as String?;
        if (lastPassword != expectedPassword) {
          sendBinary(ws, <String, dynamic>{
            't': 'auth_fail',
            'code': 'bad_password',
            'message': '口令错误',
          });
        } else if (sendWelcomeOnHello) {
          sendBinary(ws, <String, dynamic>{
            't': 'welcome',
            'v': 0,
            'server': {
              'name': 'Pi-Flash',
              'version': '0.11.1',
              'hostname': 'TESTPC',
            },
          });
        }
      case 'req':
        final String id = frame['id'] as String;
        final String method = (frame['method'] as String?) ?? '';
        final Map<String, dynamic> params =
            (frame['params'] as Map<String, dynamic>?) ?? const {};
        switch (method) {
          case PfMethods.sessionsList:
            sendBinary(ws, <String, dynamic>{
              't': 'res',
              'id': id,
              'ok': true,
              'result': {
                'activeKey': 'k1',
                'sessions': [
                  {
                    'key': 'k1',
                    'id': 's1',
                    'cwd': 'D:/proj',
                    'name': '会话一',
                    'preview': 'hello',
                    'messageCount': 3,
                    'modifiedMs': 123,
                    'running': false,
                    'loaded': true,
                    'pinned': false,
                    'unread': true,
                  },
                ],
              },
            });
          case PfMethods.sessionOpen:
          case PfMethods.sessionHistory:
          case PfMethods.sessionSubscribe:
            sendBinary(ws, <String, dynamic>{
              't': 'res',
              'id': id,
              'ok': true,
              'result': snapshotJson(
                (params['key'] as String?) ?? 'k1',
                messages: [sampleMessage()],
                title: '会话一',
              ),
            });
          case PfMethods.sessionUnsubscribe:
            sendBinary(ws, <String, dynamic>{
              't': 'res',
              'id': id,
              'ok': true,
              'result': {'ok': true},
            });
          case PfMethods.sessionPrompt:
          case PfMethods.sessionSteer:
            lastPrompt = {
              'key': params['key'],
              'text': params['text'],
            };
            sendBinary(ws, <String, dynamic>{
              't': 'res',
              'id': id,
              'ok': true,
              'result': {'accepted': true, 'key': params['key']},
            });
          case PfMethods.sessionAbort:
            sendBinary(ws, <String, dynamic>{
              't': 'res',
              'id': id,
              'ok': true,
              'result': {'aborted': true, 'key': params['key']},
            });
          case PfMethods.sessionNew:
            sendBinary(ws, <String, dynamic>{
              't': 'res',
              'id': id,
              'ok': true,
              'result': {'key': 'draft-1'},
            });
          default:
            sendBinary(ws, <String, dynamic>{
              't': 'res',
              'id': id,
              'ok': false,
              'error': {
                'code': 'unknown_method',
                'message': '未知 method: $method',
              },
            });
        }
      case 'pong':
        pongCount++;
      case 'ping':
        break;
    }
  }
}

PfClient makeClient(FakePf pf, {String password = kPassword}) => PfClient(
      relay: pf.url,
      code: kCode,
      password: password,
      deviceName: 'TestPhone',
      platform: 'android',
      minBackoff: const Duration(milliseconds: 60),
      maxBackoff: const Duration(milliseconds: 200),
      connectTimeout: const Duration(seconds: 2),
      handshakeTimeout: const Duration(seconds: 2),
    );

Future<void> waitReady(PfClient client) async {
  final Future<void> ready = client.statusStream
      .firstWhere((s) => s == PfConnectionStatus.ready)
      .then((_) {});
  client.connect();
  await ready.timeout(const Duration(seconds: 3));
}

void main() {
  group('contract', () {
    test('常量与校验', () {
      expect(pfClientContractVersion, 'v0');
      expect(pfProtoVersion, 0);
      expect(pfDefaultRelay, 'wss://piflash.dpdns.org/ws');
      expect(pfValidCode(kCode), isTrue);
      expect(pfValidCode('short'), isFalse);
      expect(pfValidCode('bad code with space'), isFalse);
      expect(pfValidCode('a' * 128), isTrue);
      expect(pfValidCode('a' * 129), isFalse);
    });

    test('hello/req/ping/pong 帧形状', () {
      expect(
        pfHelloFrame(password: 'pw', deviceName: 'P9', platform: 'android'),
        {
          't': 'hello',
          'v': 0,
          'password': 'pw',
          'device': {'name': 'P9', 'platform': 'android'},
        },
      );
      expect(pfHelloFrame(password: 'pw'), {
        't': 'hello',
        'v': 0,
        'password': 'pw',
      });
      expect(
        pfRequestFrame(id: '1', method: 'sessions.list'),
        {'t': 'req', 'id': '1', 'method': 'sessions.list', 'params': {}},
      );
      expect(pfPingFrame(), {'t': 'ping'});
      expect(pfPingFrame(ts: 5), {'t': 'ping', 'ts': 5});
      expect(pfPongFrame(ts: 5), {'t': 'pong', 'ts': 5});
    });
  });

  group('frames', () {
    test('解析 welcome / auth_fail / res / evt / ping / pong', () {
      final PfWelcome w = PfServerFrame.parse(
        '{"t":"welcome","v":0,"server":{"name":"Pi-Flash","version":"1","hostname":"PC"}}',
      ) as PfWelcome;
      expect(w.version, 0);
      expect(w.server.name, 'Pi-Flash');
      expect(w.server.hostname, 'PC');

      final PfAuthFailFrame af = PfServerFrame.parse(
        '{"t":"auth_fail","code":"throttled","message":"slow","retryAfterMs":30000}',
      ) as PfAuthFailFrame;
      expect(af.fail.code, 'throttled');
      expect(af.fail.retryAfterMs, 30000);

      final PfResponse ok = PfServerFrame.parse(
        '{"t":"res","id":"7","ok":true,"result":{"a":1}}',
      ) as PfResponse;
      expect(ok.ok, isTrue);
      expect(ok.id, '7');
      expect(ok.result, {'a': 1});

      final PfResponse bad = PfServerFrame.parse(
        '{"t":"res","id":"8","ok":false,"error":{"code":"not_found","message":"nope"}}',
      ) as PfResponse;
      expect(bad.ok, isFalse);
      expect(bad.error?.code, 'not_found');

      final PfEvent ev = PfServerFrame.parse(
        '{"t":"evt","seq":3,"event":{"type":"session.closed","key":"k"}}',
      ) as PfEvent;
      expect(ev.seq, 3);
      expect(ev.event['type'], 'session.closed');

      expect((PfServerFrame.parse('{"t":"ping","ts":9}') as PfPing).ts, 9);
      expect((PfServerFrame.parse('{"t":"pong"}') as PfPong).ts, isNull);
      expect(() => PfServerFrame.parse('{"t":"nope"}'), throwsFormatException);
      expect(() => PfServerFrame.parse('[]'), throwsFormatException);
      expect(() => PfServerFrame.parse('junk'), throwsFormatException);
    });

    test('relay 控制帧', () {
      expect(PfRelayControl.tryParse('{"type":"paired"}'), isA<PfPaired>());
      expect(PfRelayControl.tryParse('{"type":"peer-lost"}'), isA<PfPeerLost>());
      expect(PfRelayControl.tryParse('{"type":"x"}'), isNull);
      expect(PfRelayControl.tryParse('junk'), isNull);
    });
  });

  group('models', () {
    test('快照解析', () {
      final PfSnapshot s = PfSnapshot.fromJson(
        snapshotJson('k1', messages: [sampleMessage()], title: 'T', running: true),
      );
      expect(s.key, 'k1');
      expect(s.running, isTrue);
      expect(s.busy, isTrue);
      expect(s.model?.contextWindow, 128000);
      expect(s.title, 'T');
      expect(s.messages, hasLength(1));
      final PfMessage m = s.messages.first;
      expect(m.role, 'assistant');
      expect(m.ts, 1000);
      expect(m.endTs, 2000);
      expect(m.blocks, hasLength(4));
      expect((m.blocks[0] as PfThinkingBlock).text, 'hmm');
      expect((m.blocks[1] as PfTextBlock).text, '你好');
      final PfToolCallBlock tc = m.blocks[2] as PfToolCallBlock;
      expect(tc.name, 'bash');
      expect(tc.resultArrived, isTrue);
      final PfImageBlock img = m.blocks[3] as PfImageBlock;
      expect(img.omitted, isTrue);
      expect(img.data, '');
      expect(m.stopReason, 'stop');
    });

    test('清单解析', () {
      final PfSessionsList l = PfSessionsList.fromJson({
        'activeKey': 'k1',
        'sessions': [
          {
            'key': 'k1',
            'id': 's1',
            'cwd': 'D:/p',
            'name': null,
            'preview': 'preview text',
            'messageCount': 2,
            'modifiedMs': 5,
            'running': false,
            'loaded': true,
            'pinned': true,
            'unread': false,
          },
        ],
      });
      expect(l.activeKey, 'k1');
      expect(l.sessions.single.displayTitle, 'preview text');
      expect(l.sessions.single.pinned, isTrue);
    });
  });

  group('client', () {
    late FakePf pf;
    late PfClient client;

    setUp(() async {
      pf = FakePf();
      await pf.start();
      client = makeClient(pf);
    });

    tearDown(() async {
      await client.dispose();
      await pf.stop();
    });

    test('握手→请求→事件→关闭', () async {
      final Future<void> ready = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      client.connect();
      await ready.timeout(const Duration(seconds: 3));
      expect(client.isReady, isTrue);
      expect(client.server?.name, 'Pi-Flash');
      expect(client.server?.hostname, 'TESTPC');
      expect(pf.helloCount, 1);
      expect(pf.lastPassword, kPassword);
      // 客户端 → PF 一律二进制帧，不发文本帧
      expect(pf.textFrames, isEmpty);

      final PfSessionsList list = await client.listSessions();
      expect(list.activeKey, 'k1');
      expect(list.sessions.single.key, 'k1');
      expect(list.sessions.single.messageCount, 3);

      final PfSnapshot opened = await client.openSession('k1');
      expect(opened.key, 'k1');
      expect(opened.messages, hasLength(1));

      final PfSnapshot hist = await client.sessionHistory('k1');
      expect(hist.title, '会话一');

      final PfSnapshot sub = await client.subscribe('k1');
      expect(sub.key, 'k1');

      final List<PfSnapshot> updates = <PfSnapshot>[];
      final StreamSubscription<PfSnapshot> subStream =
          client.snapshots.listen(updates.add);
      pf.pushEvent({
        'type': PfEventTypes.sessionUpdate,
        'key': 'k1',
        'snapshot': snapshotJson('k1', title: '改过名', running: true),
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(updates, hasLength(1));
      expect(updates.single.title, '改过名');
      expect(updates.single.running, isTrue);
      expect(client.lastEventSeq, 1);
      await subStream.cancel();

      final List<String> closed = <String>[];
      final StreamSubscription<String> closedSub =
          client.closedSessions.listen(closed.add);
      pf.pushEvent({'type': PfEventTypes.sessionClosed, 'key': 'k1'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(closed, ['k1']);
      await closedSub.cancel();

      await client.prompt('k1', '你好 PF');
      expect(pf.lastPrompt, {'key': 'k1', 'text': '你好 PF'});
      await client.steer('k1', '插话');
      expect(pf.lastPrompt, {'key': 'k1', 'text': '插话'});
      await client.abort('k1');
      expect(await client.newSession(), 'draft-1');
      await client.unsubscribe();

      // 未知 method → 业务错误
      await expectLater(
        client.request('nope.method'),
        throwsA(
          isA<PfRemoteError>().having((e) => e.code, 'code', 'unknown_method'),
        ),
      );

      await client.close();
      expect(client.status, PfConnectionStatus.disconnected);
      await expectLater(
        client.request('x'),
        throwsA(isA<PfRemoteError>().having((e) => e.code, 'code', 'not_ready')),
      );
    });

    test('口令错 → auth_fail，改口令重发 hello 成功', () async {
      final PfClient bad = makeClient(pf, password: 'wrong-password-0123456789');
      addTearDown(() async {
        await bad.dispose();
      });
      final Future<PfAuthFail> failF =
          bad.authFailures.first.timeout(const Duration(seconds: 3));
      final Future<void> ready = bad.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      bad.connect();
      final PfAuthFail fail = await failF;
      expect(fail.code, 'bad_password');
      expect(bad.status, PfConnectionStatus.authenticating);
      expect(pf.helloCount, 1);

      // 认证失败后连接保持，改口令立刻重发 hello
      bad.updatePassword(kPassword);
      await ready.timeout(const Duration(seconds: 3));
      expect(bad.isReady, isTrue);
      expect(pf.helloCount, 2);
    });

    test('paired 超时未 hello-应答 → 断开重连', () async {
      pf.sendWelcomeOnHello = false;
      final PfClient slow = PfClient(
        relay: pf.url,
        code: kCode,
        password: kPassword,
        minBackoff: const Duration(milliseconds: 60),
        connectTimeout: const Duration(seconds: 2),
        handshakeTimeout: const Duration(milliseconds: 150),
      );
      addTearDown(() async {
        await slow.dispose();
      });
      final Future<void> disconnected = slow.statusStream
          .firstWhere((s) => s == PfConnectionStatus.disconnected)
          .then((_) {});
      slow.connect();
      await disconnected.timeout(const Duration(seconds: 3));
      // 已自动发起重连尝试（可能已连上 → authenticating / connecting）
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(pf.helloCount, greaterThanOrEqualTo(1));
    });

    test('peer-lost：relay 连接保持，等重新 paired 再 hello', () async {
      final Future<void> ready = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      client.connect();
      await ready.timeout(const Duration(seconds: 3));
      expect(pf.helloCount, 1);

      final Future<void> connecting = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.connecting)
          .then((_) {});
      pf.sendText('{"type":"peer-lost"}');
      await connecting.timeout(const Duration(seconds: 3));
      expect(client.status, PfConnectionStatus.connecting);
      expect(pf.sockets, hasLength(1)); // 没重连，原连接还在

      final Future<void> ready2 = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      pf.sendText('{"type":"paired"}');
      await ready2.timeout(const Duration(seconds: 3));
      expect(pf.helloCount, 2);
    });

    test('relay 连接断开 → 退避重连并重新 hello', () async {
      final Future<void> ready = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      client.connect();
      await ready.timeout(const Duration(seconds: 3));
      expect(pf.helloCount, 1);

      // 服务端主动断开当前 guest 连接（模拟 relay/网络断开）
      await pf.sockets.first.close();
      final Future<void> ready2 = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      await ready2.timeout(const Duration(seconds: 3));
      expect(pf.helloCount, 2);
      expect(pf.sockets.length, greaterThanOrEqualTo(2));
    });

    test('reconnectNow 立刻重连（不等退避）', () async {
      final Future<void> ready = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      client.connect();
      await ready.timeout(const Duration(seconds: 3));
      expect(pf.helloCount, 1);

      final Future<void> ready2 = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      final Stopwatch sw = Stopwatch()..start();
      client.reconnectNow();
      await ready2.timeout(const Duration(seconds: 3));
      sw.stop();
      expect(pf.helloCount, 2);
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });

    test('ping 帧回 pong（二进制）', () async {
      final Future<void> ready = client.statusStream
          .firstWhere((s) => s == PfConnectionStatus.ready)
          .then((_) {});
      client.connect();
      await ready.timeout(const Duration(seconds: 3));
      pf.sendBinary(pf.sockets.last, {'t': 'ping', 'ts': 42});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(pf.pongCount, 1);
      final Map<String, dynamic> pong = pf.received.last;
      expect(pong['t'], 'pong');
      expect(pong['ts'], 42);
    });
  });
}
