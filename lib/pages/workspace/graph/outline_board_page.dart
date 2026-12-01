import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:quick_write/core/models/graph/graph_document.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/utils/outline_board_layout.dart';

import 'widgets/graph_canvas_painter.dart';

/// 大纲的只读白板视图
///
/// 内容完全由大纲树投影而来：不读也不写 `.qwgraph`，退出时无需保存。
/// 点选节点后把大纲节点标识回传给编辑器，由编辑器负责滚动定位。
class OutlineBoardPage extends StatefulWidget {
  const OutlineBoardPage({
    super.key,
    required this.bookTitle,
    required this.roots,
  });

  /// 书名，仅用于标题展示
  final String bookTitle;

  /// 打开视图时的大纲根节点快照
  final List<OutlineNode> roots;

  @override
  State<OutlineBoardPage> createState() => _OutlineBoardPageState();
}

class _OutlineBoardPageState extends State<OutlineBoardPage> {
  late final GraphDocument _document = OutlineBoardLayout.build(
    bookTitle: widget.bookTitle,
    roots: widget.roots,
  );
  final TransformationController _controller = TransformationController();

  /// 画布可视区域尺寸，供「适配屏幕」换算
  Size _viewport = Size.zero;

  /// 是否已完成首帧自动适配
  bool _fitted = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 投影内容的包围盒尺寸
  Size get _contentSize {
    double maxX = 0;
    double maxY = 0;
    for (final GraphNode node in _document.nodes) {
      maxX = math.max(maxX, node.x + node.width);
      maxY = math.max(maxY, node.y + node.height);
    }
    return Size(maxX, maxY);
  }

  /// 按视口尺寸把内容整体缩放到可见范围
  void _fitToViewport() {
    final Size content = _contentSize;
    final Size viewport = _viewport;
    if (content.isEmpty || viewport.isEmpty) return;
    // 左右各留 24、顶部留 24、底部留 64 给「只读投影」提示条，
    // 保证适配后所有节点都落在提示条之上，不被遮挡
    const double sideMargin = 24;
    const double topMargin = 24;
    const double bottomMargin = 64;
    final double availWidth = viewport.width - sideMargin * 2;
    final double availHeight = viewport.height - topMargin - bottomMargin;
    final double scaleX = availWidth / content.width;
    final double scaleY = availHeight / content.height;
    final double scale = math.min(math.min(scaleX, scaleY), 1.0).clamp(
      0.18,
      4.0,
    );
    final double dx = (viewport.width - content.width * scale) / 2;
    final double dy = topMargin + (availHeight - content.height * scale) / 2;
    // 直接构造缩放 + 平移矩阵，避免依赖 Matrix4 的便捷方法在版本间差异
    _controller.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(0, 3, dx)
      ..setEntry(1, 3, dy);
  }

  void _requestFit() {
    if (!mounted) return;
    setState(_fitToViewport);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Size content = _contentSize;
    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF16181C)
          : const Color(0xFFF7F8FA),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const Text('白板视图', style: TextStyle(fontSize: 17)),
            Text(
              widget.bookTitle.isEmpty ? '大纲投影' : widget.bookTitle,
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '适配屏幕',
            icon: const Icon(Icons.fit_screen_outlined),
            onPressed: _requestFit,
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          _viewport = Size(constraints.maxWidth, constraints.maxHeight);
          if (!_fitted) {
            _fitted = true;
            WidgetsBinding.instance.addPostFrameCallback((_) => _requestFit());
          }
          return ClipRect(
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: InteractiveViewer(
                    constrained: false,
                    transformationController: _controller,
                    minScale: 0.18,
                    maxScale: 4,
                    boundaryMargin: const EdgeInsets.all(800),
                    child: SizedBox(
                      width: math.max(content.width, 1),
                      height: math.max(content.height, 1),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          Positioned.fill(
                            child: CustomPaint(
                              painter: GraphCanvasPainter(
                                nodes: <String, GraphNode>{
                                  for (final GraphNode node in _document.nodes)
                                    node.id: node,
                                },
                                edges: _document.edges,
                                gridColor: colorScheme.outlineVariant
                                    .withValues(alpha: 0.45),
                                edgeColor: colorScheme.outline.withValues(
                                  alpha: 0.6,
                                ),
                                labelColor: colorScheme.onSurfaceVariant,
                                labelBackground: colorScheme.surface,
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                          for (final GraphNode node in _document.nodes)
                            Positioned(
                              left: node.x,
                              top: node.y,
                              width: node.width,
                              height: node.height,
                              child: _OutlineBoardNodeCard(
                                node: node,
                                onTap: () => Navigator.of(
                                  context,
                                ).pop(OutlineBoardLayout.outlineIdOf(node.id)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_document.nodes.isEmpty)
                  const Center(
                    child: Text(
                      '大纲内容为空',
                      style: TextStyle(fontSize: 14, color: Colors.grey),
                    ),
                  )
                else
                  Positioned(
                    left: 12,
                    bottom: 12,
                    child: SafeArea(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: colorScheme.outlineVariant.withValues(
                              alpha: 0.6,
                            ),
                          ),
                        ),
                        child: Text(
                          '只读投影 · 结构以大纲为准 · 点击节点回到大纲',
                          style: TextStyle(
                            fontSize: 11,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 画布上的单个只读节点卡片
class _OutlineBoardNodeCard extends StatelessWidget {
  const _OutlineBoardNodeCard({required this.node, required this.onTap});

  final GraphNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface,
      elevation: 0,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.8),
            ),
          ),
          alignment: Alignment.centerLeft,
          child: Text(
            node.text,
            softWrap: true,
            // 不做行数截断：卡片高度由投影按文本实测，完整展示全部内容
            style: TextStyle(
              fontSize: node.shape == 'h1' ? 15 : 13,
              height: 1.25,
              fontWeight: node.shape == 'h1'
                  ? FontWeight.w600
                  : FontWeight.w400,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
