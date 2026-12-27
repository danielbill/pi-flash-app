// pf-relay-fc v0：盲中继（阿里云函数计算 FC 3.0 自定义运行时版）
// 与 CF 版同协议：ws://<host>/ws?code=<会话码>&role=host|guest
// 差异：无 Durable Objects → 用「最大实例数 = 1」保证配对双方落在同一实例，
//       配对表常驻内存（个人/自用规模足够）。
// 安全语义不变：零知识（不落盘不解析）、code 即凭据、同 code 同角色拒绝。

const http = require("http");
const { WebSocketServer } = require("ws");

const PORT = Number(process.env.FC_SERVER_PORT || 9000);
const server = http.createServer((req, res) => {
  const u = new URL(req.url, "http://x");
  if (u.pathname === "/health") {
    res.writeHead(200);
    res.end("pf-relay-fc ok");
    return;
  }
  res.writeHead(200, { "content-type": "text/plain; charset=utf-8" });
  res.end("pf-relay-fc v0");
});

const wss = new WebSocketServer({ server });

// code -> { host, guest }
const sessions = new Map();
const OTHER = { host: "guest", guest: "host" };

wss.on("connection", (ws, req) => {
  const u = new URL(req.url, "http://x");
  const code = u.searchParams.get("code") || "";
  const role = u.searchParams.get("role");
  if (!/^[a-zA-Z0-9_-]{16,128}$/.test(code) || !(role in OTHER)) {
    ws.close(4000, "bad request");
    return;
  }
  let s = sessions.get(code);
  if (!s) {
    s = {};
    sessions.set(code, s);
  }
  if (s[role]) {
    ws.close(4001, "role busy");
    return;
  }
  s[role] = ws;

  const peer = s[OTHER[role]];
  ws.send(JSON.stringify({ type: peer ? "paired" : "waiting" }));
  if (peer) peer.send(JSON.stringify({ type: "paired" }));

  ws.on("message", (data, isBinary) => {
    const p = s && s[OTHER[role]];
    if (p && p.readyState === 1) p.send(data, { binary: isBinary });
  });
  ws.on("close", () => {
    const sess = sessions.get(code);
    if (!sess) return;
    const p = sess[OTHER[role]];
    if (p && p.readyState === 1) p.send(JSON.stringify({ type: "peer-lost" }));
    if (sess[role] === ws) {
      delete sess[role];
      if (!sess.host && !sess.guest) sessions.delete(code);
    }
  });
  ws.on("error", () => {});
});

// 清理空会话，防止 Map 膨胀
setInterval(() => {
  for (const [code, s] of sessions) {
    if (!s.host && !s.guest) sessions.delete(code);
  }
}, 30_000);

server.listen(PORT, () => console.log("pf-relay-fc listening on " + PORT));
