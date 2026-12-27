import 'pf_env.dart';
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

/// 启动页：对齐桌面启动页（crates/app/src/startup.rs splash_view）——
/// 深炭灰底 #202020 + 居中 logo-marks 盒 106dp 颜色 #A1A1A1，无转圈无文字。
/// 与原生 launch_logo（同色同盒同位置）像素级衔接，不跳变。
class PfSplashScreen extends StatelessWidget {
  const PfSplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFF202020),
      child: Center(
        child: AppIcon('logo-marks', size: 106, color: Color(0xFFA1A1A1)),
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
            // 启动页：深炭灰底 + 居中 PF logo（与原生 launch_logo 同尺寸同位置）
            child = const PfSplashScreen();
          } else if (!controller.configured) {
            // 开发环境（dev flavor 或 debug 构建）免配对：直接进对话页
            // （初始化完自动连本地假 PF / 本地引擎）。prod 走配对页。
            child = pfIsDevEnv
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
