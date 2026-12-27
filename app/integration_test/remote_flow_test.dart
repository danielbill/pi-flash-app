import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_flash_app/main.dart' as app;
import 'package:shared_preferences/shared_preferences.dart';

/// 模拟器/真机端到端冒烟：连本地假 PF（tools/fake-pf-host.mjs）+ 本地 relay。
/// 运行前需在宿主机起：
///   node relay-worker/fc/server.js（PORT=19876）
///   RELAY=ws://127.0.0.1:19876/ws node tools/fake-pf-host.mjs
/// 模拟器内 10.0.2.2 = 宿主机 loopback。
const String kRelay = String.fromEnvironment(
  'PF_TEST_RELAY',
  defaultValue: 'ws://10.0.2.2:19876/ws',
);
const String kCode = String.fromEnvironment(
  'PF_TEST_CODE',
  defaultValue: 'testcode_0123456789abcdef',
);
const String kPassword = String.fromEnvironment(
  'PF_TEST_PASSWORD',
  defaultValue: 'testpassword_0123456789abcdef',
);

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

  testWidgets('配对 → 会话列表 → 打开会话 → 发消息', (WidgetTester tester) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.clear();

    app.main();
    await pumpUntil(tester, find.text('远程连接家里电脑上的 Pi-Flash'), reason: '连接页');

    final Finder fields = find.byType(TextField);
    expect(fields, findsNWidgets(4));
    await tester.enterText(fields.at(0), kRelay);
    await tester.enterText(fields.at(1), kCode);
    await tester.enterText(fields.at(2), kPassword);
    await tester.pump();
    await tester.tap(find.text('连接'));

    // 握手 + sessions.list + 自动打开首个会话
    await pumpUntil(tester, find.text('我是 Pi-Flash 远程演示会话。'),
        reason: '首条会话快照渲染');
    expect(find.text('你好，介绍一下自己'), findsWidgets);

    // 发送消息 → 假主机推 session.update → 消息上屏
    final Finder input = find.widgetWithText(TextField, '发消息给 Pi-Flash…');
    await tester.enterText(input, '集成测试消息');
    await tester.tap(find.byIcon(Icons.send));
    await pumpUntil(tester, find.text('收到：集成测试消息'), reason: '发送后的回复');
    expect(find.text('收到：集成测试消息'), findsOneWidget);

    // 打开抽屉，切到第二个会话
    final Finder drawerButton = find.byTooltip('Open navigation menu');
    if (drawerButton.evaluate().isNotEmpty) {
      await tester.tap(drawerButton);
    } else {
      await tester.tap(find.byType(DrawerButton));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await pumpUntil(tester, find.text('另一个会话'), reason: '抽屉会话列表');
    await tester.tap(find.text('另一个会话'));
    await pumpUntil(tester, find.text('好的，我先看一下代码。'), reason: '切换会话');
  });
}
