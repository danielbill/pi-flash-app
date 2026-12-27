# 手机端 UI 规范（PF 桌面 CSS 迁移设计）

> **唯一真源**：PF 桌面仓库
> - `docs/UI设计/UI组件规范.md`（间距 / 圆角 / 图标 / 控件尺寸）
> - `docs/UI设计/字体大小设置.md`（字体双轨：`ui_size` 面板轨、`sess_size` 会话轨）
> - `crates/app/src/appearance/theme.rs`（颜色令牌）
> - `crates/app/src/session/messages/**` + `editor/markdown/**`（会话块级样式）
>
> 手机端**不另设计一套**：把桌面令牌与块级样式原样搬过来，只做两件手机特有事——
> ① 单列纵向布局；② 触屏命中区放大（按钮 ≥ 40dp、列表行 ≥ 48dp，仅作用于可点外壳，正文/卡片内部仍按桌面数值）。
> **本文件是 app 代码的唯一尺寸/颜色来源**：`app/lib` 里出现的颜色、间距、字号、圆角、图标都必须对到本文令牌；
> 对不上的视为 bug，禁止再出现散落的裸数字（如 `fontSize: 12.5` / `EdgeInsets.all(11)`）。

---

## 1 颜色令牌

`app/lib/pf_theme.dart` → `PfColors`（浅色 = PF 默认主题 **mist**；深色 = PF **night owl**）。
代码里禁止出现 `Color(0x...)`（下面表格中列出的硬编码工具状态色除外）、禁止用 Material 默认的 seed 蓝色。

| 令牌 | mist（浅） | night owl（深） | 用途（桌面语义） |
|---|---|---|---|
| `bg` | `#f4f8f7` | `#011627` | 页面/内容底、思考块底 |
| `bgPanel` | `#e9f0ee` | `#021d33` | 输入框、面板、卡片底 |
| `bgHover` | `#e0eae7` | `#0b253a` | hover 底；**会话代码块底（浅色）** |
| `bgSelected` | `#d7e4df` | `#14344f` | 列表/菜单选中 |
| `border` | `#afc4ba` | `#122d42` | 分割线、卡片 1px 边框 |
| `text` | `#202e2b` | `#d6deeb` | 正文 |
| `textMuted` | `#455f56` | `#89a4bb` | 次要正文（工具结果、思考正文） |
| `textDim` | `#52685f` | `#5f7e97` | 辅助（参数摘要、耗时、时间） |
| `textSoft` | `#8a9d95` | `#4b6479` | 最弱说明 |
| `textFaint` | `#a3b0aa` | `#395a75` | placeholder |
| `accent` | `#1e6559` | `#82aaff` | 主色：发送键、链接、选中描边、spinner |
| `accentHover` | `#174f46` | `#9dbaff` | 主色 hover |
| `accentContrast` | `#ffffff` | `#011627` | accent 上的文字/图标 |
| `userBg` | `#e0efeb` | `#1d3b53` | 用户消息气泡底 |
| `toolBg` | `#ecf3f0` | `#031f36` | 工具执行区底 |
| `bgSubtle` | `rgba(24,65,50,0.04)` | `rgba(255,255,255,0.08)` | 行内 code 底、工具展开体底、引用底 |
| `chrome` | `#dfe9e5` | `#010e1a` | 顶栏 |
| `nav` | `#eef4f1` | `#02203a` | 抽屉 |
| `danger` | `#c25460` | `#ef5350` | 错误/危险文字 |
| `mdCodeBg` | `bgHover` | `bgPanel` | 会话 markdown 代码块底（桌面 `md_code_bg`） |
| `mdQuoteBg` | `mdCodeBg` 50% 混 `bg` | 同左 | 引用块底（桌面 `md_quote_bg`） |

派生/硬编码（桌面就是写死的，手机照抄）：
- 工具卡成功：边框 `#22c55e` 25%，底 4%，工具名 `#16a34a`，顶分隔 20%
- 工具卡失败：边框 `#f87171` 45%，底 5%，工具名 `#f87171`，顶分隔 25%
- 思考块展开时灯泡色 `#d4a017`（收起时 `textMuted`）
- 未读/完成通知点 `notice` `#3aa6d0`、警告点 `warn` `#facc15`（`PfColors.notice` / `PfColors.warn`，两主题同色）

### 语法高亮（`PfSyntax`，随主题成对）
映射桌面 `MIST_SYNTAX` / `NIGHT_OWL_SYNTAX` 到 flutter_highlight 的 15 槽
（plain/comment/keyword/string/number/ty/function/variable/property/operator/punct/title/strong/italic/marker）。
禁止用 githubTheme / atomOneDarkTheme 等第三方盘——换主题必须与桌面一致。

---

## 2 字号与行高（会话轨 `sess_size(delta)`，基准 15）

| 令牌 | 值（默认） | 桌面对应 | 用途 |
|---|---|---|---|
| `heading1` | 17.24 | `sess_size(0) + 14*.16` | markdown h1 |
| `heading2` | 16.12 | `+ 14*.08` | h2 |
| `heading3` | 14.72 | `− 14*.02` | h3 |
| `body` | **15** | `sess_size(0)` | 正文、用户消息、最终回答、h4+、工作详情行 |
| `code` | 14 | `sess_size(-1)` | 代码块、表体 |
| `small` | 13 | `sess_size(-2)` | 思考、工具参数/结果、工具卡整体 |
| `micro` | 12 | `sess_size(-3)` | 工具名、参数摘要、耗时 |
| `agentName` | 14 | `sess_size(-1)` | 每条 assistant 的模型名行 |
| `caption` | 11 | `ui(11)` / `ui(11.5)` | 时间、费用、操作栏 |
| `inlineCode` | 13.88 | `spec.size − 1.12` | 行内 code |

行高：全部 **1.5**（`height: 1.5`），包括代码块、思考、工具参数。
段落间距：**8**（`paragraph_gap: 0.5rem`）。

---

## 3 间距令牌（桌面 SP 标尺）

| 令牌 | 值 | 用途 |
|---|---|---|
| `sp1` | 2 | 微调 |
| `sp2` | 4 | 图标组间隙 |
| `sp3` | 6 | 紧凑 gap、卡片行内 padding |
| `sp4` | 8 | 标准 gap（图标↔文字、块间距、工具 head 垂直 padding） |
| `sp5` | 10 | 列表/工具头水平 padding、代码/思考卡 px |
| `sp6` | 12 | 卡片内 padding、气泡水平 padding |
| `sp7` | 16 | 消息轮间距（`mb 16`）、弹窗内 padding |
| `sp8` | 20 | 大区块间距 |
| `sp9` | 24 | 页级 |
| `sp10` | 32 | 容器留白 |

桌面特例值（照抄）：工具卡 head `gap 7`、`px 10 py 6`；思考块 `gap 6 px 10 py 6`；
工作详情折叠行 `gap 6 px 8 py 4 ml -8`；消息轮 `mb 16`；轮内块容器 `gap 8`。

---

## 4 圆角令牌

| 令牌 | 值 | 用途 |
|---|---|---|
| `rXs` | 3 | 徽标 |
| `rInline` | 5 | 行内 code、输入框、列表行、菜单行、复制钮 |
| `rCtrl` | 6 | 按钮、tab、工作详情折叠行、图标按钮 |
| `rCard` | **7** | 代码块、思考块、工具卡（桌面实测 `rounded(px(7.))`） |
| `rMenu` | 8 | 菜单壳、抽屉行 |
| `rModal` | 10 | 弹窗 |
| `rBubble` | **12** | 用户消息气泡（桌面 `rounded(px(12.))`） |
| `rCapsule` | 16+ | 输入胶囊、pill、状态条 |
| `rFull` | 999 | 圆形按钮、状态点 |

---

## 5 图标（PF 同款 SVG，`AppIcon`）

| 令牌 | 值 | 用途 |
|---|---|---|
| `AppIconSize.inline` | 16 | 正文/标签/卡片标题/折叠行、列表行、按钮内（默认） |
| `AppIconSize.action` | 20 | 顶栏圆钮、输入栏前缀、列表前导 |
| `AppIconSize.emphasis` | 24 | 强调 |
| `AppIconSize.display` | 48 | 空态/引导页 |
| 特例 | 10 | 桌面工具卡 chevron（`ICON_INDICATOR`）；12 工作详情 chevron |

图标集唯一来源：`app/assets/icons/`（`cp -r D:/ai_workspace/pi-flash/crates/app/assets/icons`），**禁止 Material Icons**。

---

## 6 会话区组件规格（逐件对桌面）

### 6.1 消息轮（assistant turn）
桌面 `turn/render.rs`：用户消息 → 下一条用户消息之间的全部 assistant 消息 = 一轮。
- 轮容器 `mb 16`。
- **工作中（流式）**：平铺渲染，每条 assistant 带模型名行（`agentName 14 textDim`），thinking / toolCall / text 就地展开；流式那条模型名行带 token 估算。
- **轮结束**（有最终回答）：thinking + toolCall + 前置 text 收进「**工作详情**」折叠组，**默认折叠**；折叠行 = chevron 12 + `工作详情`（`body 15 textMuted`，`px 8 py 4`，圆角 6，hover `bgHover`）；展开后组内每块 `gap 8`；最终回答（末条 assistant 尾部连续 text/image）留在组外。
- 无最终回答（全工具调用/被中止）：组默认展开。
- 消息列表底部（轮尾）：usage/费用行 `caption 11`。

### 6.2 用户消息
桌面 `user_row/mod.rs`：**右对齐、最大宽度 85%**；`userBg` 底 + **1px accent 20% 边框**；**圆角 12**；**padding 8/12**；内容**也走 markdown**（不是纯文本）；行高 1.5；每条 `mb 16`。
（手机沿用 85% 宽；触屏无需放大内边距。）

### 6.3 思考块（Thinking）
桌面 `user_row/rows.rs`：
- 卡片 `w-full`、`px 10 py 6`、**圆角 7**、**1px `t.border`**、底 `t.bg`、等宽字体、字号 `sess−2 = 13`、行高 1.5、文字 `textMuted`。
- 收起：`lightbulb 14`（`textMuted`）+ 一行预览（首行、≤240 字、省略号）；**无 "思考过程" 文案、无 chevron**。
- 展开：`lightbulb 14` 变 `#d4a017` + 全文 `textMuted`（pre-wrap）。
- 右侧时长 `textDim` `13`。

### 6.4 工具卡（ToolCall）
桌面 `tool_card/tool.rs`：
- 卡片 `w-full`、**圆角 7**、overflow hidden、字号 `sess−2 = 13`、**1px 状态色边框**、状态色底（见 §1 派生色）。
- 头行：`gap 7`、`px 10 py 6`；工具名 **等宽 `sess−3 = 12` SEMIBOLD** 状态色；参数摘要 **等宽 12 `textDim`** 单行省略；耗时 `12 textDim`；chevron **10** `textDim`（展开旋转 150ms）。
- 展开参数体：`border-top 1px` 顶线色、底 `bgSubtle`、`px 10 py 8`、**等宽 13**、行高 1.5、`textMuted`。
- 结果体：同参数体样式（`paired_result`），错误时红。
- 手机上不需要 DIFF / 子代理专卡（v0 无 details 字段）；**bash 消息复用同款工具卡**（名字 `bash`、参数 `{"command": …}`、结果 output + 后缀行）。

### 6.5 bash 消息
桌面 `user_row/mod.rs::render_bash_msg`：合成工具卡复用 §6.4。
- 名字：`excluded ? "bash (local)" : "bash"`；参数 `{"command": …}`；
- 失败 = `!cancelled && exit_code != 0`（非零退出码红，取消不算）；
- 结果 = `output.trim_end()`，空时 `(no output)`，取消追加 `(command cancelled)`，非零退出追加 `Command exited with code N`；
- 运行中在卡下加一行 `mt4 gap6 sess−3 13 textDim` 的「执行中」。

### 6.6 Markdown 块级（桌面 `textview.rs` + `markdown/**`）
- 正文：`body 15`、行高 1.5、`text` 色；段落间距 8。
- 标题：h1 17.24 / h2 16.12 / h3 14.72 / h4+ 15，粗体，`text` 色；下边距 ≈ 4.8。
- **代码块**：底 `mdCodeBg`（浅 = `bgHover`，深 = `bgPanel`）、**1px `border`**、**圆角 7**、**padding 12**、等宽 `code 14`、行高 1.5；**无语言栏**（桌面消息内没有 header）；**右上角复制钮**：22×22（图标 `copy 14` + 4 内边距）、`top 6 right 8`、无边框、hover 显影；代码可横向滚动。
- **行内 code**：底 `bgSubtle`、1px `border` 70%、**圆角 5**、`px 5 py 1`、等宽 13.88、`text` 色。
- **引用**：底 `mdQuoteBg`、左侧 3px `border`?（— 桌面见 `render_blockquote`，手机按显式左竖线 + 淡底）。
- **表格**：1px `border` 框、表头 `15` 粗、表体 `14`、单元格 `px 10 py 6`、横向滚动。
- **列表**：marker 用 `textMuted`；无序圆点 0.45em；条目缩进对齐。
- 链接：`accent` + 下划线。

### 6.7 输入栏（composer）
桌面是 `rounded16 pt10 pb7` 胶囊 + 发送/停止 36×36 正圆。手机触屏：
- 白/面板底 `bgPanel`、**1px `border`**、圆角 16（胶囊）、占位 `textFaint`；
- 发送键 42×42 圆形 `accent` 底 + `accentContrast` 箭头；busy 时换成停止/插话；
- 高度/留白沿用现有触屏档（不缩小命中区）。

### 6.8 顶栏 / 抽屉
- 顶栏：高 44 左右的 `chrome` 底或透明渐变 + 胶囊标题（`body` 加粗）；圆形图标钮 42（图标 `action 20`）。
- 抽屉：底 `nav`；会话行高 ≥ 48、`px 10 pr 10 gap 8`、圆角 8；标题 `body`，时间/条数 `caption textDim`；选中 `bgSelected`。

---

## 7 Flutter 落点映射

| 桌面 | Flutter（app/lib） |
|---|---|
| `theme.rs` 令牌 | `pf_theme.dart` → `PfColors`（`mist` / `nightOwl`）、`ThemeData pfLightTheme()/pfDarkTheme()` |
| `sess_size` / `ui_size` | `PfText`（§2 表） |
| SP 标尺 | `PfSpace`（§3 表） |
| `R_*` 圆角 | `PfRadius`（§4 表） |
| `ui::icon` | `app_icon.dart` → `AppIcon('name')` + `AppIconSize`（§5） |
| `AgentMarkdown` / `TextViewStyle` | `markdown_view.dart`（`MarkdownView`） |
| `render_tool_card` | `chat_page.dart` → `_ToolCallCard` |
| `render_bash_msg` | `chat_page.dart` → `_BashCard` |
| `ThinkingBlock` | `chat_page.dart` → `_ThinkingTile` |
| `render_assistant_turn`（工作详情分组） | `chat_page.dart` → `_buildMessages` 轮分组 |
| `theme.rs` syntax | `markdown_view.dart` → flutter_highlight 自定义 `Map<String,dynamic>` 按 `PfSyntax` 生成 |

---

## 8 分阶段落地计划

- **P0 令牌层**：`pf_theme.dart`（PfColors/PfText/PfSpace/PfRadius/PfSyntax + ThemeData），`main.dart` 接入 `pfLightTheme()/pfDarkTheme()`；全局颜色不再走 `ColorScheme.fromSeed`。
- **P1 Markdown 对齐**：`markdown_view.dart` 按 §6.6 重写（代码块无语言栏 + 右上角复制、内联 code、标题梯度、表格/引用、语法盘换 PF 语法色）。
- **P2 会话区组件**：用户气泡、思考块、工具卡、bash 卡、模型名行、工作详情折叠组、轮间距（§6.1–6.5）。
- **P3 外壳**：顶栏 / 抽屉 / 输入栏 / 连接页走令牌（§6.7–6.8）。
- **P4 深色**：night owl 全量生效（`ThemeMode.system` 下两套都走 PF 盘）。
- **P5 验收**：`flutter analyze` + `flutter test` + 集成测试 + 模拟器截图（浅/深各一张）对照桌面；每次改动只改 `pf_theme.dart` 一处令牌。

**完成标准**：代码中无 Material 默认色、无裸字号/裸间距（全部 `PfText`/`PfSpace`/`PfRadius`/`PfColors`）；截图与桌面 PF 的同一条消息（用户气泡+思考+工具卡+代码块+回答）并排比对风格一致。
