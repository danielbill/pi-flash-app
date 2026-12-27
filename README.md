# pi-flash-app

PF（pi-flash）远程伴侣 APP：手机 ↔ 家里 PF 直连对话。

- 平台：Android 先行（iOS 后续）
- 栈：Flutter + Dart，手写 ChangeNotifier 状态机
- 架构借鉴 [dsh-Go](https://github.com/ccch1mneyyy/dsh-Go)（AGPL-3.0，只借架构不拷代码）
- 契约：PF 侧远程外壳 API（见 `docs/契约.md`），单一事实源在 PF 仓库

## 现状（2026-12-27，v0 MVP）

- 中继：Cloudflare Worker 盲中继 `wss://piflash.dpdns.org/ws`（`relay-worker/`），已上线。
- 协议客户端：`packages/pf_client`（纯 Dart，`dart test` 12 项全绿）。
- Android APP：`app/`（连接页 + 会话抽屉 + 远程对话/工具卡/终端卡 + 输入栏/中止/插话）。

## 快速联调

1. 电脑上以环境变量 `PI_FLASH_REMOTE=1` 启动 PF（release 数据目录 `~/.pi-flash/`，debug 为 `./pi-flash-dev/`）。
2. 首次启动自动生成 `remote.json`（含 `code` / `password` / `relay`）。
3. 手机装 APK（`app/build/app/outputs/flutter-apk/app-release.apk`），连接页填 `code` 和 `password`，点连接。
4. 构建 APK：`cd app && flutter build apk --release`（需 Android SDK）。
