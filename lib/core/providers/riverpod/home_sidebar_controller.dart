import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_write/core/services/cache_services/window_cache_service.dart';

/// 侧边栏状态快照
///
/// 不可变值对象：展开态与 LOGO 悬停态每次变化都产生新实例，
/// 由 Riverpod 通过 == 判断是否需要重建监听组件。
@immutable
class HomeSidebarState {
  const HomeSidebarState({
    required this.isExpanded,
    this.isLogoHovered = false,
  });

  /// 侧边栏是否展开
  final bool isExpanded;

  /// 鼠标是否悬停在 LOGO 区域（移动端恒为 false）
  final bool isLogoHovered;

  HomeSidebarState copyWith({bool? isExpanded, bool? isLogoHovered}) {
    return HomeSidebarState(
      isExpanded: isExpanded ?? this.isExpanded,
      isLogoHovered: isLogoHovered ?? this.isLogoHovered,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeSidebarState &&
          other.isExpanded == isExpanded &&
          other.isLogoHovered == isLogoHovered;

  @override
  int get hashCode => Object.hash(isExpanded, isLogoHovered);
}

/// 侧边栏状态容器
final homeSidebarProvider = NotifierProvider<HomeSidebarController, HomeSidebarState>(
  HomeSidebarController.new,
);

/// 侧边栏状态管理
///
/// 展开态从缓存文件读取并回写，LOGO 悬停态仅存在于内存。
class HomeSidebarController extends Notifier<HomeSidebarState> {
  @override
  HomeSidebarState build() => HomeSidebarState(
    isExpanded: WindowCacheService.instance.homeSidebarExpanded,
  );

  /// 切换展开状态
  void toggleExpanded() {
    final bool next = !state.isExpanded;
    state = state.copyWith(isExpanded: next);
    _saveExpandedState(next);
  }

  /// 设置展开状态
  void setExpanded(bool expanded) {
    if (state.isExpanded == expanded) return;
    state = state.copyWith(isExpanded: expanded);
    _saveExpandedState(expanded);
  }

  /// 设置 LOGO 悬停状态
  void setLogoHovered(bool hovered) {
    if (state.isLogoHovered == hovered) return;
    state = state.copyWith(isLogoHovered: hovered);
  }

  /// 将展开状态保存到缓存文件
  void _saveExpandedState(bool expanded) {
    WindowCacheService.instance.updateSidebarState(homeExpanded: expanded);
  }
}
