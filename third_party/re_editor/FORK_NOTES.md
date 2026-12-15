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

## 四、维护约定

1. 改内核后至少做一次 `dart format -o none` 静态解析校验，再推 CI 跑「Analyze errors only」。
2. 行偏移表与高亮范围必须同源更新；编辑后旧范围按 delta 平移，不能只裁尾。
3. 只重绘受影响行，不做整屏 `markNeedsPaint`。
4. 一帧内多次高亮结果只应用最后一次，过期结果按 requestId 丢弃。