import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import 'app_icon.dart';
import 'pf_theme.dart';

/// 把 markdown 文本渲染成桌面 PF 同款的块级视图（docs/移动端UI规范.md §6.6）。
///
/// 桌面侧消息正文走 gpui-component TextView 的 markdown 渲染（`textview.rs::
/// text_view_style`）：正文 sess 0（15）、行高 1.5、段落间距 8、标题梯度
/// +2.24/+1.12/-0.28、代码块 md_code_bg + 1px border + 圆角 7 + 等宽 sess-1（14）
/// + 右上角复制钮（无语言栏）、行内 code 是 bg_subtle + 1px border + 圆角 5 的
/// 小盒、表头 15 粗 / 表体 14。这里按同一套数重画。
class MarkdownView extends StatelessWidget {
  const MarkdownView({super.key, required this.text, this.baseSize});

  final String text;

  /// 正文字号覆盖（默认 [PfText.body] 15）。
  final double? baseSize;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final TextStyle base = TextStyle(
      fontSize: baseSize ?? PfText.body,
      height: PfText.lineHeight,
      color: pf.text,
    );
    final List<md.Node> nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parse(text);
    final List<Widget> children = <Widget>[];
    for (final md.Node n in nodes) {
      final Widget? w = _block(context, pf, n, base);
      if (w != null) children.add(w);
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  // -------------------------------------------------------------------------
  // 块级
  // -------------------------------------------------------------------------

  Widget? _block(BuildContext context, PfColors pf, md.Node node, TextStyle base) {
    if (node is md.Text) {
      if (node.text.trim().isEmpty) return null;
      return _para(pf, <md.Node>[node], base);
    }
    if (node is md.Element) {
      switch (node.tag) {
        case 'p':
          return _para(pf, node.children ?? const <md.Node>[], base);
        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
        case 'h5':
        case 'h6':
          final int level = int.parse(node.tag.substring(1));
          final double size = switch (level) {
            1 => PfText.heading1,
            2 => PfText.heading2,
            3 => PfText.heading3,
            _ => PfText.body,
          };
          // 桌面：标题下边距 0.3rem(4.8) + 段落间距 8，上边按段落间距
          return Padding(
            padding: EdgeInsets.only(top: level <= 3 ? PfSpace.sp4 : PfSpace.sp2, bottom: 5),
            child: Text.rich(
              TextSpan(
                style: base.copyWith(fontSize: size, fontWeight: FontWeight.w700),
                children: _inlines(context, pf, node.children ?? const <md.Node>[], base.copyWith(fontSize: size)),
              ),
            ),
          );
        case 'pre':
          return _codeBlock(context, pf, node, base);
        case 'blockquote':
          return _blockquote(context, pf, node, base);
        case 'ul':
        case 'ol':
          return _list(context, pf, node, base, ordered: node.tag == 'ol');
        case 'table':
          return _table(pf, node, base);
        case 'hr':
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: PfSpace.sp4),
            child: Divider(height: 1, thickness: 1, color: pf.border),
          );
        default:
          return _para(pf, node.children ?? const <md.Node>[], base);
      }
    }
    return null;
  }

  Widget _para(PfColors pf, List<md.Node> nodes, TextStyle base) {
    final List<InlineSpan> spans = _inlines(null, pf, nodes, base);
    if (spans.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: PfSpace.sp2),
      child: Text.rich(TextSpan(style: base, children: spans)),
    );
  }

  Widget _blockquote(BuildContext context, PfColors pf, md.Element node, TextStyle base) {
    final List<Widget> kids = <Widget>[];
    for (final md.Node c in node.children ?? const <md.Node>[]) {
      final Widget? w = _block(context, pf, c, base.copyWith(color: pf.textMuted));
      if (w != null) kids.add(w);
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: PfSpace.sp2),
      padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp6, vertical: PfSpace.sp2),
      decoration: BoxDecoration(
        color: pf.mdQuoteBg,
        border: Border(left: BorderSide(color: pf.border, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: kids),
    );
  }

  Widget _list(BuildContext context, PfColors pf, md.Element node, TextStyle base, {required bool ordered}) {
    final List<Widget> rows = <Widget>[];
    int idx = 1;
    for (final md.Node c in node.children ?? const <md.Node>[]) {
      if (c is! md.Element || c.tag != 'li') continue;
      final List<Widget> body = <Widget>[];
      for (final md.Node n in c.children ?? const <md.Node>[]) {
        if (n is md.Element && (n.tag == 'ul' || n.tag == 'ol')) {
          body.add(_list(context, pf, n, base, ordered: n.tag == 'ol'));
        } else if (n is md.Element && n.tag == 'p') {
          body.add(_para(pf, n.children ?? const <md.Node>[], base));
        } else {
          final Widget? w = _block(context, pf, n, base);
          if (w != null) body.add(w);
        }
      }
      final String marker = ordered ? '$idx.' : '•';
      if (ordered) idx++;
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: ordered ? 24 : 16,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  marker,
                  style: base.copyWith(
                    color: ordered ? pf.syntax.marker : pf.textMuted,
                    fontWeight: ordered ? FontWeight.w400 : FontWeight.w700,
                    fontSize: base.fontSize,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: body),
            ),
          ],
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: rows);
  }

  // -------------------------------------------------------------------------
  // 代码块：md_code_bg + 1px border + 圆角 7 + 等宽 sess-1 + 右上复制钮
  // -------------------------------------------------------------------------

  Widget _codeBlock(BuildContext context, PfColors pf, md.Element pre, TextStyle base) {
    md.Element? codeEl;
    for (final md.Node c in pre.children ?? const <md.Node>[]) {
      if (c is md.Element && c.tag == 'code') {
        codeEl = c;
        break;
      }
    }
    final String cls = codeEl?.attributes['class'] ?? '';
    final String lang = cls.startsWith('language-') ? cls.substring('language-'.length) : '';
    final String code = (codeEl?.textContent ?? pre.textContent).trimRight();
    final TextStyle mono = base.copyWith(
      fontFamily: 'monospace',
      fontFamilyFallback: const <String>['Courier New'],
      fontSize: PfText.code,
      height: PfText.lineHeight,
    );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: PfSpace.sp2),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: pf.mdCodeBg,
        borderRadius: BorderRadius.circular(PfRadius.rCard),
        border: Border.all(color: pf.border),
      ),
      child: Stack(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(PfSpace.sp6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: HighlightView(
                code,
                language: lang.isEmpty ? null : lang,
                theme: pf.syntax.toHighlightTheme(),
                padding: EdgeInsets.zero,
                textStyle: mono,
              ),
            ),
          ),
          // 桌面 code_copy_button：边长 = ICON_SM(14) + 2*SP2(4) = 22，top SP3(6) right SP4(8)
          Positioned(
            top: PfSpace.sp3,
            right: PfSpace.sp4,
            child: Tooltip(
              message: '复制',
              child: InkWell(
                borderRadius: BorderRadius.circular(PfRadius.rInline),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: code));
                  ScaffoldMessenger.maybeOf(context)
                    ?..hideCurrentSnackBar()
                    ..showSnackBar(
                      const SnackBar(
                        content: Text('已复制代码'),
                        duration: Duration(milliseconds: 900),
                      ),
                    );
                },
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: AppIcon('copy', size: 14, color: pf.textDim),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 表格：1px border 框、表头 15 粗、表体 14、px10 py6
  // -------------------------------------------------------------------------

  Widget _table(PfColors pf, md.Element node, TextStyle base) {
    final List<md.Element> trs = <md.Element>[];
    for (final md.Node c in node.children ?? const <md.Node>[]) {
      if (c is md.Element && (c.tag == 'thead' || c.tag == 'tbody')) {
        for (final md.Node r in c.children ?? const <md.Node>[]) {
          if (r is md.Element && r.tag == 'tr') trs.add(r);
        }
      } else if (c is md.Element && c.tag == 'tr') {
        trs.add(c);
      }
    }
    if (trs.isEmpty) return const SizedBox.shrink();
    List<md.Element> cells(md.Element tr) => <md.Element>[
          for (final md.Node c in tr.children ?? const <md.Node>[])
            if (c is md.Element && (c.tag == 'th' || c.tag == 'td')) c,
        ];
    final List<List<md.Element>> rows = trs.map(cells).toList();
    final int cols = rows.map((List<md.Element> r) => r.length).fold<int>(0, (int a, int b) => a > b ? a : b);
    if (cols == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: PfSpace.sp2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: pf.border, width: 1),
          children: <TableRow>[
            for (int ri = 0; ri < rows.length; ri++)
              TableRow(
                children: <Widget>[
                  for (int ci = 0; ci < cols; ci++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp5, vertical: PfSpace.sp3),
                      child: ri < rows.length && ci < rows[ri].length
                          ? Text.rich(
                              TextSpan(
                                style: base.copyWith(
                                  fontSize: ri == 0 ? PfText.body : PfText.code,
                                  fontWeight: ri == 0 ? FontWeight.w700 : FontWeight.w400,
                                ),
                                children: _inlines(null, pf, rows[ri][ci].children ?? const <md.Node>[], base),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 行内
  // -------------------------------------------------------------------------

  List<InlineSpan> _inlines(BuildContext? context, PfColors pf, List<md.Node> nodes, TextStyle base) {
    final List<InlineSpan> out = <InlineSpan>[];
    for (final md.Node n in nodes) {
      if (n is md.Text) {
        if (n.text.isNotEmpty) out.add(TextSpan(text: n.text, style: base));
        continue;
      }
      if (n is! md.Element) continue;
      switch (n.tag) {
        case 'strong':
          out.add(TextSpan(
            style: base.copyWith(fontWeight: FontWeight.w700),
            children: _inlines(context, pf, n.children ?? const <md.Node>[], base),
          ));
        case 'em':
          out.add(TextSpan(
            style: base.copyWith(fontStyle: FontStyle.italic),
            children: _inlines(context, pf, n.children ?? const <md.Node>[], base),
          ));
        case 'del':
          out.add(TextSpan(
            style: base.copyWith(decoration: TextDecoration.lineThrough),
            children: _inlines(context, pf, n.children ?? const <md.Node>[], base),
          ));
        case 'code':
          out.add(WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: pf.bgSubtle,
                borderRadius: BorderRadius.circular(PfRadius.rInline),
                border: Border.all(color: pf.border.withValues(alpha: 0.7)),
              ),
              child: Text(
                n.textContent,
                style: base.copyWith(
                  fontFamily: 'monospace',
                  fontFamilyFallback: const <String>['Courier New'],
                  fontSize: PfText.inlineCode,
                  height: PfText.lineHeight,
                  color: pf.text,
                ),
              ),
            ),
          ));
        case 'a':
          out.add(TextSpan(
            style: base.copyWith(color: pf.accent, decoration: TextDecoration.underline),
            children: _inlines(context, pf, n.children ?? const <md.Node>[], base),
          ));
        case 'br':
          out.add(const TextSpan(text: '\n'));
        default:
          out.addAll(_inlines(context, pf, n.children ?? const <md.Node>[], base));
      }
    }
    return out;
  }
}
