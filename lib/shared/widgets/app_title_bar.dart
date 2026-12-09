import 'package:flutter/material.dart';

/// 标题栏组件（仅安卓端）
///
/// 桌面端已移除，原实现的窗口拖拽区、macOS 红绿灯让位与系统窗口按钮
/// （依赖 window_manager / 原生窗口能力）一并删除，只保留移动端需要的
/// 标题、左侧入口、右侧操作区与高度定制能力。
class AppTitleBar extends StatefulWidget implements PreferredSizeWidget {
  // 必须实现 PreferredSizeWidget，告诉 Scaffold 这个顶部栏有多高
  final Widget? title;
  final Widget? leading;
  final bool? centerTitle;
  final double? height;
  final List<Widget>? actions;

  /// 左侧区域宽度（为 null 时使用 AppBar 默认值）
  final double? leadingWidth;

  /// 标题与左侧区域之间的间距（为 null 时使用 AppBar 默认值）
  final double? titleSpacing;

  const AppTitleBar({
    super.key,
    this.title,
    this.leading,
    this.centerTitle,
    this.height,
    this.actions,
    this.leadingWidth,
    this.titleSpacing,
  });

  @override
  State<AppTitleBar> createState() => _AppTitleBarState();

  // 返回标题栏的高度（未设置时使用标准的 Toolbar 高度 56.0）
  @override
  Size get preferredSize => Size.fromHeight(height ?? kToolbarHeight);
}

class _AppTitleBarState extends State<AppTitleBar> {
  @override
  Widget build(BuildContext context) {
    return AppBar(
      leading: widget.leading,
      leadingWidth: widget.leadingWidth,
      titleSpacing: widget.titleSpacing,
      // 忽略并穿透标题上的手势，避免与拖拽/点击区域冲突
      title: widget.title != null ? IgnorePointer(child: widget.title) : null,
      centerTitle: widget.centerTitle ?? false,
      actions: widget.actions,
    );
  }
}