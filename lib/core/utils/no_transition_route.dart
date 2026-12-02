import 'package:flutter/material.dart';

/// 无过渡动画的页面路由
///
/// 白板相关页面（图谱列表、画布、大纲只读投影）之间是连续进入的层级关系，
/// 系统默认的滑动过渡会让新旧两层页面同时位移，出现拖影与顿挫感。
/// 这里直接替换页面，跳过进出场动画，进入观感更干脆。
class NoTransitionPageRoute<T> extends PageRouteBuilder<T> {
  NoTransitionPageRoute({
    required WidgetBuilder builder,
    super.settings,
  }) : super(
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (
            BuildContext context,
            Animation<double> animation,
            Animation<double> secondaryAnimation,
          ) =>
              builder(context),
        );
}
