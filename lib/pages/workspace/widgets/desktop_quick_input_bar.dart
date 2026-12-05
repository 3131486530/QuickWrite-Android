import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/punctuation_symbols.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/constants/quick_input_action.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/no_transition_route.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/pages/workspace/editor/novel_editor.dart';
import 'package:quick_write/pages/workspace/graph/graph_list_page.dart';
import 'package:quick_write/pages/workspace/name_gen/name_generator_dialog.dart';
import 'package:quick_write/pages/workspace/reader/reading_mode_entry.dart';
import 'package:quick_write/pages/workspace/sensitive_word/sensitive_word_check_dialog.dart';
import 'package:quick_write/pages/workspace/toolbar/widgets/paragraph_format_card.dart';
import 'package:quick_write/pages/workspace/widgets/quick_phrase_panel.dart';
import 'package:quick_write/shared/dialogs/export_dialog.dart';
import 'package:quick_write/shared/widgets/qw_snackbar.dart';

/// 桌面端常驻快捷符号条的标尺高度
const double _kQuickInputBarHeight = 34;

/// 符号键的尺寸
const double _kSymbolKeyWidth = 30;
const double _kSymbolKeyHeight = 24;

/// 右侧操作图标的尺寸
const double _kActionButtonSize = 28;
const double _kActionIconSize = 16;

/// 桌面端常驻快捷输入条
///
/// 桌面端没有软键盘，移动端的 [MobileQuickInputBar] 只在键盘弹出时贴边显示，
/// 因此在桌面端正文编辑区底部常驻一条符号栏：左侧为快捷符号（可在
/// 「其他设置 → 快捷输入」里自定义列表与自动替换规则），右侧为至多五个
/// 可配置的快捷动作图标，配置项与移动端共用同一份设置。
///
/// 大纲标签页、只读标签页与无正文编辑器的标签页不显示本组件。
class DesktopQuickInputBar extends StatefulWidget {
  const DesktopQuickInputBar({super.key});

  @override
  State<DesktopQuickInputBar> createState() => _DesktopQuickInputBarState();
}

class _DesktopQuickInputBarState extends State<DesktopQuickInputBar> {
  /// 是否已排过帧后刷新，避免首帧编辑器状态未就绪时整条栏不显示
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

  /// 当前标签页的正文编辑器状态，无正文编辑器时返回 null
  NovelEditorState? _currentEditorState() {
    final tab = context.read<WorkspaceProvider>().currentTab;
    if (tab == null ||
        tab.textController == null ||
        tab.isReadOnly ||
        tab.usesOutlineEditor) {
      return null;
    }
    final state = tab.editorKey.currentState;
    return state is NovelEditorState ? state : null;
  }

  /// 是否显示快捷输入条
  ///
  /// 桌面端常驻显示，不依赖输入焦点；只需开关打开且当前标签页可写。
  bool get _shouldShow {
    if (!PlatformCapabilities.isDesktop) return false;
    if (!SettingsService.instance.quickInputBarEnabled) return false;
    return _currentEditorState() != null;
  }

  /// 在当前光标处插入标点符号
  ///
  /// 开启标点自动补全时，成对符号的起始符号连同结束符号一起插入，
  /// 光标落在两条符号之间。
  void _handleSymbolTap(PunctuationSymbol symbol) {
    final state = _currentEditorState();
    if (state == null) return;
    // 点击本栏会抢走编辑区焦点，插入前先还给编辑器，保证光标位置正确
    if (!state.hasEditorFocus) state.requestEditorFocus();

    if (symbol.isPairStart &&
        SettingsService.instance.punctuationAutoCompleteEnabled) {
      state.insertText(
        symbol.symbol + symbol.closing!,
        caretOffsetInText: symbol.symbol.length,
      );
    } else {
      state.insertText(symbol.symbol);
    }
  }

  /// 右侧操作区实际需要渲染的动作
  List<QuickInputAction> _visibleActions() {
    final settings = SettingsService.instance;
    return <QuickInputAction>[
      settings.quickInputBarLeftAction,
      settings.quickInputBarRightAction,
      settings.quickInputBarThirdAction,
      settings.quickInputBarFourthAction,
      settings.quickInputBarFifthAction,
    ].where((action) => action != QuickInputAction.none).toList(growable: false);
  }

  /// 执行快捷动作
  ///
  /// 「导出本章」等仅在移动端工具卡中实现的动作，桌面端返回 false，
  /// 由调用处跳过渲染，避免出现点了没反应的图标。
  Future<void> _handleAction(QuickInputAction action) async {
    final provider = context.read<WorkspaceProvider>();
    switch (action) {
      case QuickInputAction.quickPhrase:
        await showQuickPhrasePanel(context);
        return;
      case QuickInputAction.settings:
        provider.openRightSidebar(RightSidebarType.other);
        return;
      case QuickInputAction.findReplace:
        provider.toggleFindReplace();
        return;
      case QuickInputAction.fullTextSearch:
        provider.openRightSidebar(RightSidebarType.search);
        return;
      case QuickInputAction.randomName:
        await _handleRandomName(provider);
        return;
      case QuickInputAction.readingMode:
        await openReadingModeForChapter(context, provider);
        return;
      case QuickInputAction.whiteboard:
        Navigator.of(context).push(
          NoTransitionPageRoute<bool>(
            builder: (_) => GraphListPage(bookTitle: provider.bookTitle),
          ),
        );
        return;
      case QuickInputAction.formatParagraph:
        await showParagraphFormatCard(context, provider);
        return;
      case QuickInputAction.instantFormat:
        await runInstantParagraphFormat(context);
        return;
      case QuickInputAction.history:
        provider.openRightSidebar(RightSidebarType.history);
        return;
      case QuickInputAction.writingStats:
        provider.openRightSidebar(RightSidebarType.stats);
        return;
      case QuickInputAction.copyChapter:
        await copyChapterContentToClipboard(context, provider);
        return;
      case QuickInputAction.exportChapter:
        _exportCurrentChapter(context, provider);
        return;
      case QuickInputAction.sensitiveWordCheck:
        await showSensitiveWordCheckDialog(context: context, provider: provider);
        return;
      case QuickInputAction.layout:
        provider.openRightSidebar(RightSidebarType.layout);
        return;
      case QuickInputAction.typeset:
        provider.openRightSidebar(RightSidebarType.typeset);
        return;
      case QuickInputAction.backup:
        provider.openRightSidebar(RightSidebarType.backup);
        return;
      default:
        return;
    }
  }

  /// 随机取名：取了名字直接键入正文，没有编辑器焦点时退化为复制
  Future<void> _handleRandomName(WorkspaceProvider provider) async {
    final String? name = await showNameGeneratorDialog(context: context);
    if (!mounted || name == null || name.isEmpty) return;
    if (provider.insertTextToCurrentEditor(name)) return;
    if (!mounted) return;
    SnackBarService.show(context, '已复制：$name');
  }

  /// 动作在桌面端是否可执行
  static bool _supportsAction(QuickInputAction action) {
    return action != QuickInputAction.keywordToggle &&
        action != QuickInputAction.none;
  }

  /// 导出当前标签页对应的章节
  ///
  /// 标签页不是章节（例如设定项）时给出提示，不弹导出对话框。
  void _exportCurrentChapter(BuildContext context, WorkspaceProvider provider) {
    final tab = provider.currentTab;
    if (tab == null) return;
    ChapterModel? chapter;
    for (final item in provider.chapters) {
      if (item.uuid == tab.id) {
        chapter = item;
        break;
      }
    }
    if (chapter == null) {
      SnackBarService.show(context, '当前标签页不是章节，无法导出');
      return;
    }
    showExportDialog(
      context: context,
      mode: ExportMode.chapter,
      chapters: [chapter],
      bookTitle: provider.bookTitle,
    );
  }

  /// 打开「其他设置」中的快捷输入配置
  void _openQuickInputSettings() {
    context.read<WorkspaceProvider>().openRightSidebar(RightSidebarType.other);
  }

  @override
  Widget build(BuildContext context) {
    // 切换标签页、修改设置后需要重新判断显隐与符号列表
    context.watch<WorkspaceProvider>();
    if (!_shouldShow) {
      // 首帧 editorKey 尚未挂上，等下一帧再试，否则打开章节后整条栏不会出现
      if (PlatformCapabilities.isDesktop &&
          SettingsService.instance.quickInputBarEnabled) {
        _scheduleRefresh();
      }
      return const SizedBox.shrink();
    }

    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<PunctuationSymbol> symbols =
        PunctuationSymbols.displayKeys(SettingsService.instance.quickInputSymbols);
    final List<QuickInputAction> actions =
        _visibleActions().where(_supportsAction).toList(growable: false);

    return Container(
      height: _kQuickInputBarHeight,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: Row(
        children: [
          // 左侧：符号键横向滚动区
          Expanded(
            child: symbols.isEmpty
                ? _buildEmptyHint(colorScheme)
                : ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    itemCount: symbols.length,
                    itemBuilder: (context, index) {
                      final PunctuationSymbol symbol = symbols[index];
                      return _buildSymbolKey(context, colorScheme, symbol);
                    },
                  ),
          ),
          // 右侧：可配置快捷动作
          if (actions.isNotEmpty) ...[
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 6),
              color: colorScheme.outlineVariant,
            ),
            for (final QuickInputAction action in actions)
              _buildActionButton(context, colorScheme, action),
          ],
          const SizedBox(width: 6),
        ],
      ),
    );
  }

  /// 符号为空时提示去配置
  Widget _buildEmptyHint(ColorScheme colorScheme) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: _openQuickInputSettings,
        icon: const Icon(Icons.keyboard_alt_outlined, size: 14),
        label: Text('快捷输入条未配置符号，点击设置', style: Theme.of(context).textTheme.labelSmall),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, _kSymbolKeyHeight),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  /// 单个符号键
  Widget _buildSymbolKey(
    BuildContext context,
    ColorScheme colorScheme,
    PunctuationSymbol symbol,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Tooltip(
        message: symbol.symbol,
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          onTap: () => _handleSymbolTap(symbol),
          borderRadius: BorderRadius.circular(4),
          child: Container(
            width: _kSymbolKeyWidth,
            height: _kSymbolKeyHeight,
            alignment: Alignment.center,
            child: Text(
              symbol.symbol,
              maxLines: 1,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurface,
                    height: 1.1,
                  ),
            ),
          ),
        ),
      ),
    );
  }

  /// 右侧动作图标
  Widget _buildActionButton(
    BuildContext context,
    ColorScheme colorScheme,
    QuickInputAction action,
  ) {
    return Tooltip(
      message: action.label,
      child: InkWell(
        onTap: () => _handleAction(action),
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          width: _kActionButtonSize,
          height: _kActionButtonSize,
          child: Icon(
            action.icon ?? Icons.circle_outlined,
            size: _kActionIconSize,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}