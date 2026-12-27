# pf-relay

PF 远程链路的自营撮合点/兜底盲中继（Cloudflare Workers 免费层）。

- 协议：`GET /ws?code=<会话码>&role=host|guest`（WebSocket）
- 语义：host 先连挂起，guest 后连配对；配对后二进制帧原样互转
- 零知识：不解析、不落盘、不存任何内容；DO 用 Hibernation API，空闲不计时长
- 容量（免费层）：入站消息 20:1 折算、出站免费、带宽不限——个人使用余量两个数量级（见 PF 仓库调研笔记 §8.5）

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

## 红线

- 本目录代码独立实现（协议思想参考 dsh-go-relay，**不拷贝其 AGPL 代码**）
- 会话码 = 唯一凭据，必须 ≥16 位随机；同 code 同角色连接拒绝
- 不加任何持久化逻辑（保持零知识性质）
