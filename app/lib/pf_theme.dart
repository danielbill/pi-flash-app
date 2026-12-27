import 'package:material_ui/material_ui.dart';

/// 桌面 PF 主题令牌 → Flutter（docs/移动端UI规范.md §1）。
///
/// 浅色 = PF 默认主题 mist，深色 = PF night owl。所有颜色只能从这里取，
/// 禁止在页面里写 `Color(0x...)` 或走 Material seed 色。
class PfColors {
  const PfColors({
    required this.dark,
    required this.bg,
    required this.bgPanel,
    required this.bgHover,
    required this.bgSelected,
    required this.border,
    required this.text,
    required this.textMuted,
    required this.textDim,
    required this.textSoft,
    required this.textFaint,
    required this.accent,
    required this.accentHover,
    required this.accentContrast,
    required this.userBg,
    required this.toolBg,
    required this.bgSubtle,
    required this.chrome,
    required this.nav,
    required this.danger,
    required this.dangerHover,
    required this.syntax,
  });

  final bool dark;
  final Color bg;
  final Color bgPanel;
  final Color bgHover;
  final Color bgSelected;
  final Color border;
  final Color text;
  final Color textMuted;
  final Color textDim;
  final Color textSoft;
  final Color textFaint;
  final Color accent;
  final Color accentHover;
  final Color accentContrast;
  final Color userBg;
  final Color toolBg;
  final Color bgSubtle;
  final Color chrome;
  final Color nav;
  final Color danger;
  final Color dangerHover;
  final PfSyntax syntax;

  /// 会话 markdown 代码块底（桌面 `md_code_bg`：浅 bg_hover，深 bg_panel）。
  Color get mdCodeBg => dark ? bgPanel : bgHover;

  /// 引用块底（桌面 `md_quote_bg`：md_code_bg 50% 叠 bg）。
  Color get mdQuoteBg => Color.alphaBlend(mdCodeBg.withValues(alpha: 0.5), bg);

  /// 工具卡状态色（桌面硬编码，照抄）。
  static const Color toolOkBorder = Color(0x4022c55e);
  static const Color toolOkBg = Color(0x0a22c55e);
  static const Color toolOkName = Color(0xff16a34a);
  static const Color toolOkTop = Color(0x3322c55e);
  static const Color toolErrBorder = Color(0x73f87171);
  static const Color toolErrBg = Color(0x0df87171);
  static const Color toolErrName = Color(0xfff87171);
  static const Color toolErrTop = Color(0x40f87171);
  static const Color thinkingBulb = Color(0xffd4a017);

  /// 完成通知/未读点（桌面 NOTICE，两主题同色）与警告点（WARN）。
  static const Color notice = Color(0xff3aa6d0);
  static const Color warn = Color(0xfffacc15);

  static const PfColors mist = PfColors(
    dark: false,
    bg: Color(0xfff4f8f7),
    bgPanel: Color(0xffe9f0ee),
    bgHover: Color(0xffe0eae7),
    bgSelected: Color(0xffd7e4df),
    border: Color(0xffafc4ba),
    text: Color(0xff202e2b),
    textMuted: Color(0xff455f56),
    textDim: Color(0xff52685f),
    textSoft: Color(0xff8a9d95),
    textFaint: Color(0xffa3b0aa),
    accent: Color(0xff1e6559),
    accentHover: Color(0xff174f46),
    accentContrast: Color(0xffffffff),
    userBg: Color(0xffe0efeb),
    toolBg: Color(0xffecf3f0),
    bgSubtle: Color(0x0a184132),
    chrome: Color(0xffdfe9e5),
    nav: Color(0xffeef4f1),
    danger: Color(0xffc25460),
    dangerHover: Color(0xffd8626a),
    syntax: PfSyntax.mist,
  );

  static const PfColors nightOwl = PfColors(
    dark: true,
    bg: Color(0xff011627),
    bgPanel: Color(0xff021d33),
    bgHover: Color(0xff0b253a),
    bgSelected: Color(0xff14344f),
    border: Color(0xff122d42),
    text: Color(0xffd6deeb),
    textMuted: Color(0xff89a4bb),
    textDim: Color(0xff5f7e97),
    textSoft: Color(0xff4b6479),
    textFaint: Color(0xff395a75),
    accent: Color(0xff82aaff),
    accentHover: Color(0xff9dbaff),
    accentContrast: Color(0xff011627),
    userBg: Color(0xff1d3b53),
    toolBg: Color(0xff031f36),
    bgSubtle: Color(0x14ffffff),
    chrome: Color(0xff010e1a),
    nav: Color(0xff02203a),
    danger: Color(0xffef5350),
    dangerHover: Color(0xfff26b65),
    syntax: PfSyntax.nightOwl,
  );

  static PfColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? nightOwl : mist;
}

/// 语法高亮 15 槽（桌面 `theme.rs::Syntax`）。
class PfSyntax {
  const PfSyntax({
    required this.plain,
    required this.comment,
    required this.keyword,
    required this.string,
    required this.number,
    required this.ty,
    required this.function,
    required this.variable,
    required this.property,
    required this.operator,
    required this.punct,
    required this.title,
    required this.strong,
    required this.italic,
    required this.marker,
  });

  final Color plain;
  final Color comment;
  final Color keyword;
  final Color string;
  final Color number;
  final Color ty;
  final Color function;
  final Color variable;
  final Color property;
  final Color operator;
  final Color punct;
  final Color title;
  final Color strong;
  final Color italic;
  final Color marker;

  static const PfSyntax mist = PfSyntax(
    plain: Color(0xff202e2b),
    comment: Color(0xff8a9d95),
    keyword: Color(0xff1e6559),
    string: Color(0xff3f7d5c),
    number: Color(0xffa85f1e),
    ty: Color(0xff2b7a8c),
    function: Color(0xff3673a5),
    variable: Color(0xff202e2b),
    property: Color(0xff4a8a7c),
    operator: Color(0xff2b7a8c),
    punct: Color(0xff6b7f77),
    title: Color(0xff1e6559),
    strong: Color(0xff3673a5),
    italic: Color(0xff2b7a8c),
    marker: Color(0xff1e6559),
  );

  static const PfSyntax nightOwl = PfSyntax(
    plain: Color(0xffd6deeb),
    comment: Color(0xff637777),
    keyword: Color(0xffc792ea),
    string: Color(0xffecc48d),
    number: Color(0xfff78c6c),
    ty: Color(0xffffcb8b),
    function: Color(0xff82aaff),
    variable: Color(0xffc5e478),
    property: Color(0xff80cbc4),
    operator: Color(0xff7fdbca),
    punct: Color(0xff637777),
    title: Color(0xff82b1ff),
    strong: Color(0xffc5e478),
    italic: Color(0xffc792ea),
    marker: Color(0xff82b1ff),
  );

  /// flutter_highlight 主题：桌面 syntax 盘逐槽映射。
  Map<String, TextStyle> toHighlightTheme() => <String, TextStyle>{
        'root': TextStyle(color: plain, backgroundColor: Colors.transparent),
        'comment': TextStyle(color: comment, fontStyle: FontStyle.italic),
        'quote': TextStyle(color: comment),
        'keyword': TextStyle(color: keyword),
        'selector-tag': TextStyle(color: keyword),
        'subst': TextStyle(color: keyword),
        'string': TextStyle(color: string),
        'regexp': TextStyle(color: string),
        'addition': TextStyle(color: string),
        'meta .string': TextStyle(color: string),
        'number': TextStyle(color: number),
        'literal': TextStyle(color: number),
        'variable': TextStyle(color: variable),
        'template-variable': TextStyle(color: variable),
        'selector-id': TextStyle(color: property),
        'selector-class': TextStyle(color: property),
        'attr': TextStyle(color: property),
        'attribute': TextStyle(color: property),
        'property': TextStyle(color: property),
        'type': TextStyle(color: ty),
        'class': TextStyle(color: ty),
        'title': TextStyle(color: title),
        'title.class': TextStyle(color: ty),
        'section': TextStyle(color: title, fontWeight: FontWeight.w700),
        'title.function': TextStyle(color: function),
        'built_in': TextStyle(color: function),
        'function': TextStyle(color: function),
        'operator': TextStyle(color: operator),
        'punctuation': TextStyle(color: punct),
        'meta': TextStyle(color: punct),
        'emphasis': TextStyle(color: italic, fontStyle: FontStyle.italic),
        'strong': TextStyle(color: strong, fontWeight: FontWeight.w700),
        'link': TextStyle(color: title, decoration: TextDecoration.underline),
        'symbol': TextStyle(color: number),
        'bullet': TextStyle(color: marker),
      };
}

/// 字号（会话轨 `sess_size(delta)`，基准 15；桌面 `字体大小设置.md`）。
abstract final class PfText {
  static const double heading1 = 17.24; // 15 + 14*0.16
  static const double heading2 = 16.12; // 15 + 14*0.08
  static const double heading3 = 14.72; // 15 - 14*0.02
  static const double body = 15;
  static const double code = 14; // sess-1
  static const double inlineCode = 13.88; // spec.size - 1.12
  static const double small = 13; // sess-2（思考、工具卡、表体）
  static const double micro = 12; // sess-3（工具名、参数摘要、耗时）
  static const double agentName = 14; // sess-1
  static const double caption = 11; // ui(11) / ui(11.5)
  static const double lineHeight = 1.5;
  static const double paragraphGap = 8;
}

/// 间距（桌面 SP 标尺，2px 半步进，≥12 走 4 的倍数）。
abstract final class PfSpace {
  static const double sp1 = 2;
  static const double sp2 = 4;
  static const double sp3 = 6;
  static const double sp4 = 8;
  static const double sp5 = 10;
  static const double sp6 = 12;
  static const double sp7 = 16;
  static const double sp8 = 20;
  static const double sp9 = 24;
  static const double sp10 = 32;
}

/// 圆角（桌面 R_* + 会话块实测值）。
abstract final class PfRadius {
  static const double rXs = 3;
  static const double rInline = 5;
  static const double rCtrl = 6;
  static const double rCard = 7; // 代码块 / 思考块 / 工具卡
  static const double rMenu = 8;
  static const double rModal = 10;
  static const double rBubble = 12;
  static const double rCapsule = 16;
  static const double rFull = 999;
}

/// 桌面令牌 → Material [ThemeData]（颜色全走 [PfColors]）。
ThemeData pfThemeData(Brightness brightness) {
  final PfColors c = brightness == Brightness.dark ? PfColors.nightOwl : PfColors.mist;
  final ColorScheme base = ColorScheme.fromSeed(
    seedColor: c.accent,
    brightness: brightness,
  );
  final ColorScheme cs = base.copyWith(
    primary: c.accent,
    onPrimary: c.accentContrast,
    primaryContainer: c.accent,
    onPrimaryContainer: c.accentContrast,
    secondary: c.accent,
    onSecondary: c.accentContrast,
    surface: c.bg,
    onSurface: c.text,
    onSurfaceVariant: c.textMuted,
    surfaceContainerLowest: c.bg,
    surfaceContainerLow: c.bg,
    surfaceContainer: c.bgPanel,
    surfaceContainerHigh: c.bgPanel,
    surfaceContainerHighest: c.bgPanel,
    outline: c.border,
    outlineVariant: c.border,
    error: c.danger,
    onError: c.accentContrast,
  );
  final TextTheme tt = TextTheme(
    bodyLarge: TextStyle(fontSize: PfText.body, height: PfText.lineHeight, color: c.text),
    bodyMedium: TextStyle(fontSize: PfText.body, height: PfText.lineHeight, color: c.text),
    bodySmall: TextStyle(fontSize: PfText.small, height: PfText.lineHeight, color: c.textMuted),
    labelSmall: TextStyle(fontSize: PfText.caption, color: c.textDim),
    titleSmall: TextStyle(fontSize: PfText.body, fontWeight: FontWeight.w700, color: c.text),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: cs,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    dividerColor: c.border,
    textTheme: tt,
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.bgPanel,
      contentTextStyle: TextStyle(color: c.text, fontSize: PfText.small),
      behavior: SnackBarBehavior.floating,
    ),
    drawerTheme: DrawerThemeData(backgroundColor: c.nav),
    popupMenuTheme: PopupMenuThemeData(
      color: c.bgPanel,
      textStyle: TextStyle(color: c.text, fontSize: PfText.body),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PfRadius.rMenu),
        side: BorderSide(color: c.border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.bgPanel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PfRadius.rModal),
      ),
    ),
    splashFactory: NoSplash.splashFactory,
  );
}
