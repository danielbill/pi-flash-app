/// PF 远程外壳协议客户端（纯 Dart）。
///
/// 契约见 `pi-flash-app/docs/契约.md`（单一事实源在 PF 侧
/// `crates/pi-link/src/remoting.rs`）。
library;

export 'src/client.dart';
export 'src/contract.dart';
export 'src/frames.dart';
export 'src/models.dart';

/// 包占位版本标识（与契约版本对齐）。
const String pfClientContractVersion = 'v0';
