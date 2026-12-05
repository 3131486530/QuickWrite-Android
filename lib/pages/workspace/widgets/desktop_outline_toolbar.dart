import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/text_style_range.dart';
import 'package:quick_write/pages/workspace/editor/outline_editor.dart';

/// 桌面端大纲工具条高度
const double _kOutlineToolbarHeight = 34;

/// 单个按钮的尺寸
const double _kButtonSize = 26;
const double _kIconSize = 16;

/// 桌面端大纲编辑器可视化工具条
///
/// 移动端在大纲页底部有 [MobileOutlineToolbar]，桌面端原先只有节点右键菜单，
/// 层级、样式与节点插入都藏在右键里。本工具条把这些高频操作摊到编辑区上方，
/// 直接调用 [OutlineEditorState] 的公开方法，不复制移动端实现、不改动移动端调用链。
///
/// 仅在桌面端的大纲标签页显示；正文标签页、只读标签页不显示。
class DesktopOutlineToolbar extends StatefulWidget {
  const DesktopOutlineToolbar({super.key});

  @override
  State<DesktopOutlineToolbar> createState() => _DesktopOutlineToolbarState();
}

class _DesktopOutlineToolbarState extends State<DesktopOutlineToolbar> {
  /// 是否已排过一次帧后刷新，避免首帧编辑器状态未就绪时不显示
  bool _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _scheduleRefresh();
  }

  /// 编辑器状态在首帧构建后才可用，等一帧再刷新一次
  void _scheduleRefresh() {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (mounted) setState(() {});
    });
  }

  /// 当前标签页的大纲编辑器状态，不是大纲标签页时返回 null
  OutlineEditorState? _currentEditorState() {
    final tab = context.read<WorkspaceProvider>().currentTab;
    if (tab == null || !tab.usesOutlineEditor || tab.isReadOnly) return null;
    final state = tab.editorKey.currentState;
    return state is OutlineEditorState ? state : null;
  }

  /// 执行操作并刷新按钮可用状态
  void _runAction(VoidCallback action) {
    action();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // 切换标签页后需要重新判断显隐与编辑器状态
    context.watch<WorkspaceProvider>();
    if (!PlatformCapabilities.isDesktop) return const SizedBox.shrink();

    final OutlineEditorState? state = _currentEditorState();
    if (state == null) {
      // 首帧 editorKey 尚未挂上，等下一帧再试
      _scheduleRefresh();
      return const SizedBox.shrink();
    }

    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final TextStyleFlags flags = state.currentTextStyleFlags;
    final bool batchMode = state.isBatchSelectionMode;

    return Container(
      height: _kOutlineToolbarHeight,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border(bottom: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            // 层级：提升 / 缩进
            _buildButton(
              icon: Icons.format_indent_decrease,
              tooltip: '提升层级',
              onPressed: state.canOutdentActiveNode ? state.outdentActiveNode : null,
            ),
            _buildButton(
              icon: Icons.format_indent_increase,
              tooltip: '缩进为子节点',
              onPressed: state.canIndentActiveNode ? state.indentActiveNode : null,
            ),
            _buildDivider(colorScheme),
            // 标题级别
            _buildHeadingMenu(state, colorScheme),
            _buildDivider(colorScheme),
            // 字形样式
            _buildButton(
              icon: Icons.format_bold,
              tooltip: '加粗',
              active: flags.bold,
              onPressed: () => _runAction(
                () => state.toggleTextStyle(TextStyleFlags.toggleBold),
              ),
            ),
            _buildButton(
              icon: Icons.format_italic,
              tooltip: '斜体',
              active: flags.italic,
              onPressed: () => _runAction(
                () => state.toggleTextStyle(TextStyleFlags.toggleItalic),
              ),
            ),
            _buildButton(
              icon: Icons.format_underlined,
              tooltip: '下划线',
              active: flags.underline,
              onPressed: () => _runAction(
                () => state.toggleTextStyle(TextStyleFlags.toggleUnderline),
              ),
            ),
            _buildButton(
              icon: Icons.format_strikethrough,
              tooltip: '删除线',
              active: flags.strikethrough,
              onPressed: () => _runAction(
                () => state.toggleTextStyle(TextStyleFlags.toggleStrikethrough),
              ),
            ),
            _buildDivider(colorScheme),
            // 插入：图片 / 表格 / 关联 / 备注
            _buildButton(
              icon: Icons.image_outlined,
              tooltip: '插入图片',
              onPressed: () => _runAction(state.pickImageForActiveNode),
            ),
            _buildButton(
              icon: Icons.table_chart_outlined,
              tooltip: '插入表格',
              onPressed: () => _runAction(state.insertTableForActiveNode),
            ),
            _buildButton(
              icon: Icons.link,
              tooltip: '插入关联',
              onPressed: state.canAddLinkForActiveNode
                  ? () => _runAction(state.showLinkDialogForActiveNode)
                  : null,
            ),
            _buildButton(
              icon: Icons.sticky_note_2_outlined,
              tooltip: '添加备注',
              onPressed: () => _runAction(state.startNoteEditingForActiveNode),
            ),
            _buildDivider(colorScheme),
            // 批量选择
            _buildButton(
              icon: batchMode ? Icons.close : Icons.checklist_rounded,
              tooltip: batchMode ? '退出批量选择' : '批量选择节点',
              active: batchMode,
              onPressed: () => _runAction(
                batchMode
                    ? state.exitBatchSelectionMode
                    : state.enterBatchSelectionMode,
              ),
            ),
            if (batchMode) ...[
              _buildButton(
                icon: Icons.copy_rounded,
                tooltip: '复制选中节点',
                onPressed: () => _runAction(state.copySelectedNodes),
              ),
              _buildButton(
                icon: Icons.delete_outline_rounded,
                tooltip: '删除选中节点',
                onPressed: () => _runAction(state.deleteSelectedNodes),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 标题级别下拉菜单
  Widget _buildHeadingMenu(OutlineEditorState state, ColorScheme colorScheme) {
    return PopupMenuButton<int>(
      tooltip: '标题级别',
      position: PopupMenuPosition.under,
      padding: EdgeInsets.zero,
      onSelected: (level) => _runAction(() => state.setHeadingLevel(level)),
      itemBuilder: (context) => const <PopupMenuEntry<int>>[
        PopupMenuItem<int>(value: 1, height: 36, child: Text('一级标题')),
        PopupMenuItem<int>(value: 2, height: 36, child: Text('二级标题')),
        PopupMenuItem<int>(value: 3, height: 36, child: Text('三级标题')),
        PopupMenuItem<int>(value: 0, height: 36, child: Text('正文')),
      ],
      child: SizedBox(
        width: 44,
        height: _kButtonSize,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.format_size_rounded, size: _kIconSize, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 1),
            Icon(Icons.arrow_drop_down, size: 12, color: colorScheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  /// 竖向分隔线
  Widget _buildDivider(ColorScheme colorScheme) {
    return Container(
      width: 1,
      height: 14,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: colorScheme.outlineVariant,
    );
  }

  /// 通用图标按钮
  Widget _buildButton({
    required IconData icon,
    required String tooltip,
    VoidCallback? onPressed,
    bool active = false,
  }) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color color = onPressed == null
        ? colorScheme.onSurfaceVariant.withValues(alpha: 0.35)
        : (active ? colorScheme.primary : colorScheme.onSurfaceVariant);

    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          width: _kButtonSize,
          height: _kButtonSize,
          alignment: Alignment.center,
          decoration: active
              ? BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                )
              : null,
          child: Icon(icon, size: _kIconSize, color: color),
        ),
      ),
    );
  }
}