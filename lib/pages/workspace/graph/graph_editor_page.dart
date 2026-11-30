import 'dart:async';

import 'package:flutter/material.dart';
import 'package:quick_write/core/models/graph/graph_document.dart';
import 'package:quick_write/core/services/graph_service.dart';
import 'package:quick_write/core/utils/graph_undo_manager.dart';
import 'package:quick_write/pages/workspace/graph/widgets/graph_canvas_painter.dart';

/// 关系图编辑页
///
/// 一期画布内核：节点自由摆放、连线、拖拽、缩放平移、文本与底色编辑，
/// 以及基于命令栈的撤销/重做。节点的移动、删除、改文本、改底色都记为一条命令，
/// 撤销时直接还原文档对象，不做整份文档快照。
class GraphEditorPage extends StatefulWidget {
  const GraphEditorPage({
    super.key,
    required this.bookTitle,
    required this.document,
  });

  /// 所属书籍（用于定位 graphs 目录）
  final String bookTitle;

  /// 待编辑的图谱文档
  final GraphDocument document;

  @override
  State<GraphEditorPage> createState() => _GraphEditorPageState();
}

class _GraphEditorPageState extends State<GraphEditorPage> {
  /// 画布逻辑尺寸（缩放前）
  static const double _canvasSize = 3000;

  /// 新建节点的默认尺寸
  static const double _nodeWidth = 150;
  static const double _nodeHeight = 56;

  /// 自动保存防抖时长
  static const Duration _saveDebounce = Duration(milliseconds: 800);

  /// 可选节点底色
  static const List<String> _palette = <String>[
    '',
    '#FFE0B2',
    '#FFCDD2',
    '#C8E6C9',
    '#BBDEFB',
    '#E1BEE7',
    '#FFF9C4',
    '#CFD8DC',
  ];

  late GraphDocument _doc;
  final GraphUndoManager _undo = GraphUndoManager();
  final Set<String> _selected = <String>{};

  Timer? _saveTimer;
  bool _dirty = false;

  /// 是否正在拖动节点（拖动期间关闭画布平移，避免手势冲突）
  bool _dragging = false;

  /// 拖动开始时的坐标快照：节点标识 -> [x, y]
  Map<String, List<double>> _moveBefore = <String, List<double>>{};

  /// 连线模式下已选中的起点节点
  String? _linkFrom;

  @override
  void initState() {
    super.initState();
    _doc = widget.document;
    if (_doc.nodes.length > GraphService.softNodeLimit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _toast('节点数已超过 ${GraphService.softNodeLimit}，编辑可能卡顿');
        }
      });
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    // 退出时兜底落盘，避免最后一次改动未写入
    if (_dirty) {
      GraphService.instance.save(widget.bookTitle, _doc);
    }
    super.dispose();
  }

  // ===================== 保存 =====================

  void _markDirty() {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDebounce, _saveNow);
  }

  Future<void> _saveNow() async {
    _saveTimer?.cancel();
    if (!_dirty) return;
    final ok = await GraphService.instance.save(widget.bookTitle, _doc);
    if (ok) _dirty = false;
  }

  // ===================== 基础操作 =====================

  /// 变更文档并触发重建与延迟保存
  void _commit(VoidCallback change) {
    setState(change);
    _markDirty();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Map<String, GraphNode> _nodeMap() => <String, GraphNode>{
        for (final node in _doc.nodes) node.id: node,
      };

  // ===================== 节点操作 =====================

  void _addNode() {
    if (_doc.nodes.length >= GraphService.softNodeLimit * 2) {
      _toast('节点数量已达上限，请拆分图谱');
      return;
    }
    final int index = _doc.nodes.length;
    final node = GraphNode(
      id: GraphService.instance.newNodeId(),
      text: '新节点',
      x: 300 + (index % 4) * 60,
      y: 300 + (index % 6) * 70,
      width: _nodeWidth,
      height: _nodeHeight,
    );
    _doc.nodes.add(node);
    _undo.push(GraphAddNodeCommand(node));
    _commit(() {
      _selected
        ..clear()
        ..add(node.id);
    });
    if (_doc.nodes.length > GraphService.softNodeLimit) {
      _toast('节点超过 ${GraphService.softNodeLimit} 个，编辑可能卡顿');
    }
  }

  void _deleteSelected() {
    if (_selected.isEmpty) return;
    final nodes =
        _doc.nodes.where((n) => _selected.contains(n.id)).toList(growable: false);
    if (nodes.isEmpty) return;
    final ids = nodes.map((n) => n.id).toSet();
    final edges = _doc.edges
        .where((e) => ids.contains(e.fromId) || ids.contains(e.toId))
        .toList(growable: false);

    _doc.nodes.removeWhere((n) => ids.contains(n.id));
    final edgeIds = edges.map((e) => e.id).toSet();
    _doc.edges.removeWhere((e) => edgeIds.contains(e.id));
    _undo.push(GraphDeleteNodesCommand(nodes.toList(), edges.toList()));
    _commit(() {
      _selected.clear();
      _linkFrom = null;
    });
  }

  Future<void> _editText(GraphNode node) async {
    final controller = TextEditingController(text: node.text);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('编辑文本'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            hintText: '节点文本',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    final text = result.trim();
    if (text.isEmpty || text == node.text) return;
    final before = node.text;
    node.text = text;
    _undo.push(GraphEditTextCommand(node.id, before, text));
    _commit(() {});
  }

  Future<void> _pickColor(GraphNode node) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => _PaletteSheet(
        palette: _palette,
        current: node.colorHex,
      ),
    );
    if (picked == null || picked == node.colorHex) return;
    final before = node.colorHex;
    node.colorHex = picked;
    _undo.push(GraphSetColorCommand(node.id, before, picked));
    _commit(() {});
  }

  // ===================== 连线操作 =====================

  void _startLink() {
    if (_selected.length != 1) {
      _toast('请先选中一个节点作为起点');
      return;
    }
    setState(() {
      _linkFrom = _selected.first;
    });
  }

  void _createEdge(String fromId, String toId) {
    final exists = _doc.edges
        .any((e) => e.fromId == fromId && e.toId == toId || e.fromId == toId && e.toId == fromId);
    if (exists) {
      _toast('两个节点已经连线');
      return;
    }
    final edge = GraphEdge(
      id: GraphService.instance.newEdgeId(),
      fromId: fromId,
      toId: toId,
    );
    _doc.edges.add(edge);
    _undo.push(GraphAddEdgeCommand(edge));
    _commit(() {});
  }

  Future<void> _editEdgeLabel(GraphEdge edge) async {
    final controller = TextEditingController(text: edge.label);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('连线说明'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '如：师徒、敌对、隶属',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    final label = result.trim();
    if (label == edge.label) return;
    final before = edge.label;
    edge.label = label;
    _undo.push(GraphEdgeLabelCommand(edge.id, before, label));
    _commit(() {});
  }

  void _deleteEdgesOfSelection() {
    if (_selected.isEmpty) return;
    final edges =
        _doc.edges.where((e) => _selected.contains(e.fromId) || _selected.contains(e.toId)).toList();
    if (edges.isEmpty) {
      _toast('选中节点没有连线');
      return;
    }
    final ids = edges.map((e) => e.id).toSet();
    _doc.edges.removeWhere((e) => ids.contains(e.id));
    _undo.push(GraphDeleteEdgesCommand(edges));
    _commit(() {});
  }

  // ===================== 手势 =====================

  void _onTapNode(GraphNode node) {
    final linkFrom = _linkFrom;
    if (linkFrom != null) {
      if (linkFrom != node.id) {
        _createEdge(linkFrom, node.id);
      }
      _commit(() {
        _linkFrom = null;
        _selected
          ..clear()
          ..add(node.id);
      });
      return;
    }
    _commit(() {
      if (!_selected.remove(node.id)) _selected.add(node.id);
    });
  }

  void _onNodeDragStart(GraphNode node) {
    _dragging = true;
    _moveBefore = <String, List<double>>{};
    final targets = _selected.contains(node.id) ? _selected : <String>{node.id};
    for (final id in targets) {
      final target = _doc.findNode(id);
      if (target != null) _moveBefore[id] = <double>[target.x, target.y];
    }
  }

  void _onNodeDragUpdate(GraphNode node, Offset delta) {
    final targets = _selected.contains(node.id) ? _selected.toList() : <String>[node.id];
    setState(() {
      for (final id in targets) {
        final target = _doc.findNode(id);
        if (target == null) continue;
        final maxX = _canvasSize - target.width;
        final maxY = _canvasSize - target.height;
        target.x = (target.x + delta.dx).clamp(0.0, maxX).toDouble();
        target.y = (target.y + delta.dy).clamp(0.0, maxY).toDouble();
      }
    });
    _markDirty();
  }

  void _onNodeDragEnd() {
    _dragging = false;
    if (_moveBefore.isEmpty) return;
    final after = <String, List<double>>{};
    final before = <String, List<double>>{};
    _moveBefore.forEach((id, positions) {
      final target = _doc.findNode(id);
      if (target == null) return;
      if (target.x == positions[0] && target.y == positions[1]) return;
      before[id] = positions;
      after[id] = <double>[target.x, target.y];
    });
    _moveBefore = <String, List<double>>{};
    if (after.isEmpty) return;
    _undo.push(GraphMoveNodesCommand(before, after));
    setState(() {});
  }

  // ===================== 撤销/重做 =====================

  void _onUndo() {
    if (!_undo.canUndo) return;
    final description = _undo.undoDescription;
    _undo.undo(_doc);
    _commit(() {
      _selected.removeWhere((id) => _doc.findNode(id) == null);
      _linkFrom = null;
    });
    if (description != null) _toast('已撤销：$description');
  }

  void _onRedo() {
    if (!_undo.canRedo) return;
    _undo.redo(_doc);
    _commit(() {
      _selected.removeWhere((id) => _doc.findNode(id) == null);
    });
  }

  // ===================== 标题 =====================

  Future<void> _rename() async {
    final controller = TextEditingController(text: _doc.title);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重命名图谱'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    controller.dispose();
    final title = result?.trim() ?? '';
    if (title.isEmpty || title == _doc.title) return;
    _commit(() => _doc.title = title);
  }

  // ===================== 构建 =====================

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: '返回',
          onPressed: () async {
            await _saveNow();
            if (mounted) Navigator.of(context).pop(true);
          },
        ),
        title: InkWell(
          onTap: _rename,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _doc.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.undo_rounded),
            tooltip: '撤销',
            onPressed: _undo.canUndo ? _onUndo : null,
          ),
          IconButton(
            icon: const Icon(Icons.redo_rounded),
            tooltip: '重做',
            onPressed: _undo.canRedo ? _onRedo : null,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(child: _buildCanvas(theme)),
          if (_linkFrom != null)
            Positioned(
              left: 12,
              right: 12,
              top: 12,
              child: _buildLinkBanner(theme),
            ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: SafeArea(child: _buildBottomBar(theme)),
          ),
        ],
      ),
    );
  }

  Widget _buildCanvas(ThemeData theme) {
    return ClipRect(
      child: InteractiveViewer(
        constrained: false,
        minScale: 0.2,
        maxScale: 3,
        boundaryMargin: const EdgeInsets.all(1600),
        panEnabled: !_dragging,
        child: SizedBox(
          width: _canvasSize,
          height: _canvasSize,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: GraphCanvasPainter(
                    nodes: _nodeMap(),
                    edges: _doc.edges,
                    gridColor: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                    edgeColor: theme.colorScheme.outline,
                    labelColor: theme.colorScheme.onSurfaceVariant,
                    labelBackground: theme.colorScheme.surface,
                  ),
                ),
              ),
              for (final node in _doc.nodes) _buildNode(theme, node),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNode(ThemeData theme, GraphNode node) {
    final isSelected = _selected.contains(node.id);
    final isLinkSource = _linkFrom == node.id;
    final fill = _parseColor(node.colorHex) ?? theme.colorScheme.surfaceContainerHighest;
    final borderColor = isLinkSource
        ? theme.colorScheme.tertiary
        : isSelected
            ? theme.colorScheme.primary
            : theme.colorScheme.outlineVariant;

    return Positioned(
      left: node.x,
      top: node.y,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _onTapNode(node),
        onLongPress: () => _editText(node),
        onPanStart: (_) => _onNodeDragStart(node),
        onPanUpdate: (details) => _onNodeDragUpdate(node, details.delta),
        onPanEnd: (_) => _onNodeDragEnd(),
        onPanCancel: _onNodeDragEnd,
        child: Container(
          width: node.width,
          height: node.height,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: borderColor,
              width: isSelected || isLinkSource ? 2 : 1,
            ),
          ),
          child: Text(
            node.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: node.colorHex.isEmpty
                  ? theme.colorScheme.onSurface
                  : Colors.black87,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLinkBanner(ThemeData theme) {
    return Material(
      elevation: 2,
      borderRadius: BorderRadius.circular(10),
      color: theme.colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.timeline_rounded, size: 18, color: theme.colorScheme.onTertiaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '连线模式：点击目标节点完成连线',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onTertiaryContainer,
                ),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _linkFrom = null),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(ThemeData theme) {
    final selectedNodes =
        _doc.nodes.where((n) => _selected.contains(n.id)).toList(growable: false);
    final hasSelection = selectedNodes.isNotEmpty;

    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(14),
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            if (!hasSelection)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '点按选中节点，双指缩放，拖动空白处平移',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '已选 ${selectedNodes.length}',
                  style: theme.textTheme.labelMedium,
                ),
              ),
              const Spacer(),
              if (selectedNodes.length == 1)
                _barButton(
                  theme,
                  icon: Icons.edit_outlined,
                  label: '文本',
                  onTap: () => _editText(selectedNodes.first),
                ),
              if (selectedNodes.length == 1)
                _barButton(
                  theme,
                  icon: Icons.palette_outlined,
                  label: '底色',
                  onTap: () => _pickColor(selectedNodes.first),
                ),
              _barButton(
                theme,
                icon: Icons.timeline_rounded,
                label: '连线',
                onTap: _startLink,
              ),
              PopupMenuButton<String>(
                tooltip: '更多',
                onSelected: (value) {
                  if (value == 'clearEdges') _deleteEdgesOfSelection();
                  if (value == 'edgeLabel') _editFirstEdgeLabel(selectedNodes.first);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'edgeLabel', child: Text('编辑连线说明')),
                  PopupMenuItem(value: 'clearEdges', child: Text('删除相关连线')),
                ],
              ),
              _barButton(
                theme,
                icon: Icons.delete_outline_rounded,
                label: '删除',
                onTap: _deleteSelected,
              ),
              _barButton(
                theme,
                icon: Icons.close_rounded,
                label: '取消',
                onTap: () => setState(() => _selected.clear()),
              ),
            ],
            if (!hasSelection)
              FilledButton.tonalIcon(
                onPressed: _addNode,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('新建节点'),
              ),
            if (!hasSelection) const SizedBox(width: 4),
            if (hasSelection)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: IconButton(
                  icon: const Icon(Icons.add_rounded),
                  tooltip: '新建节点',
                  onPressed: _addNode,
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _editFirstEdgeLabel(GraphNode node) {
    final edges = _doc.edgesOf(node.id);
    if (edges.isEmpty) {
      _toast('该节点没有连线');
      return;
    }
    _editEdgeLabel(edges.first);
  }

  Widget _barButton(
    ThemeData theme, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }

  /// 解析 #RRGGBB 颜色，空或非法返回 null
  Color? _parseColor(String hex) {
    final value = hex.replaceAll('#', '').trim();
    if (value.length != 6) return null;
    final parsed = int.tryParse(value, radix: 16);
    if (parsed == null) return null;
    return Color(0xFF000000 | parsed);
  }
}

/// 节点底色选择面板
class _PaletteSheet extends StatelessWidget {
  const _PaletteSheet({required this.palette, required this.current});

  /// 候选颜色（空字符串表示跟随主题）
  final List<String> palette;

  /// 当前颜色
  final String current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('节点底色', style: theme.textTheme.titleSmall),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final hex in palette)
                InkWell(
                  onTap: () => Navigator.of(context).pop(hex),
                  borderRadius: BorderRadius.circular(22),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: hex.isEmpty
                          ? theme.colorScheme.surfaceContainerHighest
                          : _colorOf(hex),
                      border: Border.all(
                        color: hex == current
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outlineVariant,
                        width: hex == current ? 2.5 : 1,
                      ),
                    ),
                    child: hex.isEmpty
                        ? Icon(
                            Icons.invert_colors_off_rounded,
                            size: 18,
                            color: theme.colorScheme.onSurfaceVariant,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Color _colorOf(String hex) {
    final value = hex.replaceAll('#', '');
    final parsed = int.tryParse(value, radix: 16) ?? 0xFFFFFF;
    return Color(0xFF000000 | parsed);
  }
}