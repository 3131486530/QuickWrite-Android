import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:quick_write/core/services/dictionary/offline_dictionary.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:re_editor/re_editor.dart';

/// 离线词典编辑页
///
/// 词典是纯文本词表，条目动辄上千行，普通 TextField 在长文本下会明显卡顿，
/// 因此复用章节编辑器同款的 re_editor 内核：虚拟化渲染 + 代码行模型，
/// 长词表也能顺畅输入、滚动与撤销。
///
/// 保存即写回 [OfflineDictionaryService]，退出未保存会先确认。
class OfflineDictionaryEditorPage extends StatefulWidget {
  const OfflineDictionaryEditorPage({super.key});

  @override
  State<OfflineDictionaryEditorPage> createState() =>
      _OfflineDictionaryEditorPageState();
}

class _OfflineDictionaryEditorPageState
    extends State<OfflineDictionaryEditorPage> {
  late final CodeLineEditingController _controller;
  late DictionaryParseResult _result;
  Timer? _debounce;
  bool _saving = false;

  /// 编辑内容是否与已保存的词表不同
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    final OfflineDictionaryService service = OfflineDictionaryService.instance;
    _controller = CodeLineEditingController.fromText(service.rawText);
    _result = OfflineDictionaryService.parse(service.rawText);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// 输入停顿后再重算条目统计，避免每个按键都全量解析
  void _handleChanged(CodeLineEditingValue value) {
    if (!_dirty) {
      setState(() => _dirty = true);
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) {
        return;
      }
      setState(() {
        _result = OfflineDictionaryService.parse(_controller.text);
      });
    });
  }

  /// 保存词表并退出编辑页
  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final DictionaryParseResult result = await OfflineDictionaryService.instance
        .saveText(_controller.text);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _dirty = false;
      _result = result;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已保存 ${result.entryCount} 条词典条目')));
    Navigator.of(context).pop(true);
  }

  /// 未保存就退出时确认
  Future<void> _confirmLeave() async {
    final bool? discard = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('放弃修改？'),
          content: const Text('词表改动尚未保存，退出后将恢复为上次保存的内容。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('放弃修改'),
            ),
          ],
        );
      },
    );
    if (discard == true && mounted) {
      Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: colorScheme.surface,
        body: SafeArea(
          child: Column(
            children: <Widget>[
              _buildHeader(context, colorScheme),
              _buildStatusBar(context, colorScheme),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: CodeEditor(
                    controller: _controller,
                    wordWrap: true,
                    onChanged: _handleChanged,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 12, 4),
      child: Row(
        children: <Widget>[
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: '返回',
            onPressed: () {
              if (_dirty) {
                _confirmLeave();
              } else {
                Navigator.of(context).pop(false);
              }
            },
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '编辑词典',
                  style: context.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '每行「日文 分隔符 中文」，- 前缀为谓词，~ 表示删掉该词',
                  style: context.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_rounded, size: 18),
            label: const Text('保存'),
          ),
        ],
      ),
    );
  }

  /// 实时提示当前词表状态：可用条目、跳过行、重复行
  Widget _buildStatusBar(BuildContext context, ColorScheme colorScheme) {
    final bool hasInvalid = _result.invalidLines.isNotEmpty;
    final String invalid = hasInvalid
        ? '，第 ${_result.invalidLines.take(5).join('、')}'
              '${_result.invalidLines.length > 5 ? ' 等' : ''} 行缺少分隔符'
        : '';
    final String duplicates = _result.duplicateCount > 0
        ? '，${_result.duplicateCount} 条重复原文以后出现者为准'
        : '';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '${_result.entryCount} 条有效$invalid$duplicates',
        style: context.bodySmall?.copyWith(
          color: hasInvalid ? colorScheme.error : colorScheme.onSurfaceVariant,
          height: 1.4,
        ),
      ),
    );
  }
}
