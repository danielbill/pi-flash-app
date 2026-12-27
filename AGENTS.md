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
- **图标统一用桌面 PF 同款 SVG**：`app/assets/icons/` 直接拷自 PF 的 `crates/app/assets/icons`（139 个），
  用 `AppIcon('name')`（`lib/app_icon.dart`）渲染，不再用 Material `Icons.*`；缺图标先从 PF 同步拷过来
- **UI 令牌唯一来源 `docs/移动端UI规范.md`**：颜色/字号/间距/圆角只能从 `app/lib/pf_theme.dart`（`PfColors`/`PfText`/`PfSpace`/`PfRadius`/`PfSyntax`）取，禁止裸 `Color(0x..)`、裸字号/间距（工具卡状态绿红 4 个硬编码常量除外，已在 PfColors 里）；markdown 走 `markdown_view.dart`，会话消息走 `message_view.dart`
- 快进 origin/main，只暂存明确路径，禁 `git add .`

## 验证

- SDK：`D:\sdk\flutter`（PATH 已配；国内镜像 PUB_HOSTED_URL / FLUTTER_STORAGE_BASE_URL）
- **跑完 integration_test 后 `build/app/outputs/flutter-apk/app-debug.apk` 入口变成测试**：直接装它启动会永远停在 Flutter splash 画面。
  要给模拟器/真机装正常包，跑完测试后必须再 `flutter build apk --debug` 一次。模拟器冷启较慢，开机后等 10~15s 再截图。
- `(cd app && flutter analyze && flutter test)`
- `(cd packages/pf_client && dart analyze && dart test)`

## 模拟器联调踩坑

- **Impeller 在模拟器上画不出首帧**：Flutter 3.50 + emulator x86_64（gpu host/swiftshader 都一样）卡启动画面，
  所以 `app/android/app/src/debug/AndroidManifest.xml` 里只对 **debug** 构建设 `EnableImpeller=false`（release 不变）。
- **调试期免配对**：debug 构建无已保存配对时，自动用 `lib/remote_controller.dart` 的 `kDev*`
  （默认 `ws://10.0.2.2:19876/ws` + 假主机凭据，可用 `--dart-define=PF_DEV_*` 覆盖）直连，跳过连接页。
- 端到端冒烟（需先后台起 relay + 假主机，模拟器 10.0.2.2 = 宿主机 loopback）：
  `node relay-worker/fc/server.js`（PORT=19876）+ `RELAY=ws://127.0.0.1:19876/ws node relay-worker/scripts/fake-pf-host.mjs`，
  再 `cd app && flutter test integration_test/remote_flow_test.dart -d emulator-5554`。
  假主机是常驻进程会累积历史消息，断言不要用 findsOneWidget。
