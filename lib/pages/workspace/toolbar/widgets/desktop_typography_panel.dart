import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/app_settings.dart';
import 'package:quick_write/core/services/font_service.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/shared/dialogs/color_picker_dialog.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 弹出桌面端「字体与颜色」设置面板
///
/// 桌面端工具栏的「更多格式」菜单只覆盖了字号、对齐与颜色，
/// 字体族与大纲编辑器的文字外观缺少可视化入口，这里统一补齐。
/// 仅桌面端入口调用，移动端的格式卡保持原样。
Future<void> showDesktopTypographyPanel(BuildContext context) async {
  await showDialog<void>(
    context: context,
    // 全局无动画：面板直接出现
    animationStyle: AnimationStyle.noAnimation,
    builder: (dialogContext) => const DesktopTypographyPanel(),
  );
}

/// 桌面端「字体与颜色」设置面板
///
/// 分组展示章节标题与大纲编辑器的字体、字号、对齐与颜色设置，
/// 所有取值直接读写 [SettingsService]，面板仅在桌面端弹出。
class DesktopTypographyPanel extends StatefulWidget {
  const DesktopTypographyPanel({super.key});

  @override
  State<DesktopTypographyPanel> createState() => _DesktopTypographyPanelState();
}

class _DesktopTypographyPanelState extends State<DesktopTypographyPanel> {
  /// 下拉框中代表「跟随主题 / 系统默认」的占位值
  static const String _systemFontValue = '__system_font__';

  /// 下拉框中代表「跟随大纲正文」的占位值
  static const String _followFontValue = '__follow_outline__';

  /// 下拉框中代表「选择字体文件」的动作项
  static const String _pickFontValue = '__pick_font_file__';

  /// 字体下拉框重建标记，导入字体文件后自增以刷新下拉项
  int _fontDropdownNonce = 0;

  SettingsService get _settings => SettingsService.instance;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Dialog(
      backgroundColor: colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Icon(Icons.text_fields_rounded,
                      size: 20, color: colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '字体与颜色',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colorScheme.outlineVariant),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: ListenableBuilder(
                  listenable: _settings,
                  builder: (context, _) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildSectionTitle('章节标题'),
                        _buildChapterTitleFontRow(),
                        const SizedBox(height: 8),
                        _buildSectionTitle('大纲编辑器'),
                        _buildOutlineTitleFontRow(),
                        _buildOutlineTitleSizeRow(),
                        _buildOutlineTitleAlignRow(),
                        _buildOutlineTitleColorRow(),
                        const SizedBox(height: 4),
                        _buildOutlineContentFontRow(),
                        _buildOutlineContentSizeRow(),
                        _buildOutlineContentColorRow(),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 章节标题
  // ---------------------------------------------------------------------------

  Widget _buildChapterTitleFontRow() {
    final String current =
        _settings.chapterTitleFontFamily ?? _systemFontValue;
    return _buildRow(
      '标题字体',
      child: _buildFontDropdown(
        tag: 'chapter-title',
        current: current,
        items: _buildFontItems(current),
        onChanged: (value) => _onFontSelected(
          value: value,
          apply: (family) => _settings.updateChapterTitleFontFamily(family),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 大纲编辑器：标题
  // ---------------------------------------------------------------------------

  Widget _buildOutlineTitleFontRow() {
    final String current =
        _settings.outlineTitleFontFamily ?? _followFontValue;
    return _buildRow(
      '大纲标题字体',
      child: _buildFontDropdown(
        tag: 'outline-title',
        current: current,
        items: _buildFontItems(current, followLabel: '跟随大纲正文'),
        onChanged: (value) => _onFontSelected(
          value: value,
          apply: (family) => _settings.updateOutlineTitleFontFamily(family),
        ),
      ),
    );
  }

  Widget _buildOutlineTitleSizeRow() {
    final double current = _settings.outlineTitleFontSize;
    return _buildRow(
      '大纲标题字号',
      child: _buildSizeDropdown(
        tag: 'outline-title-size',
        current: current,
        onChanged: (value) => _settings.updateOutlineTitleFontSize(value),
      ),
    );
  }

  Widget _buildOutlineTitleAlignRow() {
    return _buildRow(
      '大纲标题对齐',
      child: SegmentedButton<bool>(
        segments: const [
          ButtonSegment<bool>(
            value: true,
            icon: Icon(Icons.format_align_left_rounded, size: 16),
            label: Text('向左'),
          ),
          ButtonSegment<bool>(
            value: false,
            icon: Icon(Icons.format_align_center_rounded, size: 16),
            label: Text('居中'),
          ),
        ],
        selected: <bool>{_settings.isOutlineTitleLeftAligned},
        showSelectedIcon: false,
        style: const ButtonStyle(
          visualDensity: VisualDensity(horizontal: -2, vertical: -2),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onSelectionChanged: (selection) {
          _settings.updateOutlineTitleAlignment(selection.first);
        },
      ),
    );
  }

  Widget _buildOutlineTitleColorRow() {
    final String? hex = ColorUtils.getOutlineTitleColorHexForTheme(context);
    final Color current = ColorUtils.getOutlineTitleColorForTheme(
      context,
      Theme.of(context).colorScheme.onSurface,
    );
    return _buildColorRow(
      label: '大纲标题颜色',
      current: current,
      hex: hex,
      onTap: () {
        ColorPickerDialog.show(
          context: context,
          title: '选择大纲标题颜色',
          initialColorHex: hex,
          onColorSelected: (colorHex) =>
              ColorUtils.updateOutlineTitleColorForTheme(context, colorHex),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 大纲编辑器：正文
  // ---------------------------------------------------------------------------

  Widget _buildOutlineContentFontRow() {
    final String current = _settings.outlineFontFamily.isEmpty
        ? _systemFontValue
        : _settings.outlineFontFamily;
    return _buildRow(
      '大纲正文字体',
      child: _buildFontDropdown(
        tag: 'outline-content',
        current: current,
        items: _buildFontItems(current),
        onChanged: (value) => _onFontSelected(
          value: value,
          apply: (family) => _settings.updateOutlineFontFamily(
            family ?? AppSettings.defaults.outlineFontFamily,
          ),
        ),
      ),
    );
  }

  Widget _buildOutlineContentSizeRow() {
    final double current = _settings.outlineFontSize;
    return _buildRow(
      '大纲正文字号',
      child: _buildSizeDropdown(
        tag: 'outline-content-size',
        current: current,
        onChanged: (value) => _settings.updateOutlineFontSize(value),
      ),
    );
  }

  Widget _buildOutlineContentColorRow() {
    final String? hex = ColorUtils.getOutlineContentColorHexForTheme(context);
    final Color current = ColorUtils.getOutlineContentColorForTheme(
      context,
      Theme.of(context).colorScheme.onSurface,
    );
    return _buildColorRow(
      label: '大纲正文颜色',
      current: current,
      hex: hex,
      onTap: () {
        ColorPickerDialog.show(
          context: context,
          title: '选择大纲正文颜色',
          initialColorHex: hex,
          onColorSelected: (colorHex) =>
              ColorUtils.updateOutlineContentColorForTheme(context, colorHex),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 通用组件
  // ---------------------------------------------------------------------------

  /// 分组标题
  Widget _buildSectionTitle(String text) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 6),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  /// 设置行：左侧标签固定宽度，右侧控件自适应
  Widget _buildRow(String label, {required Widget child}) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: child,
            ),
          ),
        ],
      ),
    );
  }

  /// 颜色行：色块 + 当前色值文本，点击打开颜色选择器
  Widget _buildColorRow({
    required String label,
    required Color current,
    required String? hex,
    required VoidCallback onTap,
  }) {
    final ThemeData theme = Theme.of(context);
    return _buildRow(
      label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: current,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                hex == null ? '跟随主题' : hex.toUpperCase(),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(width: 4),
              Icon(Icons.expand_more_rounded,
                  size: 16, color: theme.colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }

  /// 字体下拉框
  Widget _buildFontDropdown({
    required String tag,
    required String current,
    required List<DropdownItem> items,
    required ValueChanged<String> onChanged,
  }) {
    return CustomDropdown(
      key: ValueKey<String>('desktop-font-$tag-$_fontDropdownNonce'),
      width: 220,
      height: 34,
      value: current,
      items: items,
      onChanged: onChanged,
    );
  }

  /// 字号下拉框
  Widget _buildSizeDropdown({
    required String tag,
    required double current,
    required ValueChanged<double> onChanged,
  }) {
    final String currentText = _formatSize(current);
    final List<DropdownItem> items = <DropdownItem>[];
    for (int size = 8; size <= 72; size++) {
      items.add(DropdownItem(displayText: '$size', value: '$size'));
    }
    if (!items.any((item) => item.value == currentText)) {
      items.insert(0, DropdownItem(displayText: currentText, value: currentText));
    }
    return CustomDropdown(
      key: ValueKey<String>('desktop-size-$tag'),
      width: 120,
      height: 34,
      value: currentText,
      items: items,
      onChanged: (value) {
        final double? parsed = double.tryParse(value);
        if (parsed != null) onChanged(parsed);
      },
    );
  }

  /// 字体下拉项：跟随项 + 系统默认 + 用户导入字体 + 导入动作
  List<DropdownItem> _buildFontItems(String current, {String? followLabel}) {
    final List<DropdownItem> items = <DropdownItem>[
      if (followLabel != null)
        DropdownItem(displayText: followLabel, value: _followFontValue),
      const DropdownItem(displayText: '系统默认', value: _systemFontValue),
      ...FontService()
          .userFonts
          .map((font) => DropdownItem(
                displayText: font.displayName,
                value: font.fontFamily,
              )),
      const DropdownItem(displayText: '选择字体文件…', value: _pickFontValue),
    ];
    // 当前字体可能是系统字体或已删除的字体，补一项兜底，避免下拉框断言失败
    if (!items.any((item) => item.value == current)) {
      items.insert(0, DropdownItem(displayText: current, value: current));
    }
    return items;
  }

  /// 处理字体下拉选择：动作项走导入流程，其余交给回调写入设置
  Future<void> _onFontSelected({
    required String value,
    required Future<void> Function(String? family) apply,
  }) async {
    if (value == _pickFontValue) {
      final String? family = await _pickAndImportFont();
      if (family == null) return;
      await apply(family);
      return;
    }
    if (value == _systemFontValue || value == _followFontValue) {
      await apply(null);
      return;
    }
    await apply(value);
  }

  /// 选择并导入字体文件，成功后返回字体族名
  Future<String?> _pickAndImportFont() async {
    try {
      final FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf', 'ttc'],
      );
      final String? path =
          result != null && result.files.isNotEmpty ? result.files.single.path : null;
      if (path == null) return null;
      final info = await FontService().importFontFile(path);
      if (info == null) return null;
      if (!mounted) return null;
      setState(() => _fontDropdownNonce++);
      return info.fontFamily;
    } catch (_) {
      return null;
    }
  }

  /// 字号格式化为整数文本
  String _formatSize(double value) {
    if (value == value.roundToDouble()) return value.round().toString();
    return value.toStringAsFixed(1);
  }
}