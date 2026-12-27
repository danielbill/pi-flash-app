import 'package:flutter_test/flutter_test.dart';
import 'package:pi_flash_app/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('未配对时显示连接页，表单校验生效', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const PiFlashApp());
    await tester.pumpAndSettle();

    expect(find.text('PiFlash'), findsOneWidget);
    expect(find.text('远程连接家里电脑上的 Pi-Flash'), findsOneWidget);

    // 未填会话码/口令直接点连接 → 表单校验提示
    await tester.ensureVisible(find.text('连接'));
    await tester.tap(find.text('连接'));
    await tester.pump();
    expect(find.text('会话码长度需 16~128 位（字母/数字/_/-）'), findsOneWidget);
  });
}
