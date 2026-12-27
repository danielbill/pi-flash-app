import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import 'app_icon.dart';

/// 把 markdown 文本渲染成桌面 PF 同款的块级视图。
///
/// 桌面侧消息正文走 gpui-component TextView 的 markdown 渲染，手机端用
/// package:markdown 解析成 AST 后按同样的块语义重画：段落、标题、列表、
/// 引用、围栏代码块（带语言标签 + 复制）、行内代码、粗斜体、链接、表格、
/// 分隔线。流式回复也直接走它——文本变长就重新解析（推送已按 200ms 节流）。
class MarkdownView extends StatelessWidget {
  const MarkdownView({super.key, required this.text, this.baseSize});

  final String text;
  /// 正文字号覆盖（默认 bodyMedium）。
  final double? baseSize;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle base = (baseSize != null
            ? theme.textTheme.bodyMedium!.copyWith(fontSize: baseSize)
            : theme.textTheme.bodyMedium!)
        .copyWith(height: 1.6, fontSize: baseSize ?? 15.2);
    final List<md.Node> nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parse(text);
    final List<Widget> children = <Widget>[];
    for (final md.Node n in nodes) {
      final Widget? w = _block(context, theme, n, base);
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

  Widget? _block(
    BuildContext context,
    ThemeData theme,
    md.Node node,
    TextStyle base,
  ) {
    if (node is md.Text) {
      if (node.text.trim().isEmpty) return null;
      return _para(theme, <md.Node>[node], base);
    }
    if (node is! md.Element) return null;
    final String tag = node.tag;
    switch (tag) {
      case 'p':
        return _para(theme, node.children ?? const <md.Node>[], base);
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final int level = int.parse(tag.substring(1));
        final double size = switch (level) {
          1 => 22,
          2 => 19.5,
          3 => 17.5,
          4 => 16,
          5 => 15,
          _ => 14,
        };
        return Padding(
          padding: EdgeInsets.only(top: level <= 2 ? 10 : 6, bottom: 4),
          child: Text.rich(
            TextSpan(
              children: _inlineChildren(
                theme,
                node.children ?? const <md.Node>[],
                base.copyWith(fontSize: size, fontWeight: FontWeight.w700),
              ),
            ),
            style: base.copyWith(fontSize: size, fontWeight: FontWeight.w700),
          ),
        );
      case 'pre':
        return _codeBlock(context, theme, node, base);
      case 'ul':
      case 'ol':
        return _list(context, theme, node, base, ordered: tag == 'ol');
      case 'blockquote':
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.only(left: 10),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: theme.colorScheme.outlineVariant,
                width: 3,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final md.Node c in node.children ?? const <md.Node>[])
                if (c is md.Element && c.tag == 'p')
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text.rich(
                      TextSpan(
                        children: _inlineChildren(
                          theme,
                          c.children ?? const <md.Node>[],
                          base.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                  )
                else
                  ?_block(context, theme, c, base),
            ],
          ),
        );
      case 'hr':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: theme.colorScheme.outlineVariant),
        );
      case 'table':
        return _table(theme, node, base);
      case 'html':
        return null;
      default:
        // 其它容器：递归展开子块
        final List<Widget> kids = <Widget>[];
        for (final md.Node c in node.children ?? const <md.Node>[]) {
          final Widget? w = _block(context, theme, c, base);
          if (w != null) kids.add(w);
        }
        if (kids.isEmpty) return null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: kids,
        );
    }
  }

  Widget _para(ThemeData theme, List<md.Node> nodes, TextStyle base) {
    // 行内任务列表：☐/☑ 直接由 input 节点吐出
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text.rich(TextSpan(children: _inlineChildren(theme, nodes, base))),
    );
  }

  Widget _codeBlock(
    BuildContext context,
    ThemeData theme,
    md.Element pre,
    TextStyle base,
  ) {
    md.Element? codeEl;
    for (final md.Node c in pre.children ?? const <md.Node>[]) {
      if (c is md.Element && c.tag == 'code') {
        codeEl = c;
        break;
      }
    }
    final String cls = codeEl?.attributes['class'] ?? '';
    final String lang =
        cls.startsWith('language-') ? cls.substring('language-'.length) : '';
    final String code = (codeEl?.textContent ?? pre.textContent).trimRight();
    final bool isDark = theme.brightness == Brightness.dark;
    final TextStyle mono = (base).copyWith(
      fontFamily: 'monospace',
      fontFamilyFallback: const <String>['Courier New'],
      fontSize: (base.fontSize ?? 14) - 1.0,
      height: 1.5,
    );
    final Map<String, TextStyle> hlTheme =
        Map<String, TextStyle>.of(isDark ? atomOneDarkTheme : githubTheme);
    // 块底色用外层容器，不让 highlight 刷自己的白底
    hlTheme['root'] = (hlTheme['root'] ?? const TextStyle())
        .copyWith(backgroundColor: Colors.transparent);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 4, 0),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    lang.isEmpty ? 'code' : lang,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '复制',
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: AppIcon(
                    'copy',
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  onPressed: () {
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
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: HighlightView(
                code,
                language: lang.isEmpty ? null : lang,
                theme: hlTheme,
                padding: EdgeInsets.zero,
                textStyle: mono,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(
    BuildContext context,
    ThemeData theme,
    md.Element listEl,
    TextStyle base, {
    required bool ordered,
  }) {
    int index = 0;
    final List<Widget> rows = <Widget>[];
    for (final md.Node c in listEl.children ?? const <md.Node>[]) {
      if (c is! md.Element || c.tag != 'li') continue;
      index += 1;
      final String marker = ordered ? '$index.' : '•';
      // li 子节点可能是纯文本（tight list）或多个块（loose list）
      final List<Widget> kids = <Widget>[];
      for (final md.Node liChild in c.children ?? const <md.Node>[]) {
        if (liChild is md.Text) {
          final String t = liChild.text.trimRight();
          if (t.trim().isNotEmpty) {
            kids.add(Text.rich(
              TextSpan(
                children: _inlineChildren(theme, <md.Node>[liChild], base),
              ),
            ));
          }
        } else if (liChild is md.Element && liChild.tag == 'p') {
          kids.add(Text.rich(
            TextSpan(
              children: _inlineChildren(
                theme,
                liChild.children ?? const <md.Node>[],
                base,
              ),
            ),
          ));
        } else {
          final Widget? w = _block(context, theme, liChild, base);
          if (w != null) kids.add(w);
        }
      }
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: ordered ? 24 : 16,
                child: Text(
                  marker,
                  style: base.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: kids,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 2, top: 2, bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: rows,
      ),
    );
  }

  Widget _table(ThemeData theme, md.Element tbl, TextStyle base) {
    final List<md.Element> rows = <md.Element>[];
    List<md.Element> header = <md.Element>[];
    for (final md.Node section in tbl.children ?? const <md.Node>[]) {
      if (section is! md.Element) continue;
      if (section.tag == 'thead') {
        for (final md.Node tr in section.children ?? const <md.Node>[]) {
          if (tr is md.Element && tr.tag == 'tr') header = _cells(tr);
        }
      } else if (section.tag == 'tbody') {
        for (final md.Node tr in section.children ?? const <md.Node>[]) {
          if (tr is md.Element && tr.tag == 'tr') rows.add(tr);
        }
      }
    }
    TableRow buildRow(List<md.Element> cells, {bool head = false}) {
      return TableRow(
        decoration: head
            ? BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.5),
              )
            : null,
        children: <Widget>[
          for (final md.Element c in cells)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text.rich(
                TextSpan(
                  children: _inlineChildren(
                    theme,
                    c.children ?? const <md.Node>[],
                    head
                        ? base.copyWith(fontWeight: FontWeight.w600, fontSize: 13)
                        : base.copyWith(fontSize: 13),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    final List<TableRow> trs = <TableRow>[];
    if (header.isNotEmpty) trs.add(buildRow(header, head: true));
    for (final md.Element tr in rows) {
      trs.add(buildRow(_cells(tr)));
    }
    if (trs.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            width: 0.6,
          ),
          children: trs,
        ),
      ),
    );
  }

  List<md.Element> _cells(md.Element tr) => (tr.children ?? const <md.Node>[])
      .whereType<md.Element>()
      .where((md.Element e) => e.tag == 'td' || e.tag == 'th')
      .toList();

  // -------------------------------------------------------------------------
  // 行内
  // -------------------------------------------------------------------------

  List<InlineSpan> _inlineChildren(
    ThemeData theme,
    List<md.Node> nodes,
    TextStyle style,
  ) {
    final List<InlineSpan> out = <InlineSpan>[];
    for (final md.Node n in nodes) {
      out.addAll(_inline(theme, n, style));
    }
    return out;
  }

  List<InlineSpan> _inline(ThemeData theme, md.Node node, TextStyle style) {
    if (node is md.Text) {
      return <InlineSpan>[TextSpan(text: node.text)];
    }
    if (node is! md.Element) return const <InlineSpan>[];
    switch (node.tag) {
      case 'strong':
        return _wrap(theme, node.children, style.copyWith(fontWeight: FontWeight.w700));
      case 'em':
        return _wrap(theme, node.children, style.copyWith(fontStyle: FontStyle.italic));
      case 'del':
        return _wrap(theme, node.children, style.copyWith(decoration: TextDecoration.lineThrough));
      case 'code':
        final double fs = (style.fontSize ?? 14) - 0.8;
        return <InlineSpan>[
          TextSpan(
            text: ' ${node.textContent} ',
            style: style.copyWith(
              fontFamily: 'monospace',
              fontFamilyFallback: const <String>['Courier New'],
              fontSize: fs,
              backgroundColor:
                  theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
            ),
          ),
        ];
      case 'a':
        final String href = node.attributes['href'] ?? '';
        return <InlineSpan>[
          TextSpan(
            text: node.textContent,
            style: style.copyWith(
              color: theme.colorScheme.primary,
              decoration: TextDecoration.underline,
              decorationColor: theme.colorScheme.primary.withValues(alpha: 0.5),
            ),
            semanticsLabel: href,
          ),
        ];
      case 'br':
        return const <InlineSpan>[TextSpan(text: '\n')];
      case 'img':
        final String alt = node.attributes['alt'] ?? '';
        return <InlineSpan>[TextSpan(text: alt.isEmpty ? '[图片]' : '[图片: $alt]')];
      case 'input':
        final bool checked = (node.attributes['checked'] ?? '') != '';
        return <InlineSpan>[TextSpan(text: checked ? '☑ ' : '☐ ')];
      default:
        return _wrap(theme, node.children, style);
    }
  }

  List<InlineSpan> _wrap(ThemeData theme, List<md.Node>? kids, TextStyle style) {
    // 子 span 自身不带 style，靠这层父 span 的 style 继承下去（不这样粗体/斜体会丢）
    return <InlineSpan>[
      TextSpan(
        style: style,
        children: _inlineChildren(theme, kids ?? const <md.Node>[], style),
      ),
    ];
  }
}
