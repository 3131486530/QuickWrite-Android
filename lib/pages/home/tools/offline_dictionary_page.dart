import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_write/core/providers/riverpod/home_state_controller.dart';
import 'package:quick_write/core/providers/riverpod/offline_dictionary_controller.dart';
import 'package:quick_write/core/services/dictionary/offline_dictionary.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/home/tools/offline_dictionary_editor_page.dart';

/// 离线词典页（工具页入口进入）
///
/// 词典本体只是一份本地词表，不联网、不占内存大对象：
/// 打开开关后，カクヨム 的日文正文在进入阅读模式前按词表替换为中文，
/// 词表本身可在编辑页里整批改写，格式为每行「日文 分隔符 中文」。
class OfflineDictionaryPage extends ConsumerStatefulWidget {
  const OfflineDictionaryPage({super.key});

  @override
  ConsumerState<OfflineDictionaryPage> createState() => _OfflineDictionaryPageState();
}

class _OfflineDictionaryPageState extends ConsumerState<OfflineDictionaryPage> {
  /// 词典的写入口与状态订阅都走 Riverpod 控制器
  OfflineDictionaryController get _dictionary =>
      ref.read(offlineDictionaryProvider.notifier);

  /// 当前词典状态快照
  OfflineDictionaryState get _dictState => ref.read(offlineDictionaryProvider);

  final TextEditingController _sampleController = TextEditingController(
    text: '彼女は魔法の剣を持って、すぐに勇者の元へ向かった。',
  );

  @override
  void initState() {
    super.initState();
    _dictionary.ensureLoaded();
  }

  @override
  void dispose() {
    _sampleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    // 订阅词典状态：加载完成、开关切换、词表保存都会重建本页
    ref.watch(offlineDictionaryProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: <Widget>[
        _buildHeader(context, colorScheme),
        const SizedBox(height: 12),
        _buildSwitchCard(context, colorScheme),
        const SizedBox(height: 12),
        _buildStatsCard(context, colorScheme),
        const SizedBox(height: 12),
        _buildActions(context, colorScheme),
        const SizedBox(height: 20),
        _buildSamplePreview(context, colorScheme),
      ],
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              tooltip: '返回',
              onPressed: () =>
                  ref.read(homeStateProvider.notifier).backToRootPage(),
            ),
            const SizedBox(width: 4),
            Text(
              '离线词典',
              style: context.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Text(
            '本地词表把 カクヨム 的日文正文替换为中文，不联网、可自行改写',
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  /// 译文总开关
  Widget _buildSwitchCard(BuildContext context, ColorScheme colorScheme) {
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        value: _dictState.enabled,
        onChanged: (bool value) => _dictionary.setEnabled(value),
        title: Text(
          '阅读时翻译为中文',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '打开后，カクヨム 章节进入阅读模式前按词表替换日文；关闭则显示原文',
          style: context.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
            height: 1.4,
          ),
        ),
        isThreeLine: true,
      ),
    );
  }

  /// 词表规模与格式问题提示
  Widget _buildStatsCard(BuildContext context, ColorScheme colorScheme) {
    final bool hasInvalid = _dictState.invalidLineCount > 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.menu_book_rounded,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                '词表 ${_dictState.entryCount} 条',
                style: context.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            hasInvalid
                ? '其中 ${_dictState.invalidLineCount} 行格式无效（缺少分隔符），已跳过；'
                      '${_dictState.duplicateCount} 条重复原文以后出现者为准'
                : '格式正常${_dictState.duplicateCount > 0 ? '，${_dictState.duplicateCount} 条重复原文以后出现者为准' : ''}',
            style: context.bodySmall?.copyWith(
              color: hasInvalid
                  ? colorScheme.error
                  : colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  /// 编辑、恢复示例、清空
  Widget _buildActions(BuildContext context, ColorScheme colorScheme) {
    return Column(
      children: <Widget>[
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _openEditor,
            icon: const Icon(Icons.edit_note_rounded),
            label: const Text('编辑词典'),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _restoreSeed,
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('恢复示例'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _dictState.isEmpty ? null : _clearAll,
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('清空'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 输入日文即时查看词表效果，开关关闭时也可预览
  Widget _buildSamplePreview(BuildContext context, ColorScheme colorScheme) {
    final String source = _sampleController.text;
    final String translated = _dictionary.applyDictionary(source);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '效果预览',
          style: context.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _sampleController,
          maxLines: 3,
          minLines: 1,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            isDense: true,
            hintText: '输入一段日文试试词典效果',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: colorScheme.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            translated.isEmpty ? '（暂无内容）' : translated,
            style: context.bodyMedium?.copyWith(height: 1.6),
          ),
        ),
      ],
    );
  }

  /// 打开编辑器；保存成功后词表由服务通知刷新
  Future<void> _openEditor() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (BuildContext context) => const OfflineDictionaryEditorPage(),
      ),
    );
  }

  /// 用示例词表覆盖当前词表
  Future<void> _restoreSeed() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('恢复示例词表？'),
          content: const Text('当前词表会被示例词表覆盖，已保存的条目无法找回。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('覆盖'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;
    final DictionaryParseResult result = await _dictionary.restoreSeed();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已恢复示例词表，共 ${result.entryCount} 条')));
  }

  /// 清空全部条目
  Future<void> _clearAll() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('清空词表？'),
          content: const Text('清空后译文不再替换任何日文，已保存的条目无法找回。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('清空'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;
    await _dictionary.clearEntries();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('词表已清空')));
  }
}
