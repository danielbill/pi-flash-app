import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';

import 'app_icon.dart';
import 'chat_page.dart';
import 'connect_page.dart';
import 'pf_theme.dart';
import 'remote_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PiFlashApp());
}

/// 启动页：对齐桌面加载页（session/mod.rs loading_body）——主题色底 +
/// 文字色低 alpha PF logo 水印（墨迹盒 ≈ 32% 视口高，浅 6% / 深 10%）+
/// 居中 spinner 与「会话载入中…」行。logo 几何 = PF 同款 logo-marks.svg。
class PfSplashScreen extends StatelessWidget {
  const PfSplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final double vh = MediaQuery.sizeOf(context).height;
    return ColoredBox(
      color: pf.bg,
      child: Stack(
        children: <Widget>[
          // 水印层：绝对定位不参与命中（桌面同款关系）
          Positioned.fill(
            child: Center(
              child: AppIcon(
                'logo-marks',
                size: vh * 0.32,
                color: pf.text.withValues(alpha: dark ? 0.10 : 0.06),
              ),
            ),
          ),
          // 载入行：spinner + 文案，恒居中（压水印中心）
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: pf.textDim,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '会话载入中…',
                  style: TextStyle(fontSize: 13, color: pf.textDim),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PiFlashApp extends StatefulWidget {
  const PiFlashApp({super.key});

  @override
  State<PiFlashApp> createState() => _PiFlashAppState();
}

class _PiFlashAppState extends State<PiFlashApp> {
  final RemoteController controller = RemoteController();

  @override
  void initState() {
    super.initState();
    controller.init();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PiFlash',
      debugShowCheckedModeBanner: false,
      theme: pfThemeData(Brightness.light),
      darkTheme: pfThemeData(Brightness.dark),
      themeMode: ThemeMode.system,
      home: AnimatedBuilder(
        animation: controller,
        builder: (BuildContext context, _) {
          final Widget child;
          if (!controller.booted) {
            // 启动页：黑屏 + 居中 PF logo（与原生 launch_logo 同尺寸同位置）
            child = const PfSplashScreen();
          } else if (!controller.configured) {
            // 调试期免配对：直接进对话页（初始化完自动连本地假 PF）。
            child = kDebugMode
                ? ChatPage(controller: controller)
                : ConnectPage(controller: controller);
          } else {
            child = ChatPage(controller: controller);
          }
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: child,
          );
        },
      ),
    );
  }
}
