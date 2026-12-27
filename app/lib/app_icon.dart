import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// 移动端图标标尺（对齐桌面 16px 网格的 1x/1.25x/3x 三档，别再造 15/17/18 这种野尺寸）：
/// - [inline] 16：嵌在正文/标签/卡片标题/折叠行里，与 12.5~13 号字对齐
/// - [action] 20：按钮、列表前导、输入框前缀（默认档）
/// - [emphasis] 24：大面积强调/独立大按钮
/// - [display] 48：空态插画级
abstract final class AppIconSize {
  static const double inline = 16;
  static const double action = 20;
  static const double emphasis = 24;
  static const double display = 48;
}

/// 桌面 PF 同款 SVG 图标（assets/icons/ 直接拷自 PF 的 `crates/app/assets/icons`，
/// 同一套 name → svg，不另造一套）。颜色默认取 [IconTheme] / onSurface，
/// 用法：`AppIcon('menu', size: AppIconSize.action)`。
class AppIcon extends StatelessWidget {
  const AppIcon(this.name, {super.key, this.size = AppIconSize.action, this.color});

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
