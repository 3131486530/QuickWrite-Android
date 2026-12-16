import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 窗口类型枚举
///
/// 仅用于在单窗口内区分「书架主界面」与「工作台」两套布局，
/// 安卓端不存在独立窗口，该枚举只作为布局上下文标记保留。
enum WindowType {
  /// 主窗口
  main,
  /// 工作台窗口
  workspace,
}

/// 窗口状态管理 Provider
///
/// 安卓端为单窗口全屏应用，没有可调节的窗口位置、大小与最大化状态。
/// 本 Provider 仅保留界面层需要读取的状态与回调钩子：
/// - 系统全屏（沉浸式）切换，用于编辑区进入全屏写作
/// - 关闭前确认与收尾回调，供返回键退出流程复用
class WindowProvider {
  // ================= 窗口状态 =================

  // 安卓端窗口始终铺满屏幕，不存在最大化/最小化状态
  final bool _isMaximized = false;

  final bool _isMinimized = false;

  // 是否处于系统全屏（沉浸式），用于编辑区全屏写作
  bool _isFullScreen = false;

  // 窗口类型，默认为主窗口
  final WindowType windowType;

  // 工作台窗口的书籍ID（仅工作台需要）
  final String? bookId;

  // 主窗口的ID（安卓端单窗口，恒为 null）
  final String? mainWindowId;

  /// 关闭拦截回调，在 [onBeforeClose] 之前执行
  ///
  /// 返回 true 表示继续执行后续关闭流程，返回 false 表示已拦截关闭，
  /// 页面保持打开状态
  Future<bool> Function()? onCloseIntercept;

  /// 关闭前回调，如果返回 false，则取消关闭
  Future<bool> Function()? onBeforeClose;

  /// 关闭确认后的回调，用于执行不可取消的收尾操作（如退出同步）
  Future<void> Function()? onCloseConfirmed;

  /// 从最大化恢复时的回调（安卓端无最大化，保留钩子以兼容界面调用）
  Future<void> Function()? onBeforeUnmaximize;

  /// 最大化完成后的回调
  Future<void> Function()? onAfterMaximize;

  /// 从最大化恢复完成后的回调
  Future<void> Function()? onAfterUnmaximize;

  // 获取窗口最大化状态
  bool get isMaximized => _isMaximized;

  // 获取窗口最小化状态
  bool get isMinimized => _isMinimized;

  // ================= 构造函数 =================

  WindowProvider({
    this.windowType = WindowType.main,
    this.bookId,
    this.mainWindowId,
  });

  // ================= 窗口控制方法 =================

  // 最大化：安卓端窗口始终铺满屏幕，无需操作
  Future<void> maximize() async {}

  // 取消最大化：安卓端无最大化状态
  Future<void> unmaximize() async {
    if (onBeforeUnmaximize != null) {
      await onBeforeUnmaximize!();
    }
  }

  // 最小化：安卓端由系统手势处理，应用内不做操作
  Future<void> minimize() async {}

  // 设置系统全屏状态
  // 进入编辑区全屏时调用，隐藏状态栏与导航栏改为沉浸式，退出时恢复边到边
  Future<void> setFullScreen(bool fullscreen) async {
    if (_isFullScreen == fullscreen) return;
    _isFullScreen = fullscreen;
    if (fullscreen) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    // 系统栏显隐会改变可用区域，立即请求新帧避免旧帧被拉伸成文字残影
    WidgetsBinding.instance.scheduleFrame();
  }

  // 关闭窗口
  // 安卓端没有窗口关闭概念，由系统返回键退出应用，这里不执行操作
  Future<void> close() async {}
}

// ================= Riverpod 容器 =================

/// 窗口状态容器
///
/// 安卓端窗口没有可观察的变更（全屏切换直接作用于系统 UI，最小化恒为 false），
/// 因此用普通 Provider 暴露单例即可，不需要 Notifier 与监听通知。
final windowProvider = Provider<WindowProvider>((ref) => WindowProvider());
