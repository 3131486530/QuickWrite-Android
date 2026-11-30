import 'package:flutter/material.dart';
import 'package:quick_write/core/models/graph/graph_document.dart';
import 'package:quick_write/core/services/graph_service.dart';
import 'package:quick_write/pages/workspace/graph/graph_editor_page.dart';

/// 关系图列表页
///
/// 从侧滑栏「工具」进入：上方按模板新建白板、思维导图、人物关系与地图，
/// 下方列出该书已有的图谱，点击进入画布编辑。
class GraphListPage extends StatefulWidget {
  const GraphListPage({super.key, required this.bookTitle});

  /// 当前书籍标题（图谱存放在该书目录下的 graphs 子目录）
  final String bookTitle;

  @override
  State<GraphListPage> createState() => _GraphListPageState();
}

class _GraphListPageState extends State<GraphListPage> {
  List<GraphDocument> _documents = const <GraphDocument>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final documents = await GraphService.instance.list(widget.bookTitle);
    if (!mounted) return;
    setState(() {
      _documents = documents;
      _loading = false;
    });
  }

  Future<void> _create(GraphKind kind) async {
    final doc = GraphService.instance.create(kind: kind);
    final ok = await GraphService.instance.save(widget.bookTitle, doc);
    if (!mounted) return;
    if (!ok) {
      _toast('创建失败，请检查存储权限');
      return;
    }
    await _openEditor(doc);
  }

  Future<void> _openEditor(GraphDocument doc) async {
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => GraphEditorPage(
          bookTitle: widget.bookTitle,
          document: doc,
        ),
      ),
    );
    await _reload();
  }

  Future<void> _delete(GraphDocument doc) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除图谱'),
        content: Text('确定删除「${doc.title}」？删除后该图谱的节点与连线将一并移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final ok = await GraphService.instance.delete(widget.bookTitle, doc.id);
    if (!mounted) return;
    if (!ok) {
      _toast('删除失败');
      return;
    }
    await _reload();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('关系图')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  Text('新建', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 2.4,
                    children: [
                      for (final kind in GraphKind.values)
                        _buildTemplateCard(theme, kind),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Text('我的图谱', style: theme.textTheme.titleSmall),
                      const SizedBox(width: 8),
                      Text(
                        '${_documents.length}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_documents.isEmpty)
                    _buildEmpty(theme)
                  else
                    for (final doc in _documents) _buildDocumentTile(theme, doc),
                ],
              ),
            ),
    );
  }

  Widget _buildTemplateCard(ThemeData theme, GraphKind kind) {
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _create(kind),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(_iconOf(kind), size: 22, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  kind.label,
                  style: theme.textTheme.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDocumentTile(ThemeData theme, GraphDocument doc) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.surfaceContainerHighest,
          child: Icon(_iconOf(doc.kind), size: 20),
        ),
        title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          '${doc.kind.label} · ${doc.nodes.length} 节点 · ${_formatTime(doc.updatedAt)}',
          style: theme.textTheme.bodySmall,
        ),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline_rounded),
          tooltip: '删除',
          onPressed: () => _delete(doc),
        ),
        onTap: () => _openEditor(doc),
      ),
    );
  }

  Widget _buildEmpty(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        children: [
          Icon(
            Icons.account_tree_outlined,
            size: 44,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 10),
          Text(
            '还没有图谱，选一个模板开始',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  IconData _iconOf(GraphKind kind) {
    switch (kind) {
      case GraphKind.whiteboard:
        return Icons.dashboard_customize_outlined;
      case GraphKind.mindMap:
        return Icons.account_tree_outlined;
      case GraphKind.relation:
        return Icons.groups_2_outlined;
      case GraphKind.map:
        return Icons.map_outlined;
    }
  }

  String _formatTime(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }
}