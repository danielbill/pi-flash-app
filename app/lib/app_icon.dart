import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// 桌面 PF 同款 SVG 图标（assets/icons/ 直接拷自 PF 的 `crates/app/assets/icons`，
/// 同一套 name → svg，不另造一套）。颜色默认取 [IconTheme] / onSurface，
/// 用法：`AppIcon('menu', size: 20)`。
class AppIcon extends StatelessWidget {
  const AppIcon(this.name, {super.key, this.size = 20, this.color});

  /// 图标名（对应 `assets/icons/<name>.svg`，与桌面 `ui::icon("name", ...)` 一致）。
  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color c =
        color ?? IconTheme.of(context).color ?? theme.colorScheme.onSurface;
    return SvgPicture.asset(
      'assets/icons/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(c, BlendMode.srcIn),
    );
  }
}
