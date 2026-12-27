import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';

import 'chat_page.dart';
import 'connect_page.dart';
import 'remote_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PiFlashApp());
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
    final ThemeData dark = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF3B82F6),
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    );
    final ThemeData light = ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3B82F6)),
      useMaterial3: true,
    );
    return MaterialApp(
      title: 'PiFlash',
      debugShowCheckedModeBanner: false,
      theme: light,
      darkTheme: dark,
      themeMode: ThemeMode.system,
      home: AnimatedBuilder(
        animation: controller,
        builder: (BuildContext context, _) {
          if (!controller.configured) {
            // 调试期免配对：直接进对话页（初始化完自动连本地假 PF）。
            if (kDebugMode) return ChatPage(controller: controller);
            return ConnectPage(controller: controller);
          }
          return ChatPage(controller: controller);
        },
      ),
    );
  }
}
