import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:quick_write/core/services/cloud_sync/cloud_sync_service.dart';

/// 打开工作台
///
/// 安卓端为单窗口应用，直接把工作台页面推入路由栈，返回即可回到书架
Future<void> openWorkspace({
  required BuildContext context,
  required String bookId,
  String? bookTitle,
}) async {
  _syncBeforeOpen();
  context.push('/workspace/$bookId');
}

/// 打开书籍前在后台触发一次云端同步
void _syncBeforeOpen() {
  final syncService = CloudSyncService.instance;
  if (!syncService.willSyncBeforeOpeningBook) return;
  unawaited(syncService.syncBeforeOpeningBook());
}
