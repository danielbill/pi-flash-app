import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:pf_client/pf_client.dart';

import 'app_icon.dart';
import 'markdown_view.dart';
import 'pf_theme.dart';

/// 会话消息区渲染（docs/移动端UI规范.md §6）。
///
/// 对齐桌面 `session/messages/turn/render.rs` + `user_row/**` + `tool_card/tool.rs`：
/// - 用户消息：右对齐 85% 宽、userBg 底 + accent 20% 边框、圆角 12、padding 8/12、内容走 markdown；
/// - assistant 轮：工作中平铺；轮末有最终回答时 thinking/toolCall 收进「工作详情」折叠组，
///   最终回答在组外；每条 assistant 带模型名行；
/// - 思考块：px10 py6、圆角 7、1px border、底 bg、等宽 13、textMuted、灯泡 + 单行预览；
/// - 工具卡：圆角 7、状态色边框/底、头行 px10 py6 gap7（工具名 mono 12 粗 + 摘要 mono 12 textDim + chevron 10）、
///   展开体 bgSubtle px10 py8 mono 13；
/// - bash 消息复用同款工具卡。
List<Widget> buildMessageChildren(
  BuildContext context,
  PfSnapshot snap, {
  required bool live,
}) {
  final PfColors pf = PfColors.of(context);
  final List<Widget> out = <Widget>[];
  if (snap.messagesTruncated) {
    out.add(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: PfSpace.sp4),
        child: Text(
          '仅显示最近 ${snap.messages.length} 条消息（共 ${snap.messageCount} 条）',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: PfText.caption, color: pf.textDim),
        ),
      ),
    );
  }
  if (snap.messages.isEmpty) {
    out.add(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Text(
          '还没有消息，发一句试试',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: PfText.body, color: pf.textDim),
        ),
      ),
    );
    return out;
  }
  final String modelLabel = snap.model?.name ?? '';
  final List<PfMessage> ms = snap.messages;
  int i = 0;
  while (i < ms.length) {
    final PfMessage m = ms[i];
    if (m.role == 'user') {
      out.add(_UserBubble(key: ValueKey<int>(i), message: m));
      i++;
      continue;
    }
    if (m.role == 'bash') {
      out.add(_BashMessage(key: ValueKey<int>(i), message: m));
      i++;
      continue;
    }
    // 连续 assistant 消息合成一轮
    int j = i;
    while (j < ms.length && ms[j].role == 'assistant') {
      j++;
    }
    if (j == i) {
      // 其它角色（如 system）：不渲染，跳过（不跳过会死循环→OOM）
      i++;
      continue;
    }
    final List<PfMessage> turn = ms.sublist(i, j);
    final bool isLastTurn = j == ms.length;
    final bool working = live && isLastTurn;
    out.add(_TurnView(
      key: ValueKey<int>(i),
      turn: turn,
      modelLabel: modelLabel,
      working: working,
      firstIndex: i,
    ));
    i = j;
  }
  return out;
}

// ---------------------------------------------------------------------------
// 用户消息
// ---------------------------------------------------------------------------

class _UserBubble extends StatelessWidget {
  const _UserBubble({super.key, required this.message});

  final PfMessage message;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final String text = message.blocks
        .whereType<PfTextBlock>()
        .map((PfTextBlock b) => b.text)
        .join('\n\n');
    if (text.trim().isEmpty) return const SizedBox.shrink();
    final double maxW = MediaQuery.sizeOf(context).width * 0.85;
    return Padding(
      padding: const EdgeInsets.only(bottom: PfSpace.sp7),
      child: Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp6, vertical: PfSpace.sp4),
            decoration: BoxDecoration(
              color: pf.userBg,
              borderRadius: BorderRadius.circular(PfRadius.rBubble),
              border: Border.all(color: pf.accent.withValues(alpha: 0.2)),
            ),
            child: MarkdownView(text: text),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// assistant 轮
// ---------------------------------------------------------------------------

class _TurnView extends StatefulWidget {
  const _TurnView({
    super.key,
    required this.turn,
    required this.modelLabel,
    required this.working,
    required this.firstIndex,
  });

  final List<PfMessage> turn;
  final String modelLabel;
  final bool working;
  final int firstIndex;

  @override
  State<_TurnView> createState() => _TurnViewState();
}

class _TurnViewState extends State<_TurnView> {
  bool? _workOpen;
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final List<PfMessage> turn = widget.turn;
    final int finalPos = _finalAssistantPos(turn);
    final bool hasFinalAnswer = finalPos >= 0 && _answerLen(turn[finalPos]) > 0;
    final bool defaultOpen = widget.working || !hasFinalAnswer;
    final bool open = _workOpen ?? defaultOpen;

    if (widget.working) {
      return Padding(
        padding: const EdgeInsets.only(bottom: PfSpace.sp7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (int k = 0; k < turn.length; k++)
              _assistantMessage(
                context,
                pf,
                turn[k],
                widget.modelLabel,
                keyBase: '${widget.firstIndex}-$k',
                streaming: k == turn.length - 1,
              ),
          ],
        ),
      );
    }

    final List<PfMessage> groupMsgs = <PfMessage>[];
    int toolCount = 0;
    for (int k = 0; k < turn.length; k++) {
      final PfMessage m = turn[k];
      final int end = (k == finalPos && hasFinalAnswer) ? _answerStart(m) : m.blocks.length;
      final bool any = m.blocks.take(end).where(_displayable).isNotEmpty;
      if (any) groupMsgs.add(m);
      for (final PfBlock b in m.blocks.take(end)) {
        if (b is PfToolCallBlock) toolCount++;
      }
    }

    Widget? foldRow;
    if (groupMsgs.isNotEmpty) {
      final int nViews = groupMsgs.length;
      foldRow = InkWell(
        borderRadius: BorderRadius.circular(PfRadius.rCtrl),
        onTap: () => setState(() => _workOpen = !open),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp4, vertical: PfSpace.sp2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AppIcon(
                open ? 'chevron-down' : 'chevron-right',
                size: 12,
                color: pf.textDim,
              ),
              const SizedBox(width: PfSpace.sp3),
              Text(
                '工作详情 · $nViews 条消息 · $toolCount 次工具调用',
                style: TextStyle(fontSize: PfText.body, height: PfText.lineHeight, color: pf.textMuted),
              ),
            ],
          ),
        ),
      );
    }

    final List<Widget> groupBody = <Widget>[];
    if (open) {
      for (int k = 0; k < groupMsgs.length; k++) {
        final PfMessage m = groupMsgs[k];
        final int end = (turn.indexOf(m) == finalPos && hasFinalAnswer) ? _answerStart(m) : m.blocks.length;
        final List<PfBlock> blocks = m.blocks.take(end).where(_displayable).toList();
        groupBody.add(
          Padding(
            padding: const EdgeInsets.only(bottom: PfSpace.sp7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _modelLabel(pf, widget.modelLabel),
                for (int bi = 0; bi < blocks.length; bi++) ...<Widget>[
                  if (bi > 0) const SizedBox(height: PfSpace.sp4),
                  _block(context, pf, blocks[bi], '${widget.firstIndex}-$k-$bi'),
                ],
              ],
            ),
          ),
        );
      }
    }

    final List<Widget> finalBlocks = <Widget>[];
    if (hasFinalAnswer) {
      final PfMessage fm = turn[finalPos];
      final int start = _answerStart(fm);
      final List<PfBlock> blocks = fm.blocks.sublist(start).where(_displayable).toList();
      for (int bi = 0; bi < blocks.length; bi++) {
        finalBlocks.add(_block(context, pf, blocks[bi], '${widget.firstIndex}-final-$bi'));
        if (bi + 1 < blocks.length) finalBlocks.add(const SizedBox(height: PfSpace.sp4));
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: PfSpace.sp7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ?foldRow,
          if (open && groupBody.isNotEmpty) const SizedBox(height: PfSpace.sp4),
          ...groupBody,
          if (hasFinalAnswer) ...<Widget>[
            _modelLabel(pf, widget.modelLabel),
            ...finalBlocks,
          ],
          _metaRow(context, pf, turn),
        ],
      ),
    );
  }

  Widget _assistantMessage(
    BuildContext context,
    PfColors pf,
    PfMessage m,
    String modelLabel, {
    required String keyBase,
    bool streaming = false,
  }) {
    final List<PfBlock> blocks = m.blocks.where(_displayable).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: PfSpace.sp6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _modelLabel(pf, modelLabel),
          for (int bi = 0; bi < blocks.length; bi++) ...<Widget>[
            if (bi > 0) const SizedBox(height: PfSpace.sp4),
            _block(context, pf, blocks[bi], '$keyBase-$bi'),
          ],
        ],
      ),
    );
  }

  Widget _modelLabel(PfColors pf, String modelLabel) {
    if (modelLabel.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: PfSpace.sp2),
      child: Text(
        modelLabel,
        style: TextStyle(fontSize: PfText.agentName, height: PfText.lineHeight, color: pf.textDim),
      ),
    );
  }

  Widget _block(BuildContext context, PfColors pf, PfBlock b, String keyBase) {
    switch (b) {
      case PfTextBlock(:final String text):
        return MarkdownView(text: text);
      case PfThinkingBlock(:final String text):
        return _ThinkingBlock(key: ValueKey<String>('th-$keyBase'), text: text);
      case PfToolCallBlock():
        return _ToolCallCard(key: ValueKey<String>('tc-$keyBase'), block: b);
      case PfImageBlock():
        return Row(
          children: <Widget>[
            AppIcon('image', size: AppIconSize.inline, color: pf.textDim),
            const SizedBox(width: PfSpace.sp2),
            Text('图片（暂不支持显示）', style: TextStyle(fontSize: PfText.small, color: pf.textDim)),
          ],
        );
    }
  }

  Widget _metaRow(BuildContext context, PfColors pf, List<PfMessage> turn) {
    final PfMessage last = turn.last;
    final List<String> parts = <String>[];
    if (last.ts != null) {
      final DateTime dt = DateTime.fromMillisecondsSinceEpoch(last.ts!);
      parts.add('${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}');
    }
    if (last.stopReason == 'length') parts.add('输出被截断');
    if (last.stopReason == 'error' && last.errorMessage != null) parts.add(last.errorMessage!);
    if (last.stallNotice != null) parts.add(last.stallNotice!);
    final String plain = turn
        .expand((PfMessage m) => m.blocks)
        .whereType<PfTextBlock>()
        .map((PfTextBlock b) => b.text)
        .where((String t) => t.trim().isNotEmpty)
        .join('\n\n');
    if (parts.isEmpty && plain.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: PfSpace.sp2),
      child: Row(
        children: <Widget>[
          if (plain.isNotEmpty)
            InkWell(
              borderRadius: BorderRadius.circular(PfRadius.rInline),
              onTap: () {
                Clipboard.setData(ClipboardData(text: plain));
                setState(() => _copied = true);
                Future<void>.delayed(const Duration(seconds: 1), () {
                  if (mounted) setState(() => _copied = false);
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp2, vertical: PfSpace.sp1),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    AppIcon(_copied ? 'circle-check' : 'copy', size: 14, color: pf.textDim),
                    const SizedBox(width: PfSpace.sp2),
                    Text(_copied ? '已复制' : '复制',
                        style: TextStyle(fontSize: PfText.caption, color: pf.textDim)),
                  ],
                ),
              ),
            ),
          if (parts.isNotEmpty) ...<Widget>[
            const SizedBox(width: PfSpace.sp4),
            Expanded(
              child: Text(
                parts.join(' · '),
                style: TextStyle(fontSize: PfText.caption, color: pf.textDim),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 思考块（桌面 user_row/rows.rs ThinkingBlock）
// ---------------------------------------------------------------------------

class _ThinkingBlock extends StatefulWidget {
  const _ThinkingBlock({super.key, required this.text});

  final String text;

  @override
  State<_ThinkingBlock> createState() => _ThinkingBlockState();
}

class _ThinkingBlockState extends State<_ThinkingBlock> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final String text = widget.text;
    final String preview = text.trimLeft().split('\n').first;
    final String shown = preview.length > 240 ? preview.substring(0, 240).trimRight() : preview.trimRight();
    final TextStyle mono = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const <String>['Courier New'],
      fontSize: PfText.small,
      height: PfText.lineHeight,
      color: pf.textMuted,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp5, vertical: PfSpace.sp3),
      decoration: BoxDecoration(
        color: pf.bg,
        borderRadius: BorderRadius.circular(PfRadius.rCard),
        border: Border.all(color: pf.border),
      ),
      child: InkWell(
        onTap: () => setState(() => _open = !_open),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: AppIcon(
                'lightbulb',
                size: 14,
                color: _open ? PfColors.thinkingBulb : pf.textMuted,
              ),
            ),
            const SizedBox(width: PfSpace.sp3),
            Expanded(
              child: _open
                  ? Text(text, style: mono)
                  : Text(
                      shown.isEmpty ? '…' : shown,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 工具卡（桌面 tool_card/tool.rs）
// ---------------------------------------------------------------------------

class _ToolCallCard extends StatefulWidget {
  const _ToolCallCard({super.key, required this.block});

  final PfToolCallBlock block;

  @override
  State<_ToolCallCard> createState() => _ToolCallCardState();
}

class _ToolCallCardState extends State<_ToolCallCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final PfToolCallBlock b = widget.block;
    final bool isError = b.isError;
    final Color borderC = isError ? PfColors.toolErrBorder : PfColors.toolOkBorder;
    final Color bgC = isError ? PfColors.toolErrBg : PfColors.toolOkBg;
    final Color nameC = isError ? PfColors.toolErrName : PfColors.toolOkName;
    final Color topC = isError ? PfColors.toolErrTop : PfColors.toolOkTop;
    final TextStyle mono13 = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const <String>['Courier New'],
      fontSize: PfText.small,
      height: PfText.lineHeight,
      color: pf.textMuted,
    );
    final TextStyle mono12 = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const <String>['Courier New'],
      fontSize: PfText.micro,
      height: PfText.lineHeight,
    );
    final String preview = b.argsPartial && b.result.isEmpty && !b.resultArrived
        ? '生成参数中…'
        : b.args.replaceAll(RegExp(r'\s+'), ' ').trim();
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bgC,
        borderRadius: BorderRadius.circular(PfRadius.rCard),
        border: Border.all(color: borderC),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp5, vertical: PfSpace.sp3),
              child: Row(
                children: <Widget>[
                  Text(
                    b.name,
                    style: mono12.copyWith(fontWeight: FontWeight.w600, color: nameC),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono12.copyWith(color: pf.textDim),
                    ),
                  ),
                  const SizedBox(width: 7),
                  AppIcon(
                    _open ? 'chevron-up' : 'chevron-down',
                    size: 10,
                    color: pf.textDim,
                  ),
                ],
              ),
            ),
          ),
          if (_open) ...<Widget>[
            if (b.args.trim().isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp5, vertical: PfSpace.sp4),
                decoration: BoxDecoration(
                  color: pf.bgSubtle,
                  border: Border(top: BorderSide(color: topC)),
                ),
                child: Text(b.args, style: mono13),
              ),
            if (b.result.trim().isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: PfSpace.sp5, vertical: PfSpace.sp4),
                decoration: BoxDecoration(
                  color: pf.bgSubtle,
                  border: Border(top: BorderSide(color: topC)),
                ),
                child: Text(
                  b.result,
                  style: mono13.copyWith(color: isError ? NameColor.of(pf, nameC) : pf.textMuted),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// 只是给错误结果一个更好读的颜色：失败工具结果用 danger。
abstract final class NameColor {
  static Color of(PfColors pf, Color nameC) => nameC == PfColors.toolErrName ? pf.danger : pf.textMuted;
}

// ---------------------------------------------------------------------------
// bash 消息（桌面 render_bash_msg：复用工具卡）
// ---------------------------------------------------------------------------

class _BashMessage extends StatelessWidget {
  const _BashMessage({super.key, required this.message});

  final PfMessage message;

  @override
  Widget build(BuildContext context) {
    final PfColors pf = PfColors.of(context);
    final PfBashInfo? info = message.bash;
    if (info == null) return const SizedBox.shrink();
    final bool isError = !info.cancelled && (info.exitCode != null && info.exitCode != 0);
    String result = info.output.trimRight();
    if (result.isEmpty) result = '(no output)';
    if (info.cancelled) {
      result += '\n(command cancelled)';
    } else if (info.exitCode != null && info.exitCode != 0) {
      result += '\nCommand exited with code ${info.exitCode}';
    }
    final String name = info.excluded ? 'bash (local)' : 'bash';
    final String args = '{"command": ${_jsonString(info.command)}}';
    return Padding(
      padding: const EdgeInsets.only(bottom: PfSpace.sp7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _ToolCallCard(block: PfToolCallBlock(
            id: '',
            name: name,
            args: args,
            result: result,
            isError: isError,
            argsPartial: false,
            resultArrived: true,
          )),
          if (info.running)
            Padding(
              padding: const EdgeInsets.only(top: PfSpace.sp2),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.5, color: pf.textDim),
                  ),
                  const SizedBox(width: PfSpace.sp3),
                  Text('执行中', style: TextStyle(fontSize: PfText.small, color: pf.textDim)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static String _jsonString(String s) =>
      s.replaceAll('\\', '\\\\').replaceAll('"', '\\"').replaceAll('\n', '\\n');
}

// ---------------------------------------------------------------------------
// 轮分割辅助（对齐桌面 turn/render.rs）
// ---------------------------------------------------------------------------

bool _displayable(PfBlock b) {
  switch (b) {
    case PfTextBlock(:final String text):
      return text.trim().isNotEmpty;
    case PfThinkingBlock(:final String text):
      return text.trim().isNotEmpty;
    case PfToolCallBlock():
      return true;
    case PfImageBlock():
      return false; // 手机端暂不显示图片
  }
}

int _answerStart(PfMessage m) {
  int i = m.blocks.length;
  while (i > 0) {
    final PfBlock b = m.blocks[i - 1];
    if (b is PfTextBlock || b is PfImageBlock) {
      i--;
    } else {
      break;
    }
  }
  return i;
}

int _answerLen(PfMessage m) {
  final int start = _answerStart(m);
  final int len = m.blocks.length - start;
  // 只算有文本的尾部段
  bool hasText = false;
  for (int i = start; i < m.blocks.length; i++) {
    final PfBlock b = m.blocks[i];
    if (b is PfTextBlock && b.text.trim().isNotEmpty) hasText = true;
  }
  return hasText ? len : 0;
}

int _finalAssistantPos(List<PfMessage> turn) {
  for (int i = turn.length - 1; i >= 0; i--) {
    if (turn[i].role == 'assistant' && _answerLen(turn[i]) > 0) return i;
  }
  for (int i = turn.length - 1; i >= 0; i--) {
    if (turn[i].role == 'assistant') return i;
  }
  return -1;
}
