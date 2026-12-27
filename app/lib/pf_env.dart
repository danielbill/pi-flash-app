import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart' show appFlavor;

/// 环境：dev flavor（测试包，applicationId 带 .dev 后缀）或任意 debug 构建 → 开发环境。
///
/// 开发环境下没配对时的默认后端：
///   - PF_DEV_REMOTE=true  → 连宿主机本地假 PF（relay 10.0.2.2:19876，集成测试用）
///   - 否则（默认）        → 本地引擎（手机内跑 pi，测本地模式用）
/// prod 永远走：配对 → 远程；没配对 → 本地引擎。
const bool pfIsDevFlavor = appFlavor == 'dev';
const bool pfIsDevEnv = kDebugMode || pfIsDevFlavor;
const bool pfDevUseRemote = bool.fromEnvironment('PF_DEV_REMOTE');
