# re_editor fork 说明

本目录是 `reqable/re-editor` 的 fork，作为 QuickWrite-Android 的 path 依赖使用。
本文件记录自研改动与上游修复回移情况，改动此处代码前请先读完。

## 一、与上游的关系

- 上游仓库只作**只读参照**，永远不整包 merge，也不做整包升级。
- Flutter 大版本是硬约束：上游 3.47 拆包改动会让 2667 行自研补丁成片冲突并直接编译失败。
- 上游修复一律以 **cherry-pick 单个 commit** 的方式手工回移，回移后必须过静态解析校验与 CI。

## 二、自研改动清单

### 1. 外部滚动容器接管（intrinsic 模式）

正文编辑器外层需要接管滚动，内核不再自己 `jumpTo`，而是把排版结果交给外部容器。

- `lib/src/_code_field.dart`
  - `_intrinsic`：存在外部 `ScrollController` 时生效。
  - `_intrinsicBufferLines`：视口上下各多排若干行，避免滚动时露出空白。
  - `_revealInExternalViewport(...)`：把「显示某一行」的诉求转交外部容器。
  - `makePositionVisible` / `makePositionCenterIfInvisible` 在 intrinsic 模式下不再直接跳转。
  - 查询方法：`contentBottomOfLine` / `contentHeightOfLine` / `contentTopOfPosition` / `refreshVisibleParagraphs`，供外层在 Layout 阶段对齐末行与光标行。
- `lib/src/code_scroll.dart`
  - 对外暴露 `contentBottomOfLine` / `contentHeightOfLine` / `contentTopOfPosition` / `preferredLineHeight` / `refreshVisibleParagraphs`。
  - 排版未完成或越界时一律返回 null / 0，不抛异常。

### 2. 段落缓存按内容指纹命中

- `lib/src/_code_paragraph.dart`
  - 缓存 key 由 `TextSpan` 实例身份改为内容指纹：`Object.hash(plainText, _spanFingerprint(span))`。
  - 命中前再校验 `text` 与指纹，避免同一哈希碰撞导致串色。
  - 缓存上限 1024 条，超出按插入顺序淘汰。
  - 原实现以 `TextSpan` 身份作 key，每帧重建 span 时命中率恒为 0，等于每键全文重排。

### 3. 高亮与节流（配合上层使用）

- 行级缓存与「无可见变化跳过重绘」由上层 `re_editor_span_builder` 与内核缓存共同支撑。
- 硬约束：任何优化都**不允许出现「无色」中间态**，宁可暂时不准，不可暂时没有。

## 三、已回移的上游修复

| 上游 commit | 日期 | 内容 |
| --- | --- | --- |
| `7426377f68` | 2026-11-27 | 释放 `_floatingCursorScrollTimer`；`CodeScrollController` 只释放自己 new 的 `ScrollController`，调用方传入的实例归调用方 |
| `e2f4a967de` | 2026-10-09 | 统一改用 `GlobalKey` 扩展 `render` 取渲染对象，未挂载或形态不符时返回 null，替代 `as _CodeFieldRender` 强转 |
| `28d9fc06c5` | 2026-08-21 | 纵向跳转收敛到可滚动范围；`_updateDisplayRenderParagraphs` 增加 `_kMaxLayoutCycles = 10` 循环上限，首行已是最前时不再重建，修复打开文件期间持续抖动/卡死 |

## 四、单测

`test/paragraph_cache_test.dart` 覆盖三层契约，在 fork 目录内 `flutter test` 即可跑：

| 层次 | 覆盖点 |
| --- | --- |
| 段落缓存命中 | 同内容同样式的新建 `TextSpan` 必须复用同一 `IParagraph`；文本改动、行内样式改动、排版宽度变化、首行缩进变化都必须重建；超出 1024 条上限清空后仍能正常命中 |
| 段落坐标换算 | 单行与显式换行的 `length` / `lineCount`；`getLineBoundary` 不跨换行符；字符偏移与像素偏移可往返；视觉首行缩进让首行坐标整体右移、命中判定能把缩进扣回 |
| 选区换算 | 行号 + 行内偏移原样读回；全选覆盖首行首到末行尾；左右移动跨行时行号与行内偏移同步换算；跨行选区可拆成起止位置；空文档光标停在唯一空行起点 |
| emoji 与 ZWJ 边界 | 单个 emoji 与 ZWJ 家族序列的 UTF-16 长度和字素长度不同；`takeCharacter` / `skipCharacter` / `takeLastCharacter` / `skipLastCharacter` / `takeCharacterAt` 一律按字素切，不切出半个代理对；一行只有一个 emoji 时 `skipLastCharacter(1)` 能整行删干净（行尾退格判据必须是 `characterLength == 1` 而不是 `length == 1`）；ZWJ 序列在排版层不被拆成多行，起止位置同高 |
| 合成字素簇坐标兜底 | 簇内部偏移（1~10）、簇尾偏移、混排文本中的簇内部偏移调 `getOffset` 均返回非空，且纵坐标与簇起点同高；`offset 0` 仍回到 `_lineStartInset` |

- 内核里 `_CodeParagraphProvider`、`_CachedParagraph`、行偏移表都是库私有成员，库外测试完全拿不到，因此新增 `lib/src/paragraph_cache_probe.dart`（`DebugCodeParagraphCache`）作为**只转发、不加逻辑**的探针。生产代码不引用它，tree shaking 会整类丢弃。
- 引擎行为：ZWJ 家族序列在排版层被引擎合成一个字素簇，簇内部偏移（含簇尾）在 `getBoxesForRange` 里取不到 caret box，因此 `_ParagraphImpl.getOffset` 的上下两路探测都会返回 null。这是 Flutter 引擎行为，不是 fork 改动引入的。
- fork 兜底：`_ParagraphImpl.getOffset` 在上下两路都为空时调用 `_snapClusterOffset`，以该偏移为中心向前、向后逐 code unit 探测最近的可用偏移并返回其坐标，探测上限 `_kClusterSnapMaxSteps = 16`，正常路径不进入该分支。效果是光标落在簇内部时贴在最近的字素边界上绘制，而不是整条光标消失；整行只由合成簇构成、两侧都取不到 box 的极端情形退化为段落首行行首坐标（贴近行首但不丢光标）。上层 `_CodeFieldCaretPainter` / `_CodeFieldSelectionsPainter` / `caretDxOf` / `getUpPosition` / `getDownPosition` 的 null 分支保留为防御，正常不再触发。
- 探针只读取缓存状态与 key 计算，不改变任何排版行为。补断言时优先用探针验证缓存契约，**不要为了可测性去改内核逻辑**。
- CI 在「Run unit tests」之后追加「Run re_editor fork tests」：`cd third_party/re_editor && flutter test`，失败即停止出包。

## 五、维护约定

1. 改内核后至少做一次 `dart format -o none` 静态解析校验，再推 CI 跑「Analyze errors only」。
2. 行偏移表与高亮范围必须同源更新；编辑后旧范围按 delta 平移，不能只裁尾。
3. 只重绘受影响行，不做整屏 `markNeedsPaint`。
4. 一帧内多次高亮结果只应用最后一次，过期结果按 requestId 丢弃。