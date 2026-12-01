import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:quick_write/core/services/cloud_sync/cloud_sync_service.dart';
import 'package:quick_write/core/services/multi_window_service.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/shared/widgets/qw_dialogs.dart';
import 'package:quick_write/shared/widgets/qw_snackbar.dart';

/// 打开工作台（根据设置决定是否在新窗口中打开）
///
/// 进入工作台前会在后台触发一次云端同步，但不等它完成——加载动画和超时
/// 提示都会打断写作，同步任务自行跑完即可；
/// 多窗口模式下，若该书的工作台窗口尚未打开，会先弹出加载弹窗冻结主窗口，
/// 等子窗口初始化完成后自动关闭弹窗；窗口已打开时则不弹窗，直接聚焦已有窗口
///
/// [context] 构建上下文（需要包含 Navigator）
/// [bookId] 要打开的书籍ID
/// [bookTitle] 书籍名称，用于加载提示文字显示
Future<void> openWorkspace({
  required BuildContext context,
  required String bookId,
  String? bookTitle,
}) async {
  // 该书的工作台窗口已打开时不会创建新窗口，也就不会收到"工作台就绪"通知，
  // 且数据早已加载完成，因此不等待同步，直接聚焦已有窗口
  if (SettingsService.instance.openWorkspaceInNewWindow &&
      MultiWindowService.instance.isWorkspaceWindowOpen(bookId)) {
    await MultiWindowService.instance.openWorkspaceWindow(bookId);
    return;
  }

  // 进入工作台前触发一次同步，但不再等待其结果：既不弹"正在同步"的
  // 加载动画，也不在超时后弹"同步未完成"的提示。同步任务本身会继续在
  // 后台跑完并写入本地，打断两次的代价远高于晚几秒看到云端改动。
  _syncBeforeOpen();

  // 单窗口模式：直接在当前窗口内导航到工作台
  if (!SettingsService.instance.openWorkspaceInNewWindow) {
    // 移动端以 push 方式打开，使系统返回键能沿原路返回书架
    if (PlatformCapabilities.isMobile) {
      context.push('/workspace/$bookId');
    } else {
      context.go('/workspace/$bookId');
    }
    return;
  }

  // 多窗口模式：先显示加载弹窗冻结主窗口，再创建窗口
  final message = bookTitle != null ? '正在打开《$bookTitle》……' : '正在打开工作台……';
  final dismissLoading = showLoadingDialog(
    context: context,
    message: message,
  );
  // 注册回调：子窗口就绪后关闭加载弹窗
  MultiWindowService.instance.onWorkspaceReady = dismissLoading;

  final result = await MultiWindowService.instance.openWorkspaceWindow(bookId);
  if (result == WorkspaceOpenResult.created) return;

  // 未能创建新窗口时不会有就绪通知，需立即关闭加载弹窗，
  // 否则弹窗将一直停留，导致主窗口卡在加载状态
  MultiWindowService.instance.onWorkspaceReady = null;
  dismissLoading();
  if (result == WorkspaceOpenResult.failed && context.mounted) {
    SnackBarService.showError(context, '打开工作台失败，请重试');
  }
}

/// 打开书籍前在后台触发一次云端同步
///
/// 不等待、不显示加载动画、也不提示结果：同步任务自己会跑完并写入本地，
/// 用户只是在打开瞬间读到本地现有内容。此前的做法是等 3 秒，超时后再弹
/// 一句"同步未完成"，等于每次打开书籍都先卡一下再被提醒一次，而这两次
/// 打扰换来的只是"可能早几秒看到别的设备改了什么"。
///
/// 失败无需在此处理：同步内部会记录状态并在下一次自动同步时重试
void _syncBeforeOpen() {
  final syncService = CloudSyncService.instance;
  // 是否需要同步（距上次同步是否超过设定间隔）仍由服务层判断，
  // 避免每次打开都白跑一轮请求
  if (!syncService.willSyncBeforeOpeningBook) return;
  unawaited(syncService.syncBeforeOpeningBook());
}
