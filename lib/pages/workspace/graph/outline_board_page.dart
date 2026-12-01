import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:quick_write/core/models/graph/graph_document.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/utils/outline_board_layout.dart';

import 'widgets/graph_canvas_painter.dart';

/// 大纲的白板视图
///
/// 只读投影：画布上的一切都由大纲树算出来，画布本身不保存结构，
/// 关闭页面不会写盘，也不会产生新的图谱文件。点击节点返回对应的
/// 大纲节点标识，由调用方决定是否跳回大纲对应行。
class OutlineBoardPage extends StatefulWidget {
  const OutlineBoardPage({
    super.key,
    required this.bookTitle,
    required this.roots,
  });

  /// 书籍（或当前主题所在层级）标题，用作页面标题
  final String bookTitle;

  /// 大纲根节点，仅用于投影，不在此页面修改
  final List<OutlineNode> roots;

  @override
  State<OutlineBoardPage> createState() => _OutlineBoardPageState();
}

class _OutlineBoardPageState extends State<OutlineBoardPage> {
  /// 由大纲投影出的只读文档，创建后不再变化
  late final GraphDocument _document = OutlineBoardLayout.build(
    bookTitle: widget.bookTitle,
    roots: widget.roots,
  );

  /// 当前缩放比例
  double _scale = 1;

  /// 当前平移偏移（屏幕坐标）
  Offset _offset = Offset.zero;

  /// 是否需要在下一帧按画布内容自适应
  bool _needsFit = true;

  /// 手势开始时的缩放与偏移，用于增量计算
  double _gestureStartScale = 1;
  Offset _gestureStartOffset = Offset.zero;
  Offset _gestureFocal = Offset.zero;

  /// 画布内容的宽高（由节点包围盒算出）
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
  void _fitToViewport(Size viewport) {
    final Size content = _contentSize;
    if (content.width <= 0 || content.height <= 0) {
      _scale = 1;
      _offset = Offset.zero;
      return;
    }
    const double margin = 32;
    final double scaleX = (viewport.width - margin * 2) / content.width;
    final double scaleY = (viewport.height - margin * 2) / content.height;
    _scale = math.min(math.min(scaleX, scaleY), 1.0).clamp(0.18, 1.0);
    _offset = Offset(
      (viewport.width - content.width * _scale) / 2,
      (viewport.height - content.height * _scale) / 2,
    );
  }

  void _onScaleStart(ScaleStartDetails details) {
    _gestureStartScale = _scale;
    _gestureStartOffset = _offset;
    _gestureFocal = details.localFocalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    setState(() {
      final double nextScale = (_gestureStartScale * details.scale).clamp(
        0.18,
        3.0,
      );
      // 以两指中心为锚点缩放，同时叠加平移量
      final Offset focalDelta = details.localFocalPoint - _gestureFocal;
      final Offset anchor = _gestureFocal - _gestureStartOffset;
      _scale = nextScale;
      _offset =
          _gestureFocal +
          focalDelta -
          anchor * (nextScale / _gestureStartScale);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              '白板视图',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            Text(
              widget.bookTitle.isEmpty ? '大纲投影' : widget.bookTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '适配屏幕',
            icon: const Icon(Icons.fit_screen_outlined),
            onPressed: () => setState(() => _needsFit = true),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Container(
        color: isDark ? const Color(0xFF16181C) : const Color(0xFFF7F8FA),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final Size viewport = Size(
              constraints.maxWidth,
              constraints.maxHeight,
            );
            if (_needsFit) {
              _needsFit = false;
              _fitToViewport(viewport);
            }
            final Size content = _contentSize;

            return ClipRect(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: _onScaleStart,
                onScaleUpdate: _onScaleUpdate,
                onDoubleTap: () => setState(() => _needsFit = true),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: GraphCanvasPainter(
                          nodes: <String, GraphNode>{
                            for (final GraphNode node in _document.nodes)
                              node.id: node,
                          },
                          edges: _document.edges,
                          gridColor: colorScheme.outlineVariant.withValues(
                            alpha: 0.45,
                          ),
                          edgeColor: colorScheme.outline.withValues(alpha: 0.6),
                          labelColor: colorScheme.onSurfaceVariant,
                          labelBackground: colorScheme.surface,
                        ),
                      ),
                    ),
                    Transform(
                      transform: Matrix4.identity()
                        ..translate(_offset.dx, _offset.dy)
                        ..scale(_scale),
                      child: SizedBox(
                        width: content.width,
                        height: content.height,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (final GraphNode node in _document.nodes)
                              Positioned(
                                left: node.x,
                                top: node.y,
                                width: node.width,
                                height: node.height,
                                child: _OutlineBoardNodeCard(
                                  node: node,
                                  onTap: () => Navigator.of(context).pop(
                                    OutlineBoardLayout.outlineIdOf(node.id),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    // 只读提示
                    Positioned(
                      left: 12,
                      bottom: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.surface.withValues(alpha: 0.86),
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
                    if (_document.nodes.isEmpty)
                      Center(
                        child: Text(
                          '大纲内容为空',
                          style: TextStyle(color: colorScheme.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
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
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              height: 1.25,
              fontWeight: node.height > 56 ? FontWeight.w600 : FontWeight.w400,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
