import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_flash_app/connect_page.dart';
import 'package:pi_flash_app/markdown_view.dart';
import 'package:pi_flash_app/remote_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('连接页表单校验生效', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final RemoteController controller = RemoteController();
    await tester.pumpWidget(MaterialApp(home: ConnectPage(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('PiFlash'), findsOneWidget);
    expect(find.text('远程连接家里电脑上的 Pi-Flash'), findsOneWidget);

    // 未填会话码/口令直接点连接 → 表单校验提示
    await tester.ensureVisible(find.text('连接'));
    await tester.tap(find.text('连接'));
    await tester.pump();
    expect(find.text('会话码长度需 16~128 位（字母/数字/_/-）'), findsOneWidget);
  });

  testWidgets('MarkdownView 渲染块结构', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownView(
            text: '# 标题\n\n'
                '正文 **加粗** 与 `code`。\n\n'
                '- 项目一\n'
                '- 项目二\n\n'
                '```dart\nvoid main() {}\n```\n\n'
                '| 列A | 列B |\n| --- | --- |\n| 1 | 2 |\n\n'
                '> 引用内容\n',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('标题'), findsOneWidget);
    expect(find.textContaining('加粗'), findsOneWidget);
    expect(find.text('项目一'), findsOneWidget);
    // 代码块走 HighlightView（语法高亮拆成多个 span，不断言原文），看语言标签和复制按钮
    expect(find.text('dart'), findsOneWidget);
    expect(find.byTooltip('复制'), findsOneWidget);
    expect(find.textContaining('引用内容'), findsOneWidget);
    expect(find.text('列A'), findsOneWidget);
  });
}
