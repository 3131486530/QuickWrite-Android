import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/code_line_selection_utils.dart';
import 'package:quick_write/core/utils/paragraph_formatter.dart';
import 'package:quick_write/pages/workspace/editor/novel_editor.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 段落整理的执行结果
enum ParagraphFormatResult {
  /// 已按规则改写正文
  applied,

  /// 正文为空
  empty,

  /// 正文已符合规则，无需改写
  unchanged,

  /// 当前标签页没有正文（如设定项）
  unsupported,
}

/// 依据整理设置改写当前标签页正文
///
/// 仅对拥有文本控制器的标签页（章节、设定项正文）生效，改写过程不产生编辑事件，
/// 完成后标记已修改并触发自动保存。
ParagraphFormatResult applyParagraphFormat(WorkspaceProvider provider) {
  final tab = provider.currentTab;
  if (tab == null || tab.textController == null) {
    return ParagraphFormatResult.unsupported;
  }

  final controller = tab.textController!;
  final String currentText = controller.text;
  if (currentText.isEmpty) {
    return ParagraphFormatResult.empty;
  }

  final String formattedText = ParagraphFormatter.formatText(currentText);
  if (formattedText == currentText) {
    return ParagraphFormatResult.unchanged;
  }

  // 程序化改写全文，不产生编辑事件
  tab.resetWordCountBaseline();
  NovelEditorState.runSilently(() {
    controller.text = formattedText;
    controller.selection = CodeLineSelectionUtils.collapsedSelection(
      formattedText,
      0,
    );
  });

  // 标记为已修改并更新字数统计
  if (!tab.isModified) {
    tab.isModified = true;
    provider.notifyTabModified(tab.id);
  }
  tab.updateWordCount();
  provider.notifyWordCountUpdated();

  // 触发自动保存
  provider.triggerAutoSave();

  return ParagraphFormatResult.applied;
}

/// 弹出段落整理设置卡片
///
/// 卡片以半透明遮罩的浮动卡片承载：点击卡片之外仅关闭，点击「立即整理」后
/// 先关闭卡片再执行整理，并把结果以提示条告知用户
Future<void> showParagraphFormatCard(
  BuildContext context,
  WorkspaceProvider provider,
) async {
  final ParagraphFormatResult? result =
      await showGeneralDialog<ParagraphFormatResult>(
        context: context,
        barrierDismissible: true,
        barrierColor: Colors.black.withValues(alpha: 0.3),
        barrierLabel: '关闭段落整理',
        transitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (_, _, _) =>
            ParagraphFormatCard(onApply: () => applyParagraphFormat(provider)),
      );

  if (result == null || !context.mounted) return;
  SnackBarService.show(context, _resultMessage(result));
}

String _resultMessage(ParagraphFormatResult result) {
  switch (result) {
    case ParagraphFormatResult.applied:
      return '已按规则整理段落';
    case ParagraphFormatResult.unchanged:
      return '当前正文已符合整理规则，无需改动';
    case ParagraphFormatResult.empty:
      return '当前正文为空，无需整理';
    case ParagraphFormatResult.unsupported:
      return '当前标签页没有正文，无法整理';
  }
}

/// 段落整理设置卡片
///
/// 集中配置「段落整理」的断行规则与段落排版，并直接对当前标签页执行整理。
/// 语音码字的内容常堆积成一段，按句末标点断行后即成为正常段落。
class ParagraphFormatCard extends StatelessWidget {
  /// 卡片最大宽度
  static const double maxWidth = 340;

  /// 卡片与屏幕左右边缘的最小留白
  static const double screenMargin = 24;

  /// 点击「立即整理」时执行整理，返回值回传给弹出方用于提示
  final ParagraphFormatResult Function() onApply;

  const ParagraphFormatCard({super.key, required this.onApply});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final settings = SettingsService.instance;
    final cardWidth = math.min(
      maxWidth,
      MediaQuery.sizeOf(context).width - screenMargin * 2,
    );

    return Center(
      child: Material(
        color: colorScheme.surface,
        elevation: 10,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: cardWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.72,
            ),
            child: ListenableBuilder(
              listenable: settings,
              builder: (context, _) {
                return SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildHeader(context, colorScheme),
                        const SizedBox(height: 4),
                        Text(
                          '把语音码字堆在一起的正文按句末标点断开，并统一段落排版',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                        _buildDivider(colorScheme),
                        _buildGroupLabel(context, colorScheme, '断行规则'),
                        const SizedBox(height: 10),
                        _buildSwitchRow(
                          context,
                          icon: Icons.short_text_rounded,
                          label: '句末标点后换行',
                          value: settings.paragraphBreakEnabled,
                          onChanged: (value) =>
                              settings.updateParagraphBreakEnabled(value),
                        ),
                        const SizedBox(height: 8),
                        _buildMarkChips(context, settings),
                        const SizedBox(height: 6),
                        _buildSwitchRow(
                          context,
                          icon: Icons.merge_type_rounded,
                          label: '忽略原有换行，整篇重排',
                          value: settings.paragraphReflowEnabled,
                          onChanged: (value) =>
                              settings.updateParagraphReflowEnabled(value),
                        ),
                        _buildDivider(colorScheme),
                        _buildGroupLabel(context, colorScheme, '段落排版'),
                        const SizedBox(height: 10),
                        _buildSwitchRow(
                          context,
                          icon: Icons.format_indent_increase_rounded,
                          label: '段首缩进两个字符',
                          value:
                              settings.isFirstLineIndentEnabled &&
                              settings.isFullWidthSpaceIndentEnabled,
                          onChanged: (value) => _setCharIndent(settings, value),
                        ),
                        const SizedBox(height: 6),
                        _buildSwitchRow(
                          context,
                          icon: Icons.format_line_spacing_rounded,
                          label: '段落之间空一行',
                          value: settings.autoLineBreak,
                          onChanged: (value) =>
                              settings.updateAutoLineBreak(value),
                        ),
                        _buildDivider(colorScheme),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () =>
                                Navigator.of(context).pop(onApply()),
                            icon: const Icon(
                              Icons.auto_fix_high_rounded,
                              size: 18,
                            ),
                            label: const Text('立即整理当前正文'),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '规则会保存，之后在工具面板再次打开本卡片可直接整理',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.7,
                                ),
                              ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// 关闭缩进时同时关闭排版缩进，避免只留字符缩进
  Future<void> _setCharIndent(SettingsService settings, bool value) async {
    await settings.updateIsFirstLineIndentEnabled(value);
    await settings.updateIsFullWidthSpaceIndentEnabled(value);
  }

  /// 卡片标题栏（标题 + 关闭按钮）
  Widget _buildHeader(BuildContext context, ColorScheme colorScheme) {
    return Row(
      children: [
        Icon(Icons.subject_rounded, size: 18, color: colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '段落整理',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close_rounded, size: 18),
          visualDensity: VisualDensity.compact,
          tooltip: '关闭',
        ),
      ],
    );
  }

  /// 分组标签（主色竖条 + 标题文字）
  Widget _buildGroupLabel(
    BuildContext context,
    ColorScheme colorScheme,
    String text,
  ) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 14,
          decoration: BoxDecoration(
            color: colorScheme.primary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          text,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: colorScheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  /// 分组之间的分隔线
  Widget _buildDivider(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Divider(
        height: 1,
        color: colorScheme.outlineVariant.withValues(alpha: 0.4),
      ),
    );
  }

  /// 开关设置项（图标 + 名称 + 开关）
  Widget _buildSwitchRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ),
        QwSwitch(value: value, onChanged: onChanged),
      ],
    );
  }

  /// 断行标点多选（句号、叹号、问号、省略号、分号）
  Widget _buildMarkChips(BuildContext context, SettingsService settings) {
    final colorScheme = Theme.of(context).colorScheme;
    final bool enabled = settings.paragraphBreakEnabled;
    final List<String> selected = settings.paragraphBreakMarks.runes
        .map((int code) => String.fromCharCode(code))
        .toList();

    return IgnorePointer(
      ignoring: !enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.38,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final String mark in ParagraphFormatter.breakMarkOptions)
              FilterChip(
                label: Text(mark),
                selected: selected.contains(mark),
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
                selectedColor: colorScheme.primaryContainer,
                labelStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: selected.contains(mark)
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
                onSelected: (bool isSelected) =>
                    settings.updateParagraphBreakMarks(
                      _toggleMark(selected, mark, isSelected),
                    ),
              ),
          ],
        ),
      ),
    );
  }

  /// 切换某个断行标点，并按固定顺序回写设置
  ///
  /// 至少保留一个标点，避免全部取消后整篇不参与断句
  String _toggleMark(List<String> selected, String mark, bool isSelected) {
    final List<String> next = List<String>.from(selected);
    if (isSelected) {
      if (!next.contains(mark)) next.add(mark);
    } else {
      next.remove(mark);
      if (next.isEmpty) return mark;
    }

    return ParagraphFormatter.breakMarkOptions.where(next.contains).join();
  }
}
