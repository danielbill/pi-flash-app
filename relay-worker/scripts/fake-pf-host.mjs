#!/usr/bin/env node
// 本地联调用的假 PF 主机（协议 v0，见 docs/契约.md）。
// 用法：node tools/fake-pf-host.mjs [port=19876] [code=...]
// 同时拉起 relay（复用 relay-worker/fc/server.js 的配对逻辑）？不：relay 单独跑。
// 这里仅作为 host 连到已运行的 relay：RELAY=ws://127.0.0.1:19876/ws node tools/fake-pf-host.mjs
//
// 行为：配对成功后等 hello（二进制 JSON），回 welcome；
// 之后响应 sessions.list / session.open / session.subscribe / session.prompt 等，
// 并在 prompt 后推一条 session.update（模拟流式回答）。
import { WebSocket } from 'ws';

const relay = process.env.RELAY || 'ws://127.0.0.1:19876/ws';
const code = process.env.CODE || 'testcode_0123456789abcdef';
const password = process.env.PASSWORD || 'testpassword_0123456789abcdef';

function sendBin(ws, obj) {
  console.log('host send t=%s id=%s', obj.t, obj.id ?? '');
  ws.send(Buffer.from(JSON.stringify(obj), 'utf8'));
}

function makeSnapshot(key, messages, extra = {}) {
  return {
    key,
    file: key,
    cwd: 'D:\\ai_workspace\\pi-flash',
    running: false,
    streaming: false,
    waiting: false,
    bashRunning: false,
    phase: 'idle',
    status: '',
    messagesLoaded: true,
    messageCount: messages.length,
    messagesTruncated: false,
    messages,
    ...extra,
  };
}

function userMsg(text) {
  return {
    role: 'user',
    ts: Date.now(),
    endTs: Date.now(),
    blocks: [{ type: 'text', text }],
  };
}

function assistantMsg(text) {
  return {
    role: 'assistant',
    ts: Date.now(),
    endTs: Date.now(),
    blocks: [
      { type: 'thinking', text: '先想一想……' },
      { type: 'text', text },
      {
        type: 'toolCall',
        id: 'call_1',
        name: 'bash',
        args: '{"cmd":"echo hi"}',
        result: 'hi\n',
        isError: false,
        argsPartial: false,
        resultArrived: true,
      },
    ],
  };
}

const sessions = [
  {
    key: 'D:\\sessions\\demo.jsonl',
    id: 'demo',
    cwd: 'D:\\ai_workspace\\pi-flash',
    name: '演示会话',
    preview: '你好，介绍一下自己',
    messageCount: 2,
    modifiedMs: Date.now(),
    running: false,
    loaded: false,
    pinned: false,
    unread: false,
  },
  {
    key: 'D:\\sessions\\other.jsonl',
    id: 'other',
    cwd: 'D:\\ai_workspace\\pi-flash',
    name: '另一个会话',
    preview: '帮我看看这个 bug',
    messageCount: 4,
    modifiedMs: Date.now() - 60000,
    running: false,
    loaded: false,
    pinned: false,
    unread: false,
  },
];

const snapshots = new Map([
  [
    sessions[0].key,
    makeSnapshot(sessions[0].key, [
      userMsg('你好，介绍一下自己'),
      assistantMsg(
        '我是 Pi-Flash 远程演示会话。\n\n' +
          '## 块渲染对照\n\n' +
          '这段是**加粗**、*斜体*、`行内代码` 和 [链接](https://example.com) 的示例。\n\n' +
          '- 列表项一\n' +
          '- 列表项二，带 `code`\n\n' +
          '1. 第一步\n' +
          '2. 第二步\n\n' +
          '```dart\n' +
          'void main() {\n' +
          "  print('hello Pi-Flash');\n" +
          '}\n' +
          '```\n\n' +
          '| 项 | 值 |\n' +
          '| --- | --- |\n' +
          '| 状态 | 正常 |\n' +
          '| 设备 | 手机 |\n\n' +
          '> 引用：桌面怎么显示，手机就怎么显示。',
      ),
    ]),
  ],
  [
    sessions[1].key,
    makeSnapshot(sessions[1].key, [
      userMsg('帮我看看这个 bug'),
      assistantMsg('好的，我先看一下代码。'),
    ]),
  ],
]);

const ws = new WebSocket(`${relay}?code=${encodeURIComponent(code)}&role=host`);
let seq = 0;

ws.on('open', () => {
  console.log('fake host connected', relay);
  // 与真 PF 一致：每 20s 发一次 ping，APP 回 pong；不发的话 APP 65s 心跳超时会断线重连
  setInterval(() => {
    if (ws.readyState === 1) sendBin(ws, { t: 'ping', ts: Date.now() });
  }, 20000);
});

ws.on('message', (data, isBinary) => {
  if (!isBinary) {
    console.log('text from relay:', data.toString());
    return;
  }
  let frame;
  try {
    frame = JSON.parse(data.toString());
  } catch (e) {
    console.log('bad binary frame:', String(data).slice(0, 200));
    return;
  }
  console.log('host got frame t=%s id=%s method=%s', frame.t, frame.id ?? '', frame.method ?? '');
  if (frame.t === 'hello') {
    sendBin(ws, {
      t: 'welcome',
      v: 0,
      server: { name: 'Pi-Flash', version: '0.11.1', hostname: 'FAKE-PF' },
    });
    return;
  }
  if (frame.t === 'ping') {
    sendBin(ws, { t: 'pong', ts: frame.ts ?? null });
    return;
  }
  if (frame.t !== 'req') return;
  const { id, method, params } = frame;
  const ok = (result) => sendBin(ws, { t: 'res', id, ok: true, result });
  const err = (codeName, message) =>
    sendBin(ws, { t: 'res', id, ok: false, error: { code: codeName, message } });
  switch (method) {
    case 'sessions.list':
      return ok({ activeKey: sessions[0].key, sessions });
    case 'session.open': {
      const key = params?.key;
      const snap = snapshots.get(key);
      if (!snap) return err('not_found', '会话不存在');
      return ok(snap);
    }
    case 'session.subscribe': {
      const key = params?.key;
      const snap = snapshots.get(key);
      if (!snap) return err('not_loaded', '会话未加载');
      return ok(snap);
    }
    case 'session.prompt': {
      const key = params?.key;
      const text = params?.text ?? '';
      const snap = snapshots.get(key);
      if (!snap) return err('not_loaded', '会话未加载');
      snap.messages = [...snap.messages, userMsg(text)];
      snap.messageCount = snap.messages.length;
      ok({ accepted: true, key });
      // 流式推送演示：逐段追加 assistant 文本（约 120ms 一段），手机端逐段重解析 markdown
      const reply =
        `收到：${text}\n\n` +
        '- 这是流式推送演示：每 120ms 追加一段\n' +
        '- 手机端按块重新渲染\n\n' +
        '```text\n' +
        text +
        '\n```';
      const chunks = [];
      for (let i = 0; i < reply.length; i += 12) chunks.push(reply.slice(i, i + 12));
      const base = [...snap.messages];
      let acc = '';
      let i = 0;
      snap.running = true;
      snap.streaming = true;
      const timer = setInterval(() => {
        acc += chunks[i];
        i += 1;
        const done = i >= chunks.length;
        snap.messages = [...base, assistantMsg(acc)];
        snap.messageCount = snap.messages.length;
        if (done) {
          snap.running = false;
          snap.streaming = false;
          clearInterval(timer);
        }
        seq += 1;
        sendBin(ws, {
          t: 'evt',
          seq,
          event: { type: 'session.update', key, snapshot: snap },
        });
      }, 120);
      return;
    }
    case 'session.new': {
      const key = `D:\\sessions\\draft-${Date.now()}.jsonl`;
      const snap = makeSnapshot(key, []);
      const entry = {
        key,
        id: `draft-${Date.now()}`,
        cwd: 'D:\\ai_workspace\\pi-flash',
        name: '',
        preview: '',
        messageCount: 0,
        modifiedMs: Date.now(),
        running: false,
        loaded: true,
        pinned: false,
        unread: false,
      };
      sessions.unshift(entry);
      snapshots.set(key, snap);
      return ok({ key });
    }
    case 'session.abort':
      return ok({ aborted: true, key: params?.key ?? '' });
    case 'session.steer':
      return ok({ accepted: true, key: params?.key ?? '' });
    case 'session.history': {
      const snap = snapshots.get(params?.key);
      if (!snap) return err('not_loaded', '会话未加载');
      return ok(snap);
    }
    case 'session.unsubscribe':
      return ok({ ok: true });
    default:
      return err('unknown_method', `未知方法 ${method}`);
  }
});

ws.on('close', () => {
  console.log('fake host closed');
  process.exit(0);
});
ws.on('error', (e) => {
  console.error('fake host error', e.message);
  process.exit(1);
});
