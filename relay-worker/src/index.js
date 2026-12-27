// pf-relay v0：盲中继（独立实现，非 dsh-go-relay 代码拷贝）
// 设计：零知识（只转发二进制帧，不落盘、不解析内容）、无状态（DO 可休眠）。
// 协议：ws://<host>/ws?code=<会话码>&role=host|guest
//   - host 先连（PF 出站注册，挂起等待）
//   - guest 后连（APP），配对成功后双向透传
//   - 文本帧 = 控制帧（paired / peer-lost）；二进制帧 = 数据帧原样转发
//   - 第三方连接同一 code 直接拒绝（code 即能力凭据，须足够随机）

import { DurableObject } from "cloudflare:workers";

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/ws") {
      const code = url.searchParams.get("code") || "";
      const role = url.searchParams.get("role") || "";
      if (!/^[a-zA-Z0-9_-]{16,128}$/.test(code)) {
        return new Response("invalid code", { status: 400 });
      }
      if (role !== "host" && role !== "guest") {
        return new Response("invalid role", { status: 400 });
      }
      const id = env.RELAY.idFromName(code);
      try {
        return await env.RELAY.get(id).fetch(request);
      } catch (e) {
        console.error("relay fetch failed", e);
        return new Response("relay error", { status: 500 });
      }
    }
    if (url.pathname === "/health") {
      return new Response("pf-relay ok");
    }
    return new Response("pf-relay v0", { status: 200 });
  },
};

const OTHER = { host: "guest", guest: "host" };

export class Relay extends DurableObject {
  async fetch(request) {
    try {
      const url = new URL(request.url);
      const role = url.searchParams.get("role");

      if (request.headers.get("Upgrade") !== "websocket") {
        return new Response("expected websocket", { status: 426 });
      }

      // 同角色重复连接：拒绝（一个 code 只允许 host+guest 各一个）
      const same = this.ctx.getWebSockets(role);
      if (same.length > 0) {
        return new Response("role busy", { status: 409 });
      }

      const peer = this.ctx.getWebSockets(OTHER[role]);
      const paired = peer.length > 0;

      const webSocketPair = new WebSocketPair();
      this.ctx.acceptWebSocket(webSocketPair[1], [role]);

      if (paired) {
        setTimeout(() => {
          try {
            webSocketPair[1].send(JSON.stringify({ type: "paired" }));
            peer[0].send(JSON.stringify({ type: "paired" }));
          } catch (e) {
            console.error("paired send failed", e);
          }
        }, 0);
      }

      return new Response(null, { status: 101, webSocket: webSocketPair[0] });
    } catch (e) {
      console.error("relay do fetch failed", e);
      return new Response("relay error", { status: 500 });
    }
  }

  _peerOf(ws) {
    // 不用 ws.tags（miniflare 未实现），按 websocket 归属判断角色
    if (this.ctx.getWebSockets("host").includes(ws)) return this.ctx.getWebSockets("guest")[0];
    return this.ctx.getWebSockets("host")[0];
  }

  async webSocketMessage(ws, message) {
    const peer = this._peerOf(ws);
    if (!peer) return;
    if (typeof message !== "string") {
      // 数据帧：转发给对端（原样二进制）
      peer.send(message);
      return;
    }
    // 控制帧：仅允许客户端侧的打洞候选（v0 不处理，忽略未知文本）
    if (this._isCandidate(message)) peer.send(message);
  }

  async webSocketClose(ws) {
    const peer = this._peerOf(ws);
    if (peer) peer.send(JSON.stringify({ type: "peer-lost" }));
  }

  _isCandidate(text) {
    try {
      const j = JSON.parse(text);
      return j && j.type === "candidate";
    } catch {
      return false;
    }
  }
}
