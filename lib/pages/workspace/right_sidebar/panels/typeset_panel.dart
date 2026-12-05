import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/services/font_service.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/dialogs/color_picker_dialog.dart';
import 'package:quick_write/shared/widgets/segmented_control.dart';
import '../widgets/right_sidebar_widgets.dart';
import '../widgets/custom_highlight_dialog.dart';
import '../../toolbar/widgets/paragraph_format_card.dart';

/// 排版设置面板
/// 
/// 包含文字排版相关的设置项：字间距、行间距、首行缩进、自动空行、行间线条等
class TypesetPanel extends StatefulWidget {
  const TypesetPanel({super.key});

  @override
  State<TypesetPanel> createState() => _TypesetPanelState();
}

class _TypesetPanelState extends State<TypesetPanel> {
  /// 字体选择中「系统默认」选项的取值，用于与真实字体名区分
  static const String _systemFontValue = '__system_font__';

  @override
  void initState() {
    super.initState();
    // 监听设置变化
    SettingsService.instance.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    // 取消监听设置变化
    SettingsService.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  /// 处理设置变化
  void _onSettingsChanged() {
    // 检查组件是否仍然挂载，防止在组件销毁后调用setState()
    if (mounted) {
      setState(() {
        // 重新构建以应用新的设置
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsService = SettingsService.instance;
    final colorScheme = Theme.of(context).colorScheme;
    
    // 从 SettingsService 读取当前设置值
    final letterSpacing = settingsService.letterSpacing;
    final lineHeight = settingsService.lineHeight;
    final isFirstLineIndentEnabled = settingsService.isFirstLineIndentEnabled;
    final isFullWidthSpaceIndentEnabled = settingsService.isFullWidthSpaceIndentEnabled;
    final autoLineBreak = settingsService.autoLineBreak;
    final showLineSeparator = settingsService.showLineSeparator;
    final lineSeparatorStyle = settingsService.lineSeparatorStyle;
    final lineSeparatorOpacity = settingsService.lineSeparatorOpacity;
    final dialogueHighlightEnabled = settingsService.dialogueHighlightEnabled;
    final highlightBoldEnabled = settingsService.highlightBoldEnabled;
    final sentenceLeadEmphasisEnabled = settingsService.sentenceLeadEmphasisEnabled;
    
    // 使用 Column 布局，确保内容区域自适应填充剩余空间
    return Container(
      color: colorScheme.surface.withValues(alpha: 0.3),
      child: Column(
        children: [
          // 内容区域使用 Expanded + SingleChildScrollView 防止溢出
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 标题格式设置区块（章节标题与大纲标题的字体、字号、对齐与颜色）
                  _buildTitleFormatSection(context),
                  
                  const SizedBox(height: 20),
                  
                  // 文字间距设置区块
                  _buildTextSpacingSection(context, letterSpacing, lineHeight),
                  
                  const SizedBox(height: 20),
                  
                  // 段落格式设置区块
                  _buildParagraphFormatSection(
                    context,
                    isFirstLineIndentEnabled,
                    isFullWidthSpaceIndentEnabled,
                    autoLineBreak,
                    sentenceLeadEmphasisEnabled,
                  ),
                  
                  const SizedBox(height: 20),
                  

                  // 显示效果设置区块
                  _buildDisplayEffectSection(context, showLineSeparator, lineSeparatorStyle, lineSeparatorOpacity),
                  
                  const SizedBox(height: 20),
                  
                  // 对话高亮设置区块
                  _buildDialogueHighlightSection(
                    context,
                    dialogueHighlightEnabled,
                    highlightBoldEnabled,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 构建文字间距设置区块
  Widget _buildTextSpacingSection(BuildContext context, double letterSpacing, double lineHeight) {
    return SettingsSection(
      title: '文字间距',
      icon: Icons.text_fields_outlined,
      children: [
        SliderSettingItem(
          icon: MaterialIcons.format_letter_spacing_2,
          label: '字间距',
          value: letterSpacing,
          min: -2,
          max: 10,
          divisions: 120,
          unit: 'px',
          onChanged: (value) {
            SettingsService.instance.updateLetterSpacing(value, debounce: true);
            setState(() {});
          },
        ),
        const SettingDivider(),
        SliderSettingItem(
          icon: Icons.format_line_spacing_rounded,
          label: '行间距',
          value: lineHeight,
          min: 1.0,
          max: 3.0,
          divisions: 20,
          unit: '倍',
          onChanged: (value) {
            SettingsService.instance.updateLineHeight(value, debounce: true);
            setState(() {});
          },
        ),
      ],
    );
  }

  /// 构建段落格式设置区块
  Widget _buildParagraphFormatSection(
    BuildContext context,
    bool isFirstLineIndentEnabled,
    bool isFullWidthSpaceIndentEnabled,
    bool autoLineBreak,
    bool sentenceLeadEmphasisEnabled,
  ) {
    return SettingsSection(
      title: '段落格式',
      icon: Icons.format_align_left_outlined,
      children: [
        SwitchSettingItem(
          icon: Icons.format_indent_increase_rounded,
          label: '首行缩进',
          value: isFirstLineIndentEnabled,
          onChanged: (value) {
            SettingsService.instance.updateIsFirstLineIndentEnabled(value);
            setState(() {});
          },
        ),

        const SettingDivider(),
        SwitchSettingItem(
          icon: Icons.space_bar_rounded,
          label: '使用空格缩进',
          // 首行缩进关闭时，缩进方式无意义，禁用该项
          enabled: isFirstLineIndentEnabled,
          value: isFullWidthSpaceIndentEnabled,
          onChanged: (value) {
            SettingsService.instance.updateIsFullWidthSpaceIndentEnabled(value);
            setState(() {});
          },
        ),

        const SettingDivider(),
        SwitchSettingItem(
          icon: MaterialIcons.format_text_wrap,
          label: '自动空行',
          value: autoLineBreak,
          onChanged: (value) {
            SettingsService.instance.updateAutoLineBreak(value);
            setState(() {});
          },
        ),

        const SettingDivider(),
        // 与手机端格式卡片保持同一开关，桌面端正文/阅读模式的句首强调同样受此控制
        SwitchSettingItem(
          icon: Icons.text_format_rounded,
          label: '句子首字加粗放大',
          value: sentenceLeadEmphasisEnabled,
          onChanged: (value) async {
            await SettingsService.instance.updateSentenceLeadEmphasisEnabled(value);
            if (mounted) setState(() {});
          },
        ),

        const SettingDivider(),
        // 桌面端原先只能按设置一键整理，这里补齐手机端的规则配置入口
        InkWellSettingItem(
          icon: Icons.format_align_left_rounded,
          label: '段落整理规则',
          trailing: const Icon(Icons.chevron_right_rounded, size: 18),
          onTap: () => showParagraphFormatCard(
            context,
            context.read<WorkspaceProvider>(),
          ),
        ),
      ],
    );
  }

  /// 构建显示效果设置区块
  Widget _buildDisplayEffectSection(BuildContext context, bool showLineSeparator, String lineSeparatorStyle, double lineSeparatorOpacity) {
    return SettingsSection(
      title: '显示效果',
      icon: Icons.visibility_outlined,
      children: [
        SwitchSettingItem(
          icon: Icons.density_small,
          label: '行间线条',
          value: showLineSeparator,
          onChanged: (value) {
            SettingsService.instance.updateShowLineSeparator(value);
            setState(() {});
          },
        ),
        // 仅在行间线开启时显示样式和不透明度选项
        if (showLineSeparator) ...[
          const SettingDivider(),
          _buildLineSeparatorStyleItem(context, lineSeparatorStyle),
          const SettingDivider(),
          SliderSettingItem(
            icon: Icons.opacity_outlined,
            label: '不透明度',
            value: lineSeparatorOpacity,
            min: 0.0,
            max: 1.0,
            divisions: 100,
            unit: '',
            onChanged: (value) {
              SettingsService.instance.updateLineSeparatorOpacity(value, debounce: true);
              setState(() {});
            },
          ),
        ],
      ],
    );
  }

  /// 构建行间线样式选择控件（实线 / 虚线）
  Widget _buildLineSeparatorStyleItem(BuildContext context, String currentStyle) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 第一行：标签
          Row(
            children: [
              Icon(Icons.horizontal_rule, size: 18, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Text(
                '线条样式',
                style: context.titleSmall?.copyWith(color: colorScheme.onSurface),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 第二行：分段选择器
          SegmentedControl(
            labels: const ['虚线', '实线'],
            selectedIndex: currentStyle == 'solid' ? 1 : 0,
            onChanged: (index) {
              SettingsService.instance.updateLineSeparatorStyle(index == 0 ? 'dashed' : 'solid');
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  /// 构建对话高亮设置区块
  Widget _buildDialogueHighlightSection(
    BuildContext context,
    bool dialogueHighlightEnabled,
    bool highlightBoldEnabled,
  ) {
    return SettingsSection(
      title: '高亮设置',
      icon: Icons.chat_bubble_outline_rounded,
      children: [
        SwitchSettingItem(
          icon: Icons.format_quote_rounded,
          label: '对话高亮',
          value: dialogueHighlightEnabled,
          onChanged: (value) {
            SettingsService.instance.updateDialogueHighlightEnabled(value);
            setState(() {});
          },
        ),
        const SettingDivider(),
        SwitchSettingItem(
          icon: Icons.format_bold_rounded,
          label: '高亮加粗',
          value: highlightBoldEnabled,
          onChanged: (value) {
            SettingsService.instance.updateHighlightBoldEnabled(value);
            setState(() {});
          },
        ),
        // 仅在对话高亮开启时显示颜色选项
        if (dialogueHighlightEnabled) 
          _buildDialogueHighlightColorItem(context),
        const SizedBox(height: 4),
        const SettingDivider(),
        // 自定义高亮入口（点击打开设置对话框）
        _buildCustomHighlightEntry(context),
      ],
    );
  }

  /// 构建对话高亮颜色选择项
  Widget _buildDialogueHighlightColorItem(BuildContext context) {
    return SettingItem(
      icon: Icons.color_lens_outlined,
      label: '高亮颜色',
      trailing: ColorIndicator(color: ColorUtils.getDialogueHighlightColorForTheme(context)),
      onTap: () => _showDialogueHighlightColorPicker(context),
    );
  }

  /// 显示对话高亮颜色选择器对话框
  void _showDialogueHighlightColorPicker(BuildContext context) {
    ColorPickerDialog.show(
      context: context,
      title: '选择对话高亮颜色',
      initialColorHex: ColorUtils.getDialogueHighlightColorHexForTheme(context),
      onColorSelected: (colorHex) {
        ColorUtils.updateDialogueHighlightColorForTheme(context, colorHex);
        setState(() {});
      },
    );
  }

  /// 构建自定义高亮入口项
  Widget _buildCustomHighlightEntry(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final service = context.read<WorkspaceProvider>().customHighlightService;
    final groupCount = service.groups.length;
    final wordCount = service.wordCount;

    return InkWellSettingItem(
      icon: MaterialIcons.format_ink_highlighter,
      label: '自定义高亮',
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 分组与词条数量提示（无分组时不显示）
          if (groupCount > 0)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                wordCount > 0 ? '$groupCount 组 · $wordCount 条' : '$groupCount 组',
                style: context.bodySmall?.copyWith(
                  color: service.enabled
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Icon(Icons.chevron_right_rounded, size: 18, color: colorScheme.onSurfaceVariant),
        ],
      ),
      onTap: () async {
        await showCustomHighlightDialog(context: context, service: service);
        // 对话框关闭后刷新数量显示
        if (mounted) setState(() {});
      },
    );
  }

  // ================= 标题格式 =================

  /// 构建标题格式设置区块
  ///
  /// 补齐安卓端已有的章节标题与大纲标题样式设置：显示开关、字体、字号、
  /// 对齐方式、颜色，以及章节标题的顶边距。所有取值直接读写 SettingsService，
  /// 修改后立即作用于编辑器渲染。
  Widget _buildTitleFormatSection(BuildContext context) {
    final settings = SettingsService.instance;

    return SettingsSection(
      title: '标题格式',
      icon: Icons.title_rounded,
      children: [
        SwitchSettingItem(
          icon: Icons.text_fields_rounded,
          label: '显示章节标题',
          value: settings.showChapterTitle,
          onChanged: (value) async {
            await settings.updateShowChapterTitle(value);
            if (mounted) setState(() {});
          },
        ),
        if (settings.showChapterTitle) ...[
          const SettingDivider(),
          _buildFontSettingItem(
            context,
            label: '章节标题字体',
            currentFontFamily: settings.chapterTitleFontFamily,
            isOutlineTitle: false,
          ),
          const SettingDivider(),
          SliderSettingItem(
            icon: Icons.format_size_rounded,
            label: '章节标题字号',
            value: settings.chapterTitleFontSize,
            min: 12,
            max: 48,
            divisions: 36,
            unit: 'px',
            onChanged: (value) {
              settings.updateChapterTitleFontSize(value, debounce: true);
              setState(() {});
            },
          ),
          const SettingDivider(),
          _buildAlignmentSettingItem(
            context,
            label: '章节标题对齐',
            leftAligned: settings.isChapterTitleLeftAligned,
            isOutlineTitle: false,
          ),
          const SettingDivider(),
          SettingItem(
            icon: Icons.color_lens_outlined,
            label: '章节标题颜色',
            trailing: ColorIndicator(color: ColorUtils.getChapterTitleColorForTheme(context)),
            onTap: () => _showChapterTitleColorPicker(context),
          ),
          const SettingDivider(),
          SliderSettingItem(
            icon: Icons.vertical_align_top_rounded,
            label: '章节标题顶边距',
            value: settings.chapterTitleTopMargin,
            min: 0,
            max: 120,
            divisions: 120,
            unit: 'px',
            onChanged: (value) {
              settings.updateChapterTitleTopMargin(value, debounce: true);
              setState(() {});
            },
          ),
        ],
        const SizedBox(height: 4),
        const SettingDivider(),
        SwitchSettingItem(
          icon: Icons.list_alt_rounded,
          label: '显示大纲标题',
          value: settings.outlineShowTitle,
          onChanged: (value) async {
            await settings.updateOutlineShowTitle(value);
            if (mounted) setState(() {});
          },
        ),
        if (settings.outlineShowTitle) ...[
          const SettingDivider(),
          _buildFontSettingItem(
            context,
            label: '大纲标题字体',
            currentFontFamily: settings.outlineTitleFontFamily,
            isOutlineTitle: true,
          ),
          const SettingDivider(),
          SliderSettingItem(
            icon: Icons.format_size_rounded,
            label: '大纲标题字号',
            value: settings.outlineTitleFontSize,
            min: 12,
            max: 48,
            divisions: 36,
            unit: 'px',
            onChanged: (value) {
              settings.updateOutlineTitleFontSize(value);
              setState(() {});
            },
          ),
          const SettingDivider(),
          _buildAlignmentSettingItem(
            context,
            label: '大纲标题对齐',
            leftAligned: settings.isOutlineTitleLeftAligned,
            isOutlineTitle: true,
          ),
          const SettingDivider(),
          SettingItem(
            icon: Icons.color_lens_outlined,
            label: '大纲标题颜色',
            trailing: ColorIndicator(color: ColorUtils.getOutlineTitleColorForTheme(context, Theme.of(context).colorScheme.onSurface)),
            onTap: () => _showOutlineTitleColorPicker(context),
          ),
        ],
      ],
    );
  }

  /// 构建字体设置项
  ///
  /// [currentFontFamily] 为空表示跟随系统默认字体；已导入字体按显示名展示。
  Widget _buildFontSettingItem(
    BuildContext context, {
    required String label,
    required String? currentFontFamily,
    required bool isOutlineTitle,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    String display = '系统默认';
    if (currentFontFamily != null && currentFontFamily.isNotEmpty) {
      display = currentFontFamily;
      for (final font in FontService().userFonts) {
        if (font.fontFamily == currentFontFamily) {
          display = font.displayName;
          break;
        }
      }
    }

    return SettingItem(
      icon: Icons.font_download_rounded,
      label: label,
      trailing: Text(
        display,
        style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
      ),
      onTap: () => _showFontPicker(
        context,
        title: label,
        currentFontFamily: currentFontFamily,
        isOutlineTitle: isOutlineTitle,
      ),
    );
  }

  /// 弹出字体选择对话框
  ///
  /// 列表首项为「系统默认」，其余为已导入字体；选择后写回对应标题字体设置。
  Future<void> _showFontPicker(
    BuildContext context, {
    required String title,
    required String? currentFontFamily,
    required bool isOutlineTitle,
  }) async {
    final colorScheme = Theme.of(context).colorScheme;
    final fonts = FontService().userFonts;
    final String currentValue =
        (currentFontFamily == null || currentFontFamily.isEmpty) ? _systemFontValue : currentFontFamily;

    final String? picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return SimpleDialog(
          title: Text(title),
          children: [
            _buildFontOption(dialogContext, '系统默认', _systemFontValue, currentValue, colorScheme),
            for (final font in fonts)
              _buildFontOption(
                dialogContext,
                font.displayName,
                font.fontFamily,
                currentValue,
                colorScheme,
              ),
          ],
        );
      },
    );

    if (picked == null) return;
    final settings = SettingsService.instance;
    if (isOutlineTitle) {
      await settings.updateOutlineTitleFontFamily(picked == _systemFontValue ? null : picked);
    } else {
      await settings.updateChapterTitleFontFamily(picked == _systemFontValue ? null : picked);
    }
    if (mounted) setState(() {});
  }

  /// 构建字体选择对话框中的单个选项
  Widget _buildFontOption(
    BuildContext dialogContext,
    String displayText,
    String value,
    String currentValue,
    ColorScheme colorScheme,
  ) {
    final bool selected = value == currentValue;
    return SimpleDialogOption(
      onPressed: () => Navigator.of(dialogContext).pop(value),
      child: Row(
        children: [
          Expanded(
            child: Text(
              displayText,
              style: dialogContext.bodyMedium?.copyWith(
                color: selected ? colorScheme.primary : colorScheme.onSurface,
                fontFamily: value == _systemFontValue ? null : value,
              ),
            ),
          ),
          if (selected) Icon(Icons.check_rounded, size: 18, color: colorScheme.primary),
        ],
      ),
    );
  }

  /// 构建标题对齐设置项（居中 / 向左）
  Widget _buildAlignmentSettingItem(
    BuildContext context, {
    required String label,
    required bool leftAligned,
    required bool isOutlineTitle,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.format_align_left_rounded, size: 18, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Text(label, style: context.titleSmall?.copyWith(color: colorScheme.onSurface)),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedControl(
            labels: const ['居中', '向左'],
            selectedIndex: leftAligned ? 1 : 0,
            onChanged: (index) {
              final bool toLeft = index == 1;
              if (isOutlineTitle) {
                SettingsService.instance.updateOutlineTitleAlignment(toLeft);
              } else {
                SettingsService.instance.updateChapterTitleAlignment(toLeft);
              }
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  /// 选择章节标题颜色
  void _showChapterTitleColorPicker(BuildContext context) {
    ColorPickerDialog.show(
      context: context,
      title: '选择章节标题颜色',
      initialColorHex: ColorUtils.getChapterTitleColorHexForTheme(context),
      onColorSelected: (colorHex) {
        ColorUtils.updateChapterTitleColorForTheme(context, colorHex);
        setState(() {});
      },
    );
  }

  /// 选择大纲标题颜色
  void _showOutlineTitleColorPicker(BuildContext context) {
    ColorPickerDialog.show(
      context: context,
      title: '选择大纲标题颜色',
      initialColorHex: ColorUtils.getOutlineTitleColorHexForTheme(context),
      onColorSelected: (colorHex) {
        ColorUtils.updateOutlineTitleColorForTheme(context, colorHex);
        setState(() {});
      },
    );
  }

}
