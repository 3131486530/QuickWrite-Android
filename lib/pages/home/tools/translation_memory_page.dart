import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_write/core/providers/riverpod/home_state_controller.dart';
import 'package:quick_write/core/providers/riverpod/translation_memory_controller.dart';
import 'package:quick_write/core/utils/typography_extension.dart';

/// 本地检索翻译库页（工具页入口）
///
/// 展示库里都有哪些作品、一共多少句对、检索命中率是多少，
/// 并支持导入新的库文件。日文自动翻译默认走这里，库中没有的句子才退回离线词典。
class TranslationMemoryPage extends ConsumerStatefulWidget {
  const TranslationMemoryPage({super.key});

  @override
  ConsumerState<TranslationMemoryPage> createState() => _TranslationMemoryPageState();
}

class _TranslationMemoryPageState extends ConsumerState<TranslationMemoryPage> {
  /// 翻译库控制器（方法调用走这里，避免每次构建重复取 notifier）
  TranslationMemoryController? _controller;

  /// 翻译库控制器
  TranslationMemoryController get _memory {
    final TranslationMemoryController controller =
        _controller ?? ref.read(translationMemoryProvider.notifier);
    _controller ??= controller;
    return controller;
  }

  /// 翻译库状态快照（构建期订阅）
  TranslationMemoryState get _memoryState =>
      ref.watch(translationMemoryProvider);
  final TextEditingController _probeController = TextEditingController();

  String? _probeResult;
  bool _probeHit = false;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _memory.ensureLoaded();
  }

  @override
  void dispose() {
    _memory.persistStats();
    _probeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    ref.watch(translationMemoryProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: <Widget>[
        _buildHeader(context, colorScheme),
        const SizedBox(height: 16),
        _buildSwitchCard(context, colorScheme),
        const SizedBox(height: 12),
        _buildStatsCard(context, colorScheme),
        const SizedBox(height: 12),
        _buildActions(context, colorScheme),
        const SizedBox(height: 20),
        _buildBookSection(context, colorScheme),
        const SizedBox(height: 20),
        _buildProbeCard(context, colorScheme),
      ],
    );
  }

  // ---------------------------------------------------------
  // 页面构件
  // ---------------------------------------------------------

  Widget _buildHeader(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              tooltip: '返回',
              onPressed: () =>
                  ref.read(homeStateProvider.notifier).backToRootPage(),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            const SizedBox(width: 4),
            Text(
              '本地检索翻译库',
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
            '读过的作品会整本存成日文句对库，日文翻译先在这里检索已译好的句子，不联网、不需要算力',
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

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
        value: _memoryState.enabled,
        onChanged: (bool value) => _memory.setEnabled(value),
        title: Text(
          '日文翻译走本地检索库',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '打开后，カクヨム 的日文先在句对库里检索已译好的译文；库中没有的句子才退回离线词典逐词替换',
          style: context.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
            height: 1.4,
          ),
        ),
        isThreeLine: true,
      ),
    );
  }

  Widget _buildStatsCard(BuildContext context, ColorScheme colorScheme) {
    final double usedMb = _memoryState.totalBytes / (1024 * 1024);
    final String hitRate = _memoryState.requestCount == 0
        ? '—'
        : '${(_memoryState.hitRate * 100).toStringAsFixed(1)}%';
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
                Icons.library_books_rounded,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                '${_memoryState.books.length} 本作品 · ${_memoryState.entryCount} 句对 · '
                '${usedMb.toStringAsFixed(2)} MB',
                style: context.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _memoryState.isLoading
                ? '正在读取库文件…'
                : '累计检索 ${_memoryState.requestCount} 次 · 命中 ${_memoryState.hitCount} 次 · '
                    '命中率 $hitRate',
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (_memoryState.isEmpty && !_memoryState.isLoading) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '库里还没有句对，日文翻译目前全部由离线词典逐词替换',
              style: context.bodySmall?.copyWith(color: colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActions(BuildContext context, ColorScheme colorScheme) {
    return Row(
      children: <Widget>[
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _importing ? null : _pickLibraryFile,
            icon: const Icon(Icons.file_open_rounded, size: 18),
            label: Text(_importing ? '导入中…' : '导入库文件（可多选）'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _memoryState.requestCount == 0
                ? null
                : () => _memory.resetStats(),
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('重置命中统计'),
          ),
        ),
      ],
    );
  }

  Widget _buildBookSection(BuildContext context, ColorScheme colorScheme) {
    final List<TmBook> books = _memoryState.books;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '库中作品',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        if (books.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '暂无作品',
              style: context.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final TmBook book in books) ...<Widget>[
            _buildBookTile(context, colorScheme, book),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildBookTile(
    BuildContext context,
    ColorScheme colorScheme,
    TmBook book,
  ) {
    final double sizeMb = book.bytes / (1024 * 1024);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  book.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${book.entryCount} 句对 · ${sizeMb.toStringAsFixed(2)} MB'
                  '${book.external ? ' · 导入' : ' · 内置'}',
                  style: context.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (book.external)
            IconButton(
              tooltip: '删除这本库',
              onPressed: () => _confirmRemove(context, book),
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: colorScheme.error,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildProbeCard(BuildContext context, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '试一句',
            style: context.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _probeController,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              isDense: true,
              hintText: '粘贴一句日文，看看库里有没有',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              onPressed: _probe,
              child: const Text('检索'),
            ),
          ),
          if (_probeResult != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _probeResult!,
              style: context.bodyMedium?.copyWith(
                color: _probeHit ? colorScheme.onSurface : colorScheme.error,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------
  // 交互
  // ---------------------------------------------------------

  void _probe() {
    final String text = _probeController.text.trim();
    if (text.isEmpty) return;
    final TmHit? hit = _memory.lookupSentence(text);
    final String detail;
    if (hit == null) {
      detail = '库里没有相似句，这句会交给离线词典逐词替换';
    } else if (hit.exact) {
      detail = '${hit.zh}\n（精确命中）';
    } else {
      final String percent = (hit.score * 100).toStringAsFixed(1);
      detail = '${hit.zh}\n（相似度 $percent%）';
    }
    setState(() {
      _probeHit = hit != null;
      _probeResult = detail;
    });
  }

  /// 选择并批量导入库文件
  ///
  /// 一次可以选多本，导入器自己会跳过已经导入过的库、并对重复句去重。
  Future<void> _pickLibraryFile() async {
    setState(() => _importing = true);
    try {
      final List<PlatformFile> picked =
          await FilePicker.pickFiles(type: FileType.any);
      final List<String> paths = <String>[];
      for (final PlatformFile file in picked) {
        final String? path = file.path;
        if (path != null && path.isNotEmpty) paths.add(path);
      }
      if (paths.isEmpty) return;
      final TmImportOutcome outcome = await _memory.importFiles(paths);
      if (!mounted) return;
      _showMessage(outcome.summary);
    } catch (error) {
      if (mounted) _showMessage('导入失败：$error');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _confirmRemove(BuildContext context, TmBook book) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('删除这本库'),
        content: Text(
          '将删除《${book.title}》的 ${book.entryCount} 条句对，删除后这些句子改由离线词典翻译。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _memory.removeBook(book.id);
    if (mounted) _showMessage('已删除');
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}