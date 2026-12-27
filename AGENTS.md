# Pi-Flash APP（pi-flash-app）

PF（pi-flash 桌面端）的远程伴侣 APP：手机远程对话/操控家里的 PF。

## 技术栈（已定，见 PF 仓库 docs/调研/EasyTier-直连PF远程APP方案调研-20261227.md §8）

- Flutter + Dart（Riverpod 手写 Notifier，不用 codegen），Android 先行
- 架构借鉴 dsh-Go（D:/github/dsh-go-command-docs/docs/architecture.md），**只借架构不拷代码（dsh-Go 是 AGPL-3.0）**
- 只对接 PF 一个远程 Host；无本机引擎、无第三方网关
- 传输层：自建 relay + 打洞（照 dsh_remote 形状），协议契约以 PF 侧为准

## 结构规划

```
app/            Flutter 主工程（flutter create 生成后填入）
packages/
  pf_client/    纯 Dart 协议客户端（unary RPC + 事件流 + transcript）
  pf_remote/    传输层（relay/打洞/Noise）
  pf_ui/        设计系统与聊天组件
docs/           契约与设计笔记
```

## 红线

- **契约单一事实源在 PF 侧**：本仓只消费契约（docs/契约.md 记录当前版本），不反推 PF 内部结构；契约变更先改 PF 侧
- 不拷贝 dsh-Go 代码（AGPL 传染）；架构/交互可借鉴，实现独立重写
- 密钥/token 不入仓、不落日志
- 快进 origin/main，只暂存明确路径，禁 `git add .`

## 验证

- SDK：`D:\sdk\flutter`（PATH 已配；国内镜像 PUB_HOSTED_URL / FLUTTER_STORAGE_BASE_URL）
- `(cd app && flutter analyze && flutter test)`
- `(cd packages/pf_client && dart analyze && dart test)`
