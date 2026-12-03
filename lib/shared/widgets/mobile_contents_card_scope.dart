import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 移动端目录浮动卡片的关闭作用域
///
/// 目录在移动端以透明遮罩的浮层卡片承载，卡片位于弹窗路由内，
/// 面板里的关闭入口拿不到承载它的 Scaffold 抽屉状态，
/// 因此由卡片在构建内容时向下提供关闭回调，
/// 让「打开章节/设定项后收起目录」等行为保持可用
class MobileContentsCardScope extends InheritedWidget {
  /// 关闭当前目录浮动卡片
  final VoidCallback onClose;

  const MobileContentsCardScope({super.key, required this.onClose, required super.child});

  /// 读取所在目录卡片的关闭作用域，不在卡片内时返回 null
  static MobileContentsCardScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<MobileContentsCardScope>();
  }

  @override
  bool updateShouldNotify(MobileContentsCardScope oldWidget) => onClose != oldWidget.onClose;
}

/// 收起移动端目录
///
/// 目录以浮动卡片展示时弹出卡片路由；
/// 未处于卡片内时退回抽屉关闭逻辑，兼容侧边栏的其他展示形态
void closeMobileContentsPanel(BuildContext context) {
  if (!PlatformCapabilities.isMobile) return;

  final scope = MobileContentsCardScope.maybeOf(context);
  if (scope != null) {
    scope.onClose();
    return;
  }
  Scaffold.maybeOf(context)?.closeDrawer();
}
