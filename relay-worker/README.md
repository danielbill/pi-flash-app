# pf-relay

PF 远程链路的自营撮合点/兜底盲中继（Cloudflare Workers 免费层）。

- 协议：`GET /ws?code=<会话码>&role=host|guest`（WebSocket）
- 语义：host 先连挂起，guest 后连配对；配对后二进制帧原样互转
- 零知识：不解析、不落盘、不存任何内容；DO 用 Hibernation API，空闲不计时长
- 容量（免费层）：入站消息 20:1 折算、出站免费、带宽不限——个人使用余量两个数量级（见 PF 仓库调研笔记 §8.5）

## 线上地址（2026-12-27 上线）

- 自定义域：`https://piflash.dpdns.org`（健康检查 `/health` → `pf-relay ok`，国内直连可用）
- WS：`wss://piflash.dpdns.org/ws?code=<会话码>&role=host|guest`
- 域名：DigitalPlat 免费域名 `piflash.dpdns.org`，NS 改为 CF 分配的 `dean.ns.cloudflare.com` / `margaret.ns.cloudflare.com`
- Worker `pf-app`，自定义域绑定写在 `wrangler.toml` 的 `routes = [{ pattern = "piflash.dpdns.org", custom_domain = true }]`
- 冒烟：`node test/prod-smoke.mjs`（默认打线上；`RELAY_WS_BASE=ws://127.0.0.1:8791/ws` 可打本地 `wrangler dev`）

## 部署

```bash
cd relay-worker
npx wrangler login     # 浏览器点 Allow，一次
npx wrangler deploy    # 产出 https://pf-relay.<账号名>.workers.dev
```

国内稳连需绑自定义域（`workers.dev` 子域在境内基本被污染）：

```bash
# dashboard 或 wrangler 完成域名接入后：
npx wrangler deploy    # wrangler.toml 加 routes 即可
```

## 实现踩点

- `Relay` 必须 `extends DurableObject`（`import { DurableObject } from "cloudflare:workers"`），否则 `this.ctx` 为 undefined
- 不要依赖 `ws.tags`（miniflare 未实现）；用 `this.ctx.getWebSockets(role)` + includes 判断对端
- **不能在返回 101 响应之前 `ws.send()`**：本地 miniflare 能过，线上会握手卡死。配对通知用 `setTimeout(..., 0)` 推迟到响应之后发
- 国内→CF 免费线路（落 LAX）握手偶发抖动：实测约 10% 的 WS 连接握手卡 >10s、成功握手 0.9~7.7s，面板无任何 Error。客户端必须带握手超时 + 重试
- `[observability] enabled = true` 已开，日志看 CF 面板 Workers → pf-app → Observability → Events

## 红线

- 本目录代码独立实现（协议思想参考 dsh-go-relay，**不拷贝其 AGPL 代码**）
- 会话码 = 唯一凭据，必须 ≥16 位随机；同 code 同角色连接拒绝
- 不加任何持久化逻辑（保持零知识性质）
