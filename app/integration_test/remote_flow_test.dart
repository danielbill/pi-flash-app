import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_flash_app/main.dart' as app;
import 'package:shared_preferences/shared_preferences.dart';

/// 模拟器/真机端到端冒烟：连本地假 PF（relay-worker/scripts/fake-pf-host.mjs）+ 本地 relay。
/// 运行前需在宿主机起：
///   node relay-worker/fc/server.js（PORT=19876）
///   RELAY=ws://127.0.0.1:19876/ws node relay-worker/scripts/fake-pf-host.mjs
/// 模拟器内 10.0.2.2 = 宿主机 loopback。
/// dev 构建免配对：需 --dart-define=PF_DEV_REMOTE=true（默认走本地引擎），凭据 kDev* 可用 PF_DEV_* 覆盖。
/// 运行：flutter test integration_test/remote_flow_test.dart --flavor dev --dart-define=PF_DEV_REMOTE=true -d emulator-5554

Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 25),
  String? reason,
}) async {
  final DateTime end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('等待超时：${reason ?? finder.toString()}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('免配对直连 → 会话列表 → 打开会话 → 发消息', (WidgetTester tester) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.clear();

    app.main();

    // 调试构建免配对：自动握手 + sessions.list + 自动打开首个会话
    await pumpUntil(tester, find.text('我是 Pi-Flash 远程演示会话。'),
        reason: '首条会话快照渲染');
    expect(find.text('你好，介绍一下自己'), findsWidgets);

    // 发送消息 → 假主机推 session.update → 消息上屏
    final Finder input = find.widgetWithText(TextField, '发消息给 Pi-Flash…');
    await tester.enterText(input, '集成测试消息');
    await tester.tap(find.byTooltip('发送'));
    await pumpUntil(tester, find.text('收到：集成测试消息'), reason: '发送后的回复');
    // 假主机进程跨跑保留历史消息，重复跑会累积多条，不去断言唯一
    expect(find.text('收到：集成测试消息'), findsWidgets);

    // 打开抽屉，切到第二个会话
    final List<Finder> drawerButtons = <Finder>[
      find.byTooltip('打开导航菜单'),
      find.byTooltip('Open navigation menu'),
      find.byType(DrawerButton),
    ];
    final Finder drawerButton = drawerButtons.firstWhere(
      (Finder f) => f.evaluate().isNotEmpty,
      orElse: () => drawerButtons.first,
    );
    await tester.tap(drawerButton);
    await tester.pump(const Duration(milliseconds: 300));
    await pumpUntil(tester, find.text('另一个会话'), reason: '抽屉会话列表');
    await tester.tap(find.text('另一个会话'));
    await pumpUntil(tester, find.text('好的，我先看一下代码。'), reason: '切换会话');
  });
}
