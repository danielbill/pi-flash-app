#!/usr/bin/env node
// Pi-Flash 本地引擎桥：契约 v0 服务端（手机本地模式的「嵌入式 PF」）。
//
// 职责 = 桌面 crates/app/src/remote/* 的等价物：
//   1. 起 pi（--mode rpc，JSONL stdio）并守护
//   2. 监听 ws://127.0.0.1:<port>/ws，等 APP 连入（role=guest）
//   3. hello/welcome 认证、req/res 分发、evt 推送
//
// 契约单一事实源：PF 仓库 crates/pi-link/src/remoting.rs。本文件是它的第二实现。
// 环境变量（EngineService 注入）：PF_BRIDGE_PORT / PF_BRIDGE_TOKEN / HOME / PI_CODING_AGENT_DIR
//
// 零第三方依赖：WS 用 Node 内置 http + 手写 RFC6455（与 relay-worker/fc/server.js 同款做法）。

import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { createHash, timingSafeEqual } from "node:crypto";
import { readFileSync, existsSync, readdirSync, statSync, mkdirSync, openSync, readSync, closeSync } from "node:fs";
import { join, dirname } from "node:path";
import { homedir, hostname } from "node:os";
import { fileURLToPath } from "node:url";

const PROTO_VERSION = 0;
const PORT = Number(process.env.PF_BRIDGE_PORT || 0);
const TOKEN = process.env.PF_BRIDGE_TOKEN || "";
if (!PORT || !TOKEN) { console.error("PF_BRIDGE_PORT/TOKEN required"); process.exit(2); }

const MAX_FRAME_BYTES = 1024 * 1024;
const SNAPSHOT_TAIL_MESSAGES = 60;
const FIELD_TEXT_CAP = 16 * 1024;
const TRUNCATED_SUFFIX = "\n…[truncated]";
const AUTH_MAX_FAILS = 3;
const AUTH_COOLDOWN_MS = 30_000;
const PING_INTERVAL_MS = 20_000;
const IDLE_TIMEOUT_MS = 65_000;

const HERE = dirname(fileURLToPath(import.meta.url));
const PI_CLI = join(HERE, "node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js");

const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

// ---------- 文本截断（同 remoting::cap_text） ----------

function capText(s, max = FIELD_TEXT_CAP) {
  if (typeof s !== "string") return s ?? "";
  if (Buffer.byteLength(s, "utf8") <= max) return s;
  let out = "";
  let n = 0;
  for (const ch of s) {
    const b = Buffer.byteLength(ch, "utf8");
    if (n + b > max) break;
    out += ch; n += b;
  }
  return out + TRUNCATED_SUFFIX;
}

// ---------- pi 子进程（JSONL RPC） ----------

class PiRpc {
  constructor(cwd) {
    this.cwd = cwd;
    this.proc = null;
    this.waiters = new Map();     // command -> [{resolve,reject,timer}]
    this.listeners = new Set();
    this.onExit = null;
    this.out = "";
  }
  start() {
    const proc = spawn(process.execPath, [PI_CLI, "--mode", "rpc"], {
      cwd: this.cwd,
      stdio: ["pipe", "pipe", "pipe"],
      env: process.env,
    });
    this.proc = proc;
    proc.stdout.on("data", (d) => this.#onData(d));
    proc.stderr.on("data", (d) => log("pi stderr:", d.toString("utf8").trim().slice(0, 300)));
    proc.on("exit", (code, sig) => {
      log("pi exited code=" + code + " sig=" + sig);
      for (const [, ws] of this.waiters) for (const w of ws) { clearTimeout(w.timer); w.reject(new Error("pi exited")); }
      this.waiters.clear();
      this.onExit?.(code);
    });
    log("pi spawned pid=" + proc.pid + " cwd=" + this.cwd);
    return proc;
  }
  #onData(d) {
    this.out += d.toString("utf8");
    let i;
    while ((i = this.out.indexOf("\n")) >= 0) {
      const line = this.out.slice(0, i);
      this.out = this.out.slice(i + 1);
      if (!line.trim()) continue;
      let msg;
      try { msg = JSON.parse(line); } catch { continue; }
      if (msg.type === "response") {
        const q = this.waiters.get(msg.command);
        const w = q?.shift();
        if (w) { clearTimeout(w.timer); this.waiters.delete(msg.command); w.resolve(msg); }
      } else {
        for (const l of this.listeners) { try { l(msg); } catch (e) { log("listener error", e?.message); } }
      }
    }
  }
  /** 同一 command 串行（pi 响应只带 command 名，并发会错配）。 */
  request(cmd, params = {}, timeoutMs = 30_000) {
    const run = () => new Promise((resolve, reject) => {
      const rec = { type: cmd, ...params };
      const w = { resolve, reject, timer: null };
      w.timer = setTimeout(() => {
        const q = this.waiters.get(cmd);
        if (q) { const k = q.indexOf(w); if (k >= 0) q.splice(k, 1); }
        reject(new Error("pi rpc timeout: " + cmd));
      }, timeoutMs);
      if (!this.waiters.has(cmd)) this.waiters.set(cmd, []);
      this.waiters.get(cmd).push(w);
      this.proc.stdin.write(JSON.stringify(rec) + "\n");
    });
    this.chains = this.chains || {};
    const prev = this.chains[cmd] || Promise.resolve();
    const next = prev.then(run, run);
    this.chains[cmd] = next.catch(() => {});
    return next;
  }
  onEvent(fn) { this.listeners.add(fn); return () => this.listeners.delete(fn); }
  kill() { try { this.proc?.kill("SIGTERM"); } catch {} }
}

// ---------- 会话表 ----------

/** 手机本地：会话文件直接落 $HOME/.pi/agent/sessions/<cwd-slug>/*.jsonl（pi 自己写）。 */
class SessionTable {
  constructor(agentDir) {
    this.agentDir = agentDir;
    this.sessions = new Map();  // key(path) -> info
    this.metaCache = new Map(); // key(path) -> {mtimeMs, size, preview, name, messageCount}
  }
  get root() { return join(this.agentDir, "sessions"); }
  scan() {
    const out = new Map();
    if (!existsSync(this.root)) return out;
    for (const d of readdirSync(this.root)) {
      const dir = join(this.root, d);
      if (!statSync(dir).isDirectory()) continue;
      for (const f of readdirSync(dir)) {
        if (!f.endsWith(".jsonl")) continue;
        const p = join(dir, f);
        const st = statSync(p);
        const meta = this.#meta(p, st);
        out.set(p, { key: p, id: f.replace(/\.jsonl$/, ""), mtimeMs: st.mtimeMs, size: st.size, ...meta });
      }
    }
    this.sessions = out;
    return out;
  }
  /** 读 jsonl 前 256KB 抽 preview/name/messageCount，按 mtime+size 缓存。 */
  #meta(p, st) {
    const hit = this.metaCache.get(p);
    if (hit && hit.mtimeMs === st.mtimeMs && hit.size === st.size) return hit;
    let preview = ""; let name = ""; let count = 0;
    try {
      const len = Math.min(st.size, 256 * 1024);
      const buf = Buffer.alloc(len);
      const fd = openSync(p, "r");
      const n = readSync(fd, buf, 0, len, 0);
      closeSync(fd);
      for (const line of buf.subarray(0, n).toString("utf8").split("\n")) {
        if (!line) continue;
        let j; try { j = JSON.parse(line); } catch { break; } // 末行可能被截断
        if (j.type === "session_info" && j.name) name = String(j.name);
        if (j.type === "message") {
          count++;
          const m = j.message || {};
          if (!preview && m.role === "user") {
            let t = "";
            if (typeof m.content === "string") t = m.content;
            else if (Array.isArray(m.content)) t = m.content.filter((c) => c && c.type === "text").map((c) => c.text).join(" ");
            preview = String(t || "").replace(/\s+/g, " ").trim().slice(0, 120);
          }
        }
      }
    } catch { /* 读不了就当空 */ }
    const meta = { mtimeMs: st.mtimeMs, size: st.size, preview, name, messageCount: count };
    this.metaCache.set(p, meta);
    return meta;
  }
}

// ---------- 快照（从 pi 事件流维护） ----------

class LiveSession {
  constructor(rpc) {
    this.rpc = rpc;
    this.messages = [];      // 契约 v0 的 Msg 形状
    this.running = false;
    this.streaming = false;
    this.current = null;     // {key, file, cwd}
    this.dirty = true;
    this.seq = 0;
  }
  reset() { this.messages = []; this.running = false; this.streaming = false; this.current = null; this.dirty = true; }

  /** 把 pi 的 message（assistant/user/toolResult）转成契约 v0 的 Msg。 */
  static toMsg(m) {
    const role = m.role === "assistant" || m.role === "user" ? m.role : (m.role === "toolResult" ? "toolResult" : m.role);
    const ts = typeof m.timestamp === "number" ? m.timestamp : Date.parse(m.timestamp || "") || 0;
    const blocks = [];
    for (const c of m.content || []) {
      if (typeof c === "string") { blocks.push({ type: "text", text: capText(c) }); continue; }
      switch (c.type) {
        case "text": blocks.push({ type: "text", text: capText(c.text) }); break;
        case "thinking": blocks.push({ type: "thinking", text: capText(c.thinking) }); break;
        case "toolCall": blocks.push({ type: "toolCall", id: c.id, name: c.name, args: capText(JSON.stringify(c.arguments ?? {})), result: "", isError: false, argsPartial: false, resultArrived: false }); break;
        case "image": blocks.push({ type: "image", mime: c.mimeType, data: "", omitted: true }); break;
      }
    }
    return { role, ts, endTs: ts, blocks, message: m };
  }
  applyEvent(ev) {
    switch (ev.type) {
      case "agent_start": this.running = true; this.streaming = true; this.dirty = true; break;
      case "agent_end": this.running = false; this.streaming = false; this.dirty = true; break;
      case "message_start": {
        const msg = LiveSession.toMsg(ev.message);
        this.pushOrMerge(msg);
        this.streaming = true; this.dirty = true;
        break;
      }
      case "message_end": {
        const msg = LiveSession.toMsg(ev.message);
        this.pushOrMerge(msg);
        this.dirty = true; break;
      }
      case "toolcall_start": /* 等结果 */ break;
      case "toolcall_end": {
        const last = this.messages[this.messages.length - 1];
        if (last) {
          for (const b of last.blocks) if (b.type === "toolCall" && b.id === ev.toolCallId) {
            b.result = capText(typeof ev.result === "string" ? ev.result : JSON.stringify(ev.result));
            b.resultArrived = true; b.isError = !!ev.isError;
          }
        }
        this.dirty = true; break;
      }
      case "turn_start": case "turn_end": this.dirty = true; break;
      case "agent_end": break;
      case "get_state_response": break;
      // 扩展 UI、询问卡等 v0 不处理
    }
  }
  pushOrMerge(msg) {
    const last = this.messages[this.messages.length - 1];
    if (last && last.message === msg.message) { this.messages[this.messages.length - 1] = msg; return; }
    // 同 role 且 ts 相同 → 当作同一轮的分片合并（流式）
    const i = this.messages.findIndex((x) => x.ts === msg.ts && x.role === msg.role);
    if (i >= 0) this.messages[i] = msg;
    else this.messages.push(msg);
  }
  /** 从 pi get_messages 的全量重放建表。 */
  loadFromHistory(messages) {
    this.messages = messages.map(LiveSession.toMsg);
    this.dirty = true;
  }
  snapshot() {
    const total = this.messages.length;
    const start = Math.max(0, total - SNAPSHOT_TAIL_MESSAGES);
    const st = this.messages[start];
    const model = this.state?.model;
    return {
      key: this.current?.key || "", file: this.current?.file || null, cwd: this.current?.cwd || "",
      running: this.running, streaming: this.streaming, waiting: false, bashRunning: false,
      phase: this.streaming ? "streaming" : (this.running ? "running" : "idle"),
      status: "", model: model ? { id: model.id, name: model.name, provider: model.provider, contextWindow: model.contextWindow } : null,
      title: this.title || null, toolsPreset: "", planEnabled: false, messagesLoaded: true,
      messageCount: total, messagesTruncated: start > 0,
      messages: this.messages.slice(start).map((m) => { const { message, ...rest } = m; return rest; }),
    };
  }
}

// ---------- WS（RFC6455 最小实现，仅服务端、仅 127.0.0.1） ----------

class WsConn {
  constructor(socket, onText, onBinary, onClose) {
    this.s = socket; this.onText = onText; this.onBinary = onBinary; this.onClose = onClose;
    this.buf = Buffer.alloc(0); this.open = true; this.fragments = []; this.fragOp = 0;
    socket.on("data", (d) => this.#onData(d));
    socket.on("close", () => { this.open = false; this.onClose?.(); });
    socket.on("error", () => { this.open = false; this.onClose?.(); });
  }
  #onData(d) {
    this.buf = Buffer.concat([this.buf, d]);
    for (;;) {
      if (this.buf.length < 2) return;
      const b0 = this.buf[0], b1 = this.buf[1];
      const fin = (b0 & 0x80) !== 0, op = b0 & 0x0f, masked = (b1 & 0x80) !== 0;
      let len = b1 & 0x7f, off = 2;
      if (len === 126) { if (this.buf.length < 4) return; len = this.buf.readUInt16BE(2); off = 4; }
      else if (len === 127) { if (this.buf.length < 10) return; len = Number(this.buf.readBigUInt64BE(2)); off = 10; }
      if (len > MAX_FRAME_BYTES) { this.close(1009); return; }
      const maskLen = masked ? 4 : 0;
      if (this.buf.length < off + maskLen + len) return;
      const mask = masked ? this.buf.subarray(off, off + 4) : null;
      const payload = Buffer.from(this.buf.subarray(off + maskLen, off + maskLen + len));
      if (mask) for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
      this.buf = this.buf.subarray(off + maskLen + len);
      if (op === 0x8) { this.open = false; this.#sendFrame(0x8, Buffer.alloc(0)); this.onClose?.(); this.s.destroy(); return; }
      if (op === 0x9) { this.#sendFrame(0xA, payload); continue; }
      if (op === 0xA) continue;
      if (op === 0x0) { this.fragments.push(payload); if (fin) { const full = Buffer.concat(this.fragments); this.fragments = []; (this.fragOp === 1 ? this.onText : this.onBinary)?.(full); } continue; }
      if (!fin) { this.fragments = [payload]; this.fragOp = op; continue; }
      if (op === 0x1) this.onText?.(payload); else this.onBinary?.(payload);
    }
  }
  #sendFrame(op, payload) {
    if (!this.open) return;
    const len = payload.length;
    let hdr;
    if (len < 126) { hdr = Buffer.from([0x80 | op, len]); }
    else if (len < 65536) { hdr = Buffer.alloc(4); hdr[0] = 0x80 | op; hdr[1] = 126; hdr.writeUInt16BE(len, 2); }
    else { hdr = Buffer.alloc(10); hdr[0] = 0x80 | op; hdr[1] = 127; hdr.writeBigUInt64BE(BigInt(len), 2); }
    try { this.s.write(Buffer.concat([hdr, payload])); } catch { this.open = false; this.onClose?.(); }
  }
  sendBinary(buf) { this.#sendFrame(0x2, buf); }
  sendText(s) { this.#sendFrame(0x1, Buffer.from(s, "utf8")); }
  close(code = 1000) { this.#sendFrame(0x8, Buffer.from([code >> 8, code & 0xff])); this.open = false; setTimeout(() => this.s.destroy(), 50); }
}

// ---------- Gateway（契约 v0） ----------

class Gateway {
  constructor(rpc, table) {
    this.rpc = rpc; this.table = table;
    this.authed = false; this.failStreak = 0; this.cooldownUntil = 0;
    this.seq = 0; this.sub = null;   // {key}
    this.live = new LiveSession(rpc);
    this.lastInbound = Date.now();
    this.pingTimer = null; this.pushTimer = null;
    this.tickCount = 0;
  }
  send(v) { this.conn?.sendBinary(Buffer.from(JSON.stringify(v), "utf8")); }
  onFrame(bytes) {
    this.lastInbound = Date.now();
    if (bytes.length > MAX_FRAME_BYTES) return this.conn.close(1009);
    let f; try { f = JSON.parse(bytes.toString("utf8")); } catch { return; }
    if (f.t === "hello") return this.#hello(f);
    if (f.t === "ping") return this.send({ t: "pong", ...(f.ts !== undefined ? { ts: f.ts } : {}) });
    if (f.t === "pong") return;
    if (!this.authed) {
      if (f.t === "req") this.send({ t: "res", id: f.id, ok: false, error: { code: "unauthenticated", message: "先 hello" } });
      return;
    }
    if (f.t === "req") this.#dispatch(f);
  }
  #hello(f) {
    const now = Date.now();
    if (now < this.cooldownUntil) return this.send({ t: "auth_fail", code: "throttled", message: "稍后再试", retryAfterMs: this.cooldownUntil - now });
    if (f.v !== PROTO_VERSION) return this.send({ t: "auth_fail", code: "unsupported_version", message: "协议版本不支持" });
    const given = Buffer.from(String(f.password || ""));
    const want = Buffer.from(TOKEN);
    if (given.length !== want.length || !timingSafeEqual(given, want)) {
      this.failStreak++;
      if (this.failStreak >= AUTH_MAX_FAILS) { this.failStreak = 0; this.cooldownUntil = now + AUTH_COOLDOWN_MS; return this.send({ t: "auth_fail", code: "throttled", message: "错误次数过多", retryAfterMs: AUTH_COOLDOWN_MS }); }
      return this.send({ t: "auth_fail", code: "bad_password", message: "口令错误" });
    }
    this.authed = true; this.failStreak = 0; this.cooldownUntil = 0; this.seq = 0; this.sub = null;
    log("phone authed:", f.device?.name || "?", f.device?.platform || "?");
    this.send({ t: "welcome", v: PROTO_VERSION, server: { name: "Pi-Flash (local)", version: process.env.PF_VERSION || "dev", hostname: hostname() } });
    this.#startKeepalive();
  }
  #startKeepalive() {
    clearInterval(this.pingTimer); clearInterval(this.pushTimer);
    this.pingTimer = setInterval(() => this.send({ t: "ping", ts: Date.now() }), PING_INTERVAL_MS);
    this.pushTimer = setInterval(() => this.#push(), 120);
  }
  async #dispatch(f) {
    const { id, method, params = {} } = f;
    try {
      const result = await this.#handle(method, params);
      this.send({ t: "res", id, ok: true, result });
    } catch (e) {
      const [code, message] = e.remote ? [e.remote.code, e.remote.message] : ["internal", "内部错误"];
      this.send({ t: "res", id, ok: false, error: { code, message } });
    }
  }
  remoteError(code, message) { const e = new Error(message); e.remote = { code, message }; return e; }
  async #handle(method, params) {
    switch (method) {
      case "sessions.list": return this.#sessionsList();
      case "session.open": return this.#open(params.key);
      case "session.history": return this.#history(params.key);
      case "session.subscribe": return this.#subscribe(params.key);
      case "session.unsubscribe": this.sub = null; return { ok: true };
      case "session.prompt": return this.#prompt(params.text);
      case "session.steer": return this.#steer(params.text);
      case "session.abort": await this.rpc.request("abort"); return { aborted: true, key: this.live.current?.key || "" };
      case "session.new": return this.#new();
      default: throw this.remoteError("unknown_method", method);
    }
  }
  #sessionsList() {
    const t = this.table.scan();
    const sessions = [...t.values()].sort((a, b) => b.mtimeMs - a.mtimeMs).map((s) => ({
      key: s.key, id: s.id, cwd: "", name: s.name || "", preview: s.preview || "", messageCount: s.messageCount || 0, modifiedMs: Math.round(s.mtimeMs),
      running: false, loaded: s.key === this.live.current?.key, pinned: false, unread: false,
    }));
    return { activeKey: this.live.current?.key || "", sessions };
  }
  async #open(key) {
    if (this.live.current?.key === key) return this.live.snapshot();
    const st = statSafe(key);
    if (!st) throw this.remoteError("not_found", "会话不存在");
    await this.rpc.request("switch_session", { sessionPath: key });
    this.live.reset();   // 注意：reset 会清 current，必须先 reset 再设 current
    this.live.current = { key, file: key, cwd: this.rpc.cwd };
    const hist = await this.rpc.request("get_messages");
    this.live.loadFromHistory(hist.data?.messages || []);
    return this.live.snapshot();
  }
  async #history(key) {
    if (this.live.current?.key !== key) throw this.remoteError("not_loaded", "先 session.open");
    const hist = await this.rpc.request("get_messages");
    this.live.loadFromHistory(hist.data?.messages || []);
    return { messages: this.live.messages.map((m) => { const { message, ...rest } = m; return rest; }) };
  }
  #subscribe(key) {
    if (this.live.current?.key !== key) throw this.remoteError("not_loaded", "先 session.open");
    this.sub = { key };
    return this.live.snapshot();
  }
  async #prompt(text) {
    text = String(text || "").trim();
    if (!text) throw this.remoteError("bad_request", "text 为空");
    if (!this.live.current) await this.#new();
    const t0 = Date.now();
    log("prompt → pi (" + text.length + "ch) key=" + this.live.current.key);
    await this.rpc.request("prompt", { message: text });
    log("prompt ← pi acked in " + (Date.now() - t0) + "ms");
    return { accepted: true, key: this.live.current.key };
  }
  async #steer(text) {
    text = String(text || "").trim();
    if (!text) throw this.remoteError("bad_request", "text 为空");
    if (!this.live.current) await this.#new();
    await this.rpc.request("steer", { message: text });
    return { accepted: true, key: this.live.current.key };
  }
  async #new() {
    const r = await this.rpc.request("new_session");
    this.live.reset();
    const st = await this.rpc.request("get_state").catch(() => null);
    const sf = st?.data?.sessionFile;
    if (sf) {
      const cwd = st.data?.cwd || this.rpc.cwd;
      this.live.current = { key: sf, file: sf, cwd };
    }
    this.live.dirty = true;
    return { key: this.live.current?.key || "" };
  }
  onPiEvent(ev) {
    this.live.applyEvent(ev);
    if (ev.type === "agent_end" || ev.type === "message_end") this.live.dirty = true;
  }
  #push() {
    // 事件驱动 + 节拍合并（同 PF 596f883e）：脏了才推，流式节流 200ms
    if (!this.conn || !this.authed || !this.sub) return;
    this.tickCount++;
    if (!this.live.dirty) return;
    const now = Date.now();
    if (now - (this.lastPush || 0) < 200) return;
    this.live.dirty = false; this.lastPush = now;
    this.send({ t: "evt", seq: ++this.seq, event: { type: "session.update", key: this.live.current?.key || "", snapshot: this.live.snapshot() } });
  }
  onClosed() {
    clearInterval(this.pingTimer); clearInterval(this.pushTimer);
    this.authed = false; this.sub = null;
  }
}

function statSafe(p) { try { return statSync(p); } catch { return null; } }

// ---------- main ----------

const rpc = new PiRpc(process.cwd() || homedir());
let gateway = null;
rpc.onEvent((ev) => gateway?.onPiEvent(ev));
rpc.onExit = (code) => {
  log("pi died, respawning in 1s");
  setTimeout(() => rpc.start(), 1000);
};
rpc.start();

const server = createServer((req, res) => {
  const url = new URL(req.url, "http://127.0.0.1");
  if (url.pathname === "/health") { res.writeHead(200, { "content-type": "text/plain" }); return res.end("pf-bridge ok"); }
  res.writeHead(404); res.end();
});
server.on("upgrade", (req, socket) => {
  const url = new URL(req.url, "http://127.0.0.1");
  if (url.pathname !== "/ws" || url.searchParams.get("role") !== "guest") { socket.destroy(); return; }
  const key = req.headers["sec-websocket-key"];
  if (!key) { socket.destroy(); return; }
  const accept = createHash("sha1").update(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  socket.write(
    "HTTP/1.1 101 Switching Protocols\r\n" +
    "Upgrade: websocket\r\n" +
    "Connection: Upgrade\r\n" +
    `Sec-WebSocket-Accept: ${accept}\r\n\r\n`,
  );
  socket.setNoDelay(true);
  const g = new Gateway(rpc, new SessionTable(process.env.PI_CODING_AGENT_DIR || join(homedir(), ".pi/agent")));
  const conn = new WsConn(socket, (b) => g.onFrame(b), (b) => g.onFrame(b), () => { g.onClosed(); if (gateway === g) gateway = null; log("phone disconnected"); });
  g.conn = conn;
  gateway = g;
  // 本地没有 relay 配对环节：连上即视为 paired，客户端才会发 hello
  conn.sendText(JSON.stringify({ type: "paired" }));
  log("phone connected");
});
server.listen(PORT, "127.0.0.1", () => log("pf-bridge listening on 127.0.0.1:" + PORT));
