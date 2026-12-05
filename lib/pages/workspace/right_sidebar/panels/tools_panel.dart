import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/models/quick_phrase.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/clipboard_state_cache.dart';
import 'package:quick_write/core/utils/no_transition_route.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/workspace/graph/graph_list_page.dart';
import 'package:quick_write/pages/workspace/name_gen/name_generator_dialog.dart';
import 'package:quick_write/pages/workspace/reader/reading_mode_entry.dart';
import 'package:quick_write/pages/workspace/right_sidebar/widgets/book_info_section.dart';
import 'package:quick_write/pages/workspace/right_sidebar/widgets/tools_display_settings.dart';
import 'package:quick_write/pages/workspace/right_sidebar/widgets/writing_stats_section.dart';
import 'package:quick_write/pages/workspace/sensitive_word/sensitive_word_check_dialog.dart';
import 'package:quick_write/pages/workspace/widgets/quick_phrase_manager_dialog.dart';
import 'package:quick_write/shared/widgets/qw_dialogs.dart';
import 'package:quick_write/shared/widgets/qw_snackbar.dart';

/// 工具面板
///
/// 右侧边栏的工具面板，上方为功能区（随机取名、敏感词），下方为按配置顺序
/// 展示的可见区块（书籍信息、码字统计）。两个区域的显示开关与区域内顺序由标题栏的
/// "显示设置"配置，配置状态由父级 [RightSidebar] 持有并通过参数传入。
class ToolsPanel extends StatefulWidget {
  /// 功能区可见项的显示顺序列表（元素为 [ToolsSection] 的 id）
  final List<String> functionOrder;

  /// 可见区块的显示顺序列表（元素为 [ToolsSection] 的 id）
  final List<String> sectionOrder;

  /// 是否展示顶部功能区
  ///
  /// 移动端码字统计面板复用本面板的区块内容，但只展示信息区块、不展示功能区
  final bool showFunctionSection;

  const ToolsPanel({
    super.key,
    required this.functionOrder,
    required this.sectionOrder,
    this.showFunctionSection = true,
  });

  @override
  State<ToolsPanel> createState() => _ToolsPanelState();
}

class _ToolsPanelState extends State<ToolsPanel> {
  /// 当前是否渲染功能区
  bool get _showFunctions => widget.showFunctionSection && widget.functionOrder.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      color: colorScheme.surface.withValues(alpha: 0.3),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 功能区（全部工具都关闭显示时不渲染）
            if (_showFunctions) _buildFunctionSection(context),
            // 按配置顺序渲染可见区块（书籍信息/码字统计）
            ..._buildSectionWidgets(),
          ],
        ),
      ),
    );
  }

  /// 按配置顺序构建信息区块列表（相邻区块之间留出间距）
  ///
  /// 首个区块与上方功能区之间的间距仅在功能区可见时添加
  List<Widget> _buildSectionWidgets() {
    final widgets = <Widget>[];
    for (final id in widget.sectionOrder) {
      final section = _buildSectionById(id);
      if (section == null) continue;
      if (widgets.isNotEmpty || _showFunctions) {
        widgets.add(const SizedBox(height: 20));
      }
      widgets.add(section);
    }
    return widgets;
  }

  /// 根据区块 ID 构建对应的区块组件
  ///
  /// 功能区 ID 返回 null，避免误渲染到信息区块列表
  Widget? _buildSectionById(String id) {
    switch (ToolsSection.fromId(id)) {
      case ToolsSection.bookInfo:
        return const BookInfoSection();
      case ToolsSection.stats:
        return WritingStatsSection(tracker: context.watch<WorkspaceProvider>().sessionTracker);
      case ToolsSection.nameGen:
      case ToolsSection.sensitiveWord:
      case ToolsSection.graph:
        return null;
    }
  }

  /// 构建分区标题（图标 + 文字）
  Widget _buildSectionHeader(BuildContext context, String title, IconData icon) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 16, color: colorScheme.primary),
        const SizedBox(width: 6),
        Text(
          title,
          style: context.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  /// 构建功能区
  ///
  /// 按配置顺序排列各功能工具卡片
  Widget _buildFunctionSection(BuildContext context) {
    // 按配置顺序收集工具卡片（单项之间留出间距）
    final buttons = <Widget>[];
    for (final id in widget.functionOrder) {
      final button = _buildFunctionButton(context, id);
      if (button == null) continue;
      if (buttons.isNotEmpty) buttons.add(const SizedBox(height: 8));
      buttons.add(button);
    }

    // 桌面端补齐的常用入口：快捷短语与阅读模式
    //
    // 这两项在移动端由工具栏与工具卡片承载，桌面端此前没有任何入口；
    // 这里固定渲染在可配置项之后，不写入显示设置的可配置列表，
    // 避免影响已有的功能区顺序缓存。
    if (buttons.isNotEmpty) buttons.add(const SizedBox(height: 8));
    buttons.add(
      _buildToolButton(
        context,
        icon: Icons.quickreply_rounded,
        title: '快捷短语',
        description: '点击短语插入正文，支持管理短语',
        onTap: _openQuickPhrases,
      ),
    );
    buttons.add(const SizedBox(height: 8));
    buttons.add(
      _buildToolButton(
        context,
        icon: Icons.chrome_reader_mode_rounded,
        title: '阅读模式',
        description: '全屏翻页阅读当前章节',
        onTap: _openReadingMode,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(context, '功能区', Icons.build_outlined),
        const SizedBox(height: 8),
        ...buttons,
      ],
    );
  }

  /// 根据区块 ID 构建对应的功能工具卡片
  ///
  /// 非功能区 ID 返回 null，避免误渲染到功能区
  Widget? _buildFunctionButton(BuildContext context, String id) {
    switch (ToolsSection.fromId(id)) {
      case ToolsSection.nameGen:
        return _buildToolButton(
          context,
          icon: Icons.casino_rounded,
          title: '随机取名',
          description: '一键生成角色姓名',
          onTap: _openNameGenerator,
        );
      case ToolsSection.sensitiveWord:
        return _buildToolButton(
          context,
          icon: Icons.gpp_bad_outlined,
          title: '敏感词检测',
          description: '扫描全书并定位敏感词',
          onTap: _openSensitiveWordCheck,
        );
      case ToolsSection.graph:
        return _buildToolButton(
          context,
          icon: Icons.account_tree_rounded,
          title: '白板',
          description: '自由摆放节点与连线，梳理思路',
          onTap: _openGraph,
        );
      case ToolsSection.bookInfo:
      case ToolsSection.stats:
        return null;
    }
  }

  /// 打开白板
  ///
  /// 图谱按书籍存放在书籍目录下的 graphs 子目录，入口页负责新建与列表，
  /// 具体画布在独立页面编辑，不占用正文编辑器内核。
  void _openGraph() {
    final provider = context.read<WorkspaceProvider>();
    Navigator.of(context).push(
      NoTransitionPageRoute<bool>(
        builder: (_) => GraphListPage(bookTitle: provider.bookTitle),
      ),
    );
  }

  /// 打开随机取名弹窗
  ///
  /// 打开前记录编辑器是否处于光标焦点；取到名字后若原本在正文中输入，
  /// 则把名字直接回插到光标处，否则只保留已复制的剪贴板内容。
  Future<void> _openNameGenerator() async {
    final provider = context.read<WorkspaceProvider>();
    final bool editorHadFocus = provider.currentEditorHasFocus;
    final String? name = await showNameGeneratorDialog(context: context);
    if (!mounted || name == null) return;
    if (editorHadFocus && provider.insertTextToCurrentEditor(name)) return;
    // 没有编辑器焦点时仅复制，明确告知用户内容已进剪贴板
    SnackBarService.show(context, '已复制：$name');
  }

  /// 打开敏感词弹窗
  void _openSensitiveWordCheck() {
    showSensitiveWordCheckDialog(
      context: context,
      provider: context.read<WorkspaceProvider>(),
    );
  }

  /// 打开快捷短语面板
  ///
  /// 选中短语后插入到当前编辑器光标处；没有可插入的编辑器时退化为复制到剪贴板，
  /// 与移动端快捷输入栏的插入行为保持一致。
  Future<void> _openQuickPhrases() async {
    final provider = context.read<WorkspaceProvider>();
    final QuickPhrase? selected = await showDialogBase<QuickPhrase>(
      context: context,
      title: '快捷短语',
      subtitle: '点击短语即可插入正文',
      titleIcon: Icons.quickreply_rounded,
      width: 480,
      height: 520,
      content: const _QuickPhrasePicker(),
    );
    if (!mounted || selected == null) return;
    if (provider.insertTextToRecentInput(selected.content)) return;
    await Clipboard.setData(ClipboardData(text: selected.content));
    ClipboardStateCache.markHasContent();
    if (!mounted) return;
    SnackBarService.show(context, '已复制：${selected.displayText}');
  }

  /// 打开阅读模式
  ///
  /// 从当前标签页对应的章节开始，可跨章连续翻页阅读。
  Future<void> _openReadingMode() async {
    await openReadingModeForChapter(context, context.read<WorkspaceProvider>());
  }

  /// 构建功能按钮卡片
  Widget _buildToolButton(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String description,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        hoverColor: colorScheme.primary.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              // 工具图标
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 22, color: colorScheme.primary),
              ),
              const SizedBox(width: 12),
              // 标题和描述
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: context.titleSmall?.copyWith(fontWeight: FontWeight.w600, color: colorScheme.onSurface),
                    ),
                    const SizedBox(height: 2),
                    Text(description, style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
              // 右侧箭头
              Icon(Icons.chevron_right_rounded, size: 20, color: colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// 快捷短语选择器
///
/// 列出全部快捷短语，点击返回所选短语由调用方插入正文；
/// 底部提供「管理短语」入口，管理弹窗关闭后重新读取最新列表。
class _QuickPhrasePicker extends StatefulWidget {
  const _QuickPhrasePicker();

  @override
  State<_QuickPhrasePicker> createState() => _QuickPhrasePickerState();
}

class _QuickPhrasePickerState extends State<_QuickPhrasePicker> {
  /// 当前短语列表（与管理弹窗保存后的结果保持同步）
  late List<QuickPhrase> _phrases;

  @override
  void initState() {
    super.initState();
    _phrases = List<QuickPhrase>.of(SettingsService.instance.quickPhrases);
  }

  /// 打开管理弹窗，关闭后刷新列表
  Future<void> _openManager() async {
    await showQuickPhraseManagerDialog(context: context);
    if (!mounted) return;
    setState(() => _phrases = List<QuickPhrase>.of(SettingsService.instance.quickPhrases));
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Expanded(
          child: _phrases.isEmpty
              ? Center(
                  child: Text(
                    '还没有快捷短语，点击下方「管理短语」添加',
                    style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _phrases.length,
                  itemBuilder: (BuildContext context, int index) {
                    final QuickPhrase phrase = _phrases[index];
                    return InkWell(
                      onTap: () => Navigator.of(context).pop(phrase),
                      hoverColor: colorScheme.primary.withValues(alpha: 0.08),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    phrase.displayText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    phrase.content,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.add_rounded, size: 18, color: colorScheme.primary),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        Divider(height: 1, color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
        TextButton.icon(
          onPressed: _openManager,
          icon: const Icon(Icons.edit_note_rounded, size: 18),
          label: const Text('管理短语'),
        ),
      ],
    );
  }
}
