import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/models/graph/graph_document.dart';
import 'package:quick_write/core/services/graph_service.dart';
import 'package:quick_write/core/utils/graph_undo_manager.dart';
import 'package:quick_write/core/utils/mind_map_layout.dart';
import 'package:quick_write/pages/workspace/graph/widgets/graph_canvas_painter.dart';
import 'package:isar/isar.dart';
import 'package:quick_write/core/models/book.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/services/database_service.dart';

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
  /// 画布最小逻辑尺寸（缩放前），节点超出时按需扩张
  static const double _minCanvasSize = 3000;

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

  /// 画布缩放平移控制器（用于「适配视图」一键定位到底图或全部节点）
  final TransformationController _transform = TransformationController();

  /// 底图字节（为空表示当前没有加载到图片）
  Uint8List? _bgBytes;

  /// 底图导入中的提示锁，避免重复点选
  bool _importingBackground = false;

  /// 当前画布可视区域尺寸（由 LayoutBuilder 写入，用于「适配视图」换算缩放）
  Size _viewport = const Size(360, 640);

  Timer? _saveTimer;
  bool _dirty = false;

  /// 是否正在拖动节点（拖动期间关闭画布平移，避免手势冲突）
  bool _dragging = false;

  /// 拖动开始时的坐标快照：节点标识 -> [x, y]
  Map<String, List<double>> _moveBefore = <String, List<double>>{};

  /// 连线模式下已选中的起点节点
  String? _linkFrom;

  /// 当前文档是否为思维导图（走自动布局与折叠）
  bool get _isMindMap => _doc.kind == GraphKind.mindMap;

  @override
  void initState() {
    super.initState();
    _doc = widget.document;
    // 思维导图打开时按父子关系整理一次布局（旧文件可能没有坐标或已手工拖乱）
    if (_isMindMap) {
      final snapshot = <String, List<double>>{
        for (final node in _doc.nodes) node.id: <double>[node.x, node.y],
      };
      MindMapLayout.apply(_doc);
      _dirty = snapshot.entries.any((entry) {
        final node = _doc.findNode(entry.key);
        return node != null &&
            (node.x != entry.value[0] || node.y != entry.value[1]);
      });
    }
    if (_doc.nodes.length > GraphService.softNodeLimit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _toast('节点数已超过 ${GraphService.softNodeLimit}，编辑可能卡顿');
        }
      });
    }
    if (_doc.hasBackground) {
      // 底图是独立文件，异步读入内存后再交给画布渲染
      unawaited(_loadBackground());
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _transform.dispose();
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

  /// 画布宽度：至少 [_minCanvasSize]，节点超出时向外扩张
  double get _canvasWidth {
    double width = _minCanvasSize;
    // 底图可能比默认画布大，画布随之外扩，避免底图被裁掉
    if (_doc.backgroundWidth > 0 && _doc.backgroundWidth + 200 > width) {
      width = _doc.backgroundWidth + 200;
    }
    for (final node in _doc.nodes) {
      final right = node.x + node.width + 400;
      if (right > width) width = right;
    }
    return width;
  }

  /// 画布高度：至少 [_minCanvasSize]，节点超出时向外扩张
  double get _canvasHeight {
    double height = _minCanvasSize;
    if (_doc.backgroundHeight > 0 && _doc.backgroundHeight + 200 > height) {
      height = _doc.backgroundHeight + 200;
    }
    for (final node in _doc.nodes) {
      final bottom = node.y + node.height + 400;
      if (bottom > height) height = bottom;
    }
    return height;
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
    if (_isMindMap) {
      _addMindMapNode(child: true);
      return;
    }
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
    final nodes = _doc.nodes
        .where((n) => _selected.contains(n.id))
        .toList(growable: false);
    if (nodes.isEmpty) return;
    final ids = nodes.map((n) => n.id).toSet();
    // 思维导图：被删节点的子节点上挂到它的父节点，避免整棵子树一起丢失
    if (_isMindMap) {
      for (final node in nodes) {
        for (final child in _doc.childrenOf(node.id)) {
          if (!ids.contains(child.id)) child.parentId = node.parentId;
        }
      }
    }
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
    _applyLayout(label: '删除节点');
  }

  // ===================== 思维导图 =====================

  /// 当前应渲染的节点标识集合（思维导图折叠后隐藏整棵子树）
  Set<String> _visibleIds() => _isMindMap
      ? MindMapLayout.visibleIds(_doc)
      : _doc.nodes.map((n) => n.id).toSet();

  /// 按父子关系重排坐标，并把位移记成一条可撤销命令
  void _applyLayout({String label = '自动布局', bool record = true}) {
    if (!_isMindMap) return;
    final before = <String, List<double>>{
      for (final node in _doc.nodes) node.id: <double>[node.x, node.y],
    };
    MindMapLayout.apply(_doc);
    final previous = <String, List<double>>{};
    final after = <String, List<double>>{};
    before.forEach((id, xy) {
      final node = _doc.findNode(id);
      if (node == null) return;
      if (node.x == xy[0] && node.y == xy[1]) return;
      previous[id] = xy;
      after[id] = <double>[node.x, node.y];
    });
    if (record && after.isNotEmpty) {
      _undo.push(GraphMoveNodesCommand(previous, after, label: label));
    }
    if (record && after.isNotEmpty && mounted) setState(() {});
  }

  /// 新建思维导图节点：child 为 true 挂到选中节点下，否则挂到其兄弟位置
  void _addMindMapNode({required bool child}) {
    if (_doc.nodes.length >= GraphService.softNodeLimit) {
      _toast('节点数量已达上限（${GraphService.softNodeLimit}），请拆分子主题');
      return;
    }
    GraphNode? anchor = _selected.length == 1
        ? _doc.findNode(_selected.first)
        : null;
    if (anchor == null) {
      final roots = _doc.roots;
      anchor = roots.isNotEmpty ? roots.first : null;
    }
    GraphNode? parent;
    if (child) {
      parent = anchor;
    } else if (anchor == null || anchor.parentId.isEmpty) {
      // 没有兄弟可依（根节点或空图）时退化为加子节点
      parent = anchor;
    } else {
      parent = _doc.findNode(anchor.parentId);
    }
    if (parent != null && parent.collapsed) {
      parent.collapsed = false;
      _undo.push(GraphSetCollapsedCommand(parent.id, true, false));
    }
    final node = GraphNode(
      id: GraphService.instance.newNodeId(),
      text: child ? '分支' : '主题',
      x: parent?.x ?? MindMapLayout.defaultRootX,
      y: parent?.y ?? MindMapLayout.defaultRootY,
      width: _nodeWidth,
      height: _nodeHeight,
      parentId: parent?.id ?? '',
    );
    _doc.nodes.add(node);
    _undo.push(GraphAddNodeCommand(node));
    _commit(() {
      _selected
        ..clear()
        ..add(node.id);
    });
    _applyLayout(label: child ? '添加子节点' : '添加兄弟节点');
    if (_doc.nodes.length > GraphService.softNodeLimit) {
      _toast('节点超过 ${GraphService.softNodeLimit} 个，编辑可能卡顿');
    }
  }

  /// 折叠/展开节点，并重排剩余节点
  void _toggleCollapse(GraphNode node) {
    final before = node.collapsed;
    node.collapsed = !before;
    _undo.push(GraphSetCollapsedCommand(node.id, before, node.collapsed));
    _commit(() {});
    _applyLayout(label: node.collapsed ? '折叠节点' : '展开节点');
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
      builder: (sheetContext) =>
          _PaletteSheet(palette: _palette, current: node.colorHex),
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
    final exists = _doc.edges.any(
      (e) =>
          e.fromId == fromId && e.toId == toId ||
          e.fromId == toId && e.toId == fromId,
    );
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
    final edges = _doc.edges
        .where(
          (e) => _selected.contains(e.fromId) || _selected.contains(e.toId),
        )
        .toList();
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
    if (_isMindMap) return;
    _dragging = true;
    _moveBefore = <String, List<double>>{};
    final targets = _selected.contains(node.id)
        ? _selected.toSet()
        : <String>{node.id};
    // 拖动区域框时，把中心落在框内的节点一并带走，保持区域与据点的相对位置
    if (node.isArea) {
      for (final other in _doc.nodes) {
        if (other.id == node.id || other.isArea) continue;
        final double cx = other.x + other.width / 2;
        final double cy = other.y + other.height / 2;
        final bool inside =
            cx >= node.x &&
            cx <= node.x + node.width &&
            cy >= node.y &&
            cy <= node.y + node.height;
        if (inside) targets.add(other.id);
      }
    }
    for (final id in targets) {
      final target = _doc.findNode(id);
      if (target != null) _moveBefore[id] = <double>[target.x, target.y];
    }
  }

  void _onNodeDragUpdate(GraphNode node, Offset delta) {
    // 以拖动起点记录的集合为准：多选与区域框带动的节点共用同一份快照
    final List<String> targets = _moveBefore.isEmpty
        ? <String>[node.id]
        : _moveBefore.keys.toList();
    setState(() {
      for (final id in targets) {
        final target = _doc.findNode(id);
        if (target == null) continue;
        final maxX = _canvasWidth - target.width;
        final maxY = _canvasHeight - target.height;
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
          _buildMoreMenu(theme),
          const SizedBox(width: 4),
        ],
      ),
      body: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.tab): () =>
              _addMindMapNode(child: true),
          const SingleActivator(LogicalKeyboardKey.enter): () =>
              _addMindMapNode(child: false),
        },
        child: Focus(
          autofocus: true,
          child: Stack(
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
        ),
      ),
    );
  }

  Widget _buildCanvas(ThemeData theme) {
    final visible = _visibleIds();
    final roots = _isMindMap ? _doc.roots : const <GraphNode>[];
    final GraphNode? root = roots.isEmpty ? null : roots.first;
    // 一次算出哪些节点有子节点，避免逐个节点重复扫描
    final parents = <String>{
      for (final node in _doc.nodes)
        if (node.parentId.isNotEmpty) node.parentId,
    };
    // 区域框单独一层，先于据点绘制
    final areaNodes = <GraphNode>[
      for (final node in _doc.nodes)
        if (visible.contains(node.id) && node.isArea) node,
    ];
    final cardNodes = <GraphNode>[
      for (final node in _doc.nodes)
        if (visible.contains(node.id) && !node.isArea) node,
    ];
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          _viewport = Size(constraints.maxWidth, constraints.maxHeight);
          return InteractiveViewer(
            constrained: false,
            transformationController: _transform,
            minScale: 0.1,
            maxScale: 4,
            boundaryMargin: const EdgeInsets.all(1600),
            // 拖动节点期间关闭画布平移，避免手势互相抢
            panEnabled: !_dragging,
            child: SizedBox(
              width: _canvasWidth,
              height: _canvasHeight,
              child: Stack(
                children: [
                  // 底图作为最底层，随画布一起缩放平移
                  if (_bgBytes != null && _doc.hasBackground)
                    Positioned(
                      left: 0,
                      top: 0,
                      width: _doc.backgroundWidth,
                      height: _doc.backgroundHeight,
                      child: Image.memory(
                        _bgBytes!,
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: GraphCanvasPainter(
                        nodes: <String, GraphNode>{
                          for (final node in _doc.nodes)
                            if (visible.contains(node.id)) node.id: node,
                        },
                        edges: _doc.edges,
                        gridColor: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.5,
                        ),
                        edgeColor: theme.colorScheme.outline,
                        labelColor: theme.colorScheme.onSurfaceVariant,
                        labelBackground: theme.colorScheme.surface,
                        groups: _doc.groups,
                        groupLabelColor: theme.colorScheme.onSurfaceVariant,
                        groupBorderColor: theme.colorScheme.outline,
                        treeStyle: _isMindMap,
                        showGrid: !_doc.hasBackground,
                      ),
                    ),
                  ),
                  // 区域框垫在据点之下，避免大片色块盖住图钉
                  for (final node in areaNodes)
                    _buildNode(
                      theme,
                      node,
                      root: root,
                      hasChildren: parents.contains(node.id),
                    ),
                  for (final node in cardNodes)
                    _buildNode(
                      theme,
                      node,
                      root: root,
                      hasChildren: parents.contains(node.id),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildNode(
    ThemeData theme,
    GraphNode node, {
    GraphNode? root,
    bool hasChildren = false,
  }) {
    final isSelected = _selected.contains(node.id);
    final isLinkSource = _linkFrom == node.id;
    final fill =
        _parseColor(node.colorHex) ?? theme.colorScheme.surfaceContainerHighest;
    final borderColor = isLinkSource
        ? theme.colorScheme.tertiary
        : isSelected
        ? theme.colorScheme.primary
        : theme.colorScheme.outlineVariant;
    // 折叠手柄放在背离根节点的一侧，避免压住连线
    final isLeftSide =
        root != null &&
        node.id != root.id &&
        (node.x + node.width / 2) < (root.x + root.width / 2);

    final TextStyle? labelStyle = theme.textTheme.bodyMedium?.copyWith(
      color: node.colorHex.isEmpty
          ? theme.colorScheme.onSurface
          : Colors.black87,
      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
    );

    // 区域框半透明平铺，标题贴左上角，避免大片色块压住底图与据点
    final Widget box = node.isArea
        ? Container(
            width: node.width,
            height: node.height,
            padding: const EdgeInsets.all(10),
            alignment: Alignment.topLeft,
            decoration: BoxDecoration(
              color: fill.withValues(alpha: 0.32),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: borderColor,
                width: isSelected || isLinkSource ? 2 : 1.4,
              ),
            ),
            child: Text(
              node.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: labelStyle?.copyWith(fontWeight: FontWeight.w600),
            ),
          )
        : Container(
            width: node.width,
            height: node.height,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(_isMindMap ? 6 : 10),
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
              style: labelStyle,
            ),
          );

    return Positioned(
      left: node.x,
      top: node.y,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _onTapNode(node),
        onLongPress: () => _editText(node),
        // 思维导图坐标由布局算法决定，不响应拖动，避免拖完被下一次布局覆盖
        onPanStart: _isMindMap ? null : (_) => _onNodeDragStart(node),
        onPanUpdate: _isMindMap
            ? null
            : (details) => _onNodeDragUpdate(node, details.delta),
        onPanEnd: _isMindMap ? null : (_) => _onNodeDragEnd(),
        onPanCancel: _isMindMap ? null : _onNodeDragEnd,
        child: SizedBox(
          width: node.width,
          height: node.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              box,
              // 有详情的节点右上角带图钉标记，点开即可查看补充说明
              if (node.detail.isNotEmpty)
                Positioned(
                  right: -6,
                  top: -6,
                  child: GestureDetector(
                    onTap: () => _showNodeDetail(node),
                    child: Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.surface,
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                      child: Icon(
                        Icons.push_pin_rounded,
                        size: 12,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              // 区域框右下角拉伸手柄
              if (node.isArea)
                Positioned(
                  right: -9,
                  bottom: -9,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (details) => _resizeArea(node, details.delta),
                    child: Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                      child: Icon(
                        Icons.open_in_full_rounded,
                        size: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              if (hasChildren)
                Positioned(
                  top: node.height / 2 - 11,
                  right: isLeftSide ? -11 : null,
                  left: isLeftSide ? null : -11,
                  child: GestureDetector(
                    onTap: () => _toggleCollapse(node),
                    child: Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.surface,
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                      child: Icon(
                        node.collapsed
                            ? Icons.add_rounded
                            : Icons.remove_rounded,
                        size: 14,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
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
            Icon(
              Icons.timeline_rounded,
              size: 18,
              color: theme.colorScheme.onTertiaryContainer,
            ),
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
    final selectedNodes = _doc.nodes
        .where((n) => _selected.contains(n.id))
        .toList(growable: false);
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
                    _isMindMap
                        ? '思维导图：选中节点加分支，Tab 加子节点 / Enter 加同级'
                        : '点按选中节点，双指缩放，拖动空白处平移',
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
              if (_isMindMap && selectedNodes.length == 1)
                _barButton(
                  theme,
                  icon: Icons.subdirectory_arrow_right_rounded,
                  label: '子节点',
                  onTap: () => _addMindMapNode(child: true),
                ),
              if (_isMindMap && selectedNodes.length == 1)
                _barButton(
                  theme,
                  icon: Icons.playlist_add_rounded,
                  label: '同级',
                  onTap: () => _addMindMapNode(child: false),
                ),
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
                  if (value == 'edgeLabel')
                    _editFirstEdgeLabel(selectedNodes.first);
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

  // ===================== 分组与角色卡 =====================

  /// 分组可选配色
  static const List<String> _groupPalette = <String>[
    '#1E88E5',
    '#8E24AA',
    '#43A047',
    '#F4511E',
    '#00897B',
    '#6D4C41',
  ];

  // ===================== 底图与视图 =====================

  /// 底图大小上限：超过就先压缩，避免一次同步把配额吃光
  static const int _maxBackgroundBytes = 12 * 1024 * 1024;

  Future<void> _loadBackground() async {
    if (!_doc.hasBackground) return;
    final bytes = await GraphService.instance.loadBackground(
      widget.bookTitle,
      _doc.backgroundKey,
    );
    if (!mounted) return;
    setState(() => _bgBytes = bytes);
    if (bytes == null) {
      _toast('底图文件丢失，可重新导入');
    }
  }

  /// 导入底图：图片单独存为一个键，图形 JSON 只记录键与画布尺寸
  Future<void> _importBackground() async {
    if (_importingBackground) return;
    _importingBackground = true;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      final bytes = picked.bytes;
      if (bytes == null) {
        _toast('读取图片失败，请换一张');
        return;
      }
      if (bytes.lengthInBytes > _maxBackgroundBytes) {
        _toast('图片超过 ${_maxBackgroundBytes ~/ (1024 * 1024)} MB，请先压缩');
        return;
      }
      final size = await _decodeImageSize(bytes);
      if (size == null) {
        _toast('无法识别的图片格式');
        return;
      }
      // 键固定为图谱标识：换图覆盖同一个键，远端不会残留旧图片
      final key = _doc.backgroundKey.isEmpty ? _doc.id : _doc.backgroundKey;
      final ok = await GraphService.instance.saveBackground(
        widget.bookTitle,
        key,
        bytes,
      );
      if (!ok) {
        _toast('底图保存失败');
        return;
      }
      if (!mounted) return;
      setState(() {
        _bgBytes = bytes;
        _doc
          ..backgroundKey = key
          ..backgroundWidth = size.width
          ..backgroundHeight = size.height;
      });
      _markDirty();
      _toast('底图已导入 ${size.width.toInt()}×${size.height.toInt()}');
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitView());
    } catch (e) {
      debugPrint('导入底图失败: $e');
      _toast('导入底图失败');
    } finally {
      _importingBackground = false;
    }
  }

  /// 移除底图（连同独立存储的图片文件一起删掉）
  Future<void> _removeBackground() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移除底图'),
        content: const Text('底图图片会被删除，画布上的节点与区域保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final key = _doc.backgroundKey;
    setState(() {
      _bgBytes = null;
      _doc
        ..backgroundKey = ''
        ..backgroundWidth = 0
        ..backgroundHeight = 0;
    });
    _markDirty();
    await GraphService.instance.deleteBackground(widget.bookTitle, key);
    if (mounted) _toast('底图已移除');
  }

  /// 适配视图：有底图时铺满底图，否则铺满全部节点范围
  void _fitView() {
    double contentW = _doc.hasBackground ? _doc.backgroundWidth : 0;
    double contentH = _doc.hasBackground ? _doc.backgroundHeight : 0;
    if (contentW <= 0 || contentH <= 0) {
      double maxX = 0;
      double maxY = 0;
      for (final node in _doc.nodes) {
        maxX = math.max(maxX, node.x + node.width);
        maxY = math.max(maxY, node.y + node.height);
      }
      if (maxX <= 0 || maxY <= 0) {
        _transform.value = Matrix4.identity();
        return;
      }
      contentW = maxX + 80;
      contentH = maxY + 80;
    }
    final double scale = math
        .min(
          _viewport.width / (contentW + 80),
          _viewport.height / (contentH + 80),
        )
        .clamp(0.1, 2.0)
        .toDouble();
    final double dx = (_viewport.width - contentW * scale) / 2;
    final double dy = (_viewport.height - contentH * scale) / 2;
    // 直接写矩阵分量：缩放 + 平移，把内容居中放进当前视口
    _transform.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(0, 3, dx)
      ..setEntry(1, 3, dy);
  }

  /// 解码图片像素尺寸，失败返回 null
  Future<Size?> _decodeImageSize(Uint8List bytes) async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final Size size = Size(image.width.toDouble(), image.height.toDouble());
      image.dispose();
      if (size.width <= 0 || size.height <= 0) return null;
      return size;
    } catch (e) {
      debugPrint('解析底图尺寸失败: $e');
      return null;
    } finally {
      codec?.dispose();
    }
  }

  // ===================== 图钉详情与区域框 =====================

  /// 选中节点是否可作为单个操作对象
  GraphNode? get _singleSelected =>
      _selected.length == 1 ? _doc.findNode(_selected.first) : null;

  /// 查看/编辑图钉详情
  Future<void> _showNodeDetail(GraphNode node) async {
    final controller = TextEditingController(text: node.detail);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(node.text.isEmpty ? '图钉详情' : node.text),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: '人口、特产、剧情线索…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    _commit(() => node.detail = result);
  }

  /// 在普通卡片与区域框之间切换选中节点
  void _toggleArea() {
    final node = _singleSelected;
    if (node == null) {
      _toast('先选中一个节点');
      return;
    }
    if (_isMindMap) {
      _toast('思维导图不支持区域框');
      return;
    }
    _commit(() {
      if (node.isArea) {
        node.shape = GraphNode.shapeCard;
        // 区域框切回卡片时收回到常规尺寸，避免留下一个大空白块
        node.width = _nodeWidth;
        node.height = _nodeHeight;
      } else {
        node.shape = GraphNode.shapeArea;
        if (node.width < 160) node.width = 320;
        if (node.height < 120) node.height = 220;
        if (node.colorHex.isEmpty) node.colorHex = '#BBDEFB';
      }
    });
    _toast(node.isArea ? '已转为区域框，拖动右下角可拉伸' : '已转回普通节点');
  }

  /// 拖动区域框右下角调整大小
  void _resizeArea(GraphNode node, Offset delta) {
    _commit(() {
      node.width = math.max(80, node.width + delta.dx).toDouble();
      node.height = math.max(60, node.height + delta.dy).toDouble();
    });
  }

  /// 右上角更多菜单：底图、视图、分组、图例与角色卡生成节点
  Widget _buildMoreMenu(ThemeData theme) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert),
      tooltip: '更多',
      onSelected: (value) {
        switch (value) {
          case 'importBg':
            _importBackground();
            break;
          case 'removeBg':
            _removeBackground();
            break;
          case 'fitView':
            _fitView();
            break;
          case 'detail':
            final node = _singleSelected;
            if (node == null) {
              _toast('先选中一个节点');
            } else {
              _showNodeDetail(node);
            }
            break;
          case 'area':
            _toggleArea();
            break;
          case 'group':
            _createGroupFromSelection();
            break;
          case 'renameGroup':
            _renameGroup();
            break;
          case 'deleteGroup':
            _deleteGroup();
            break;
          case 'legend':
            _showLegend();
            break;
          case 'setting':
            _addNodeFromSetting();
            break;
        }
      },
      itemBuilder: (context) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'importBg',
          child: Text(_doc.hasBackground ? '更换底图' : '导入底图'),
        ),
        if (_doc.hasBackground)
          const PopupMenuItem<String>(value: 'removeBg', child: Text('移除底图')),
        const PopupMenuItem<String>(value: 'fitView', child: Text('适配视图')),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(value: 'detail', child: Text('编辑选中节点详情')),
        PopupMenuItem<String>(
          value: 'area',
          child: Text(
            _singleSelected?.isArea ?? false ? '区域框转回普通节点' : '选中节点转为区域框',
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(value: 'group', child: Text('把选中节点归入新分组')),
        const PopupMenuItem<String>(value: 'renameGroup', child: Text('重命名分组')),
        const PopupMenuItem<String>(value: 'deleteGroup', child: Text('解散分组')),
        const PopupMenuItem<String>(
          value: 'setting',
          child: Text('从设定项生成角色节点'),
        ),
        const PopupMenuItem<String>(value: 'legend', child: Text('查看关系图例')),
      ],
    );
  }

  /// 弹出一行输入框，返回输入文本（取消返回 null）
  Future<String?> _askText({
    required String title,
    String initial = '',
    String hint = '',
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  /// 选择一个分组：优先列出当前选中节点所在的分组
  Future<GraphGroup?> _pickGroup(String title) async {
    if (_doc.groups.isEmpty) {
      _toast('还没有分组，先选中节点新建一个');
      return null;
    }
    final used = <String>{
      for (final id in _selected)
        if ((_doc.findNode(id)?.groupId ?? '').isNotEmpty)
          _doc.findNode(id)!.groupId,
    };
    final candidates = used.isEmpty
        ? _doc.groups.toList()
        : _doc.groups.where((g) => used.contains(g.id)).toList();
    if (candidates.length == 1) return candidates.first;
    return showDialog<GraphGroup>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(title),
        children: [
          for (final group in candidates)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(group),
              child: Text(
                '${group.title}（${_doc.nodesOfGroup(group.id).length} 个节点）',
              ),
            ),
        ],
      ),
    );
  }

  /// 把当前选中的节点归入一个新分组
  Future<void> _createGroupFromSelection() async {
    if (_selected.isEmpty) {
      _toast('先选中节点，再新建分组');
      return;
    }
    final name = await _askText(
      title: '新建分组',
      initial: '分组${_doc.groups.length + 1}',
      hint: '如「主角团」「反派」',
    );
    if (name == null) return;
    final group = GraphGroup(
      id: 'grp${DateTime.now().microsecondsSinceEpoch}',
      title: name.isEmpty ? '未命名分组' : name,
      colorHex: _groupPalette[_doc.groups.length % _groupPalette.length],
    );
    final before = <String, String>{
      for (final id in _selected) id: _doc.findNode(id)?.groupId ?? '',
    };
    _doc.groups.add(group);
    before.forEach((id, _) {
      _doc.findNode(id)?.groupId = group.id;
    });
    _undo.push(GraphAddGroupCommand(group, before));
    _commit(() {});
    _toast('已归入分组「${group.title}」，共 ${before.length} 个节点');
  }

  /// 重命名分组
  Future<void> _renameGroup() async {
    final group = await _pickGroup('重命名分组');
    if (group == null) return;
    final name = await _askText(title: '重命名分组', initial: group.title);
    if (name == null || name.isEmpty || name == group.title) return;
    final before = group.title;
    group.title = name;
    _undo.push(GraphRenameGroupCommand(group.id, before, name));
    _commit(() {});
  }

  /// 解散分组，成员节点保留在画布上
  void _deleteGroup() {
    _pickGroup('解散分组').then((group) {
      if (group == null) return;
      final index = _doc.groups.indexOf(group);
      final members = <String, String>{
        for (final node in _doc.nodesOfGroup(group.id)) node.id: node.groupId,
      };
      _doc.groups.remove(group);
      members.forEach((id, _) {
        _doc.findNode(id)?.groupId = '';
      });
      _undo.push(GraphDeleteGroupCommand(group, index, members));
      _commit(() {});
      _toast('已解散分组「${group.title}」，节点保留');
    });
  }

  /// 列出图中的分组与关系说明，便于快速核对
  void _showLegend() {
    final labels = <String, int>{};
    for (final edge in _doc.edges) {
      if (edge.label.isEmpty) continue;
      labels[edge.label] = (labels[edge.label] ?? 0) + 1;
    }
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('关系图例'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('分组 ${_doc.groups.length} 个'),
              const SizedBox(height: 6),
              for (final group in _doc.groups)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '· ${group.title}：${_doc.nodesOfGroup(group.id).length} 个节点',
                  ),
                ),
              const SizedBox(height: 12),
              Text('关系说明 ${labels.length} 种'),
              const SizedBox(height: 6),
              for (final entry in labels.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('· ${entry.key}：${entry.value} 条'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// 从书籍设定项一键生成角色节点
  Future<void> _addNodeFromSetting() async {
    final List<SettingItemModel> items;
    try {
      final isar = await DatabaseService.instance.open();
      final books = await isar.bookModels.where().findAll();
      final book = books.where((b) => b.title == widget.bookTitle).toList();
      if (book.isEmpty) {
        _toast('未找到对应书籍，无法读取设定项');
        return;
      }
      items = await isar.settingItemModels
          .filter()
          .bookUuidEqualTo(book.first.uuid)
          .findAll();
    } catch (e) {
      _toast('读取设定项失败');
      return;
    }
    if (items.isEmpty) {
      _toast('这本书还没有设定项，可先在设定面板创建');
      return;
    }
    items.sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

    final picked = await showDialog<SettingItemModel>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('从设定项生成角色节点'),
        children: [
          SizedBox(
            width: 320,
            height: 320,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: items.length,
              itemBuilder: (listContext, index) {
                final item = items[index];
                final used = _doc.nodes.any((n) => n.settingUuid == item.uuid);
                return ListTile(
                  dense: true,
                  title: Text(item.title),
                  subtitle: used ? const Text('已在图中') : null,
                  onTap: () => Navigator.of(dialogContext).pop(item),
                );
              },
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;

    final exist = _doc.nodes
        .where((node) => node.settingUuid == picked.uuid)
        .toList();
    if (exist.isNotEmpty) {
      _commit(() {
        _selected
          ..clear()
          ..add(exist.first.id);
      });
      _toast('该角色已在图中，已选中对应节点');
      return;
    }

    // 有选中节点时贴着它摆放，并沿用其分组
    GraphNode? anchor;
    if (_selected.isNotEmpty) anchor = _doc.findNode(_selected.first);
    final int index = _doc.nodes.length;
    final node = GraphNode(
      id: GraphService.instance.newNodeId(),
      text: picked.title,
      x: anchor != null ? anchor.x + 220 : 320 + (index % 4) * 60,
      y: anchor != null ? anchor.y + 40 : 320 + (index % 6) * 70,
      width: _nodeWidth,
      height: _nodeHeight,
      colorHex: '#FFE0B2',
      groupId: anchor?.groupId ?? '',
      settingUuid: picked.uuid,
    );
    _doc.nodes.add(node);
    _undo.push(GraphAddNodeCommand(node));
    _commit(() {
      _selected
        ..clear()
        ..add(node.id);
    });
    _toast('已生成角色节点「${picked.title}」');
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
