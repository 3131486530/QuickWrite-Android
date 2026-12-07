import 'package:flutter/material.dart';
import 'package:quick_write/core/services/cloud_sync/cloud_sync_result.dart';
import 'package:quick_write/core/services/cloud_sync/cloud_sync_service.dart';
import 'package:quick_write/core/services/cloud_sync/remote_storage.dart';
import 'package:quick_write/core/services/cloud_sync/sync_models.dart';

/// 云同步状态管理 Provider
///
/// 作为界面层的视图模型，向界面暴露云同步的连接状态、同步设置与操作入口，
/// 数据的持久化与实际同步逻辑由 [CloudSyncService] 负责
class CloudSyncProvider extends ChangeNotifier {
  CloudSyncProvider() {
    _service.addListener(_onServiceChanged);
  }

  /// 云同步服务
  final CloudSyncService _service = CloudSyncService.instance;

  /// 服务状态变化回调（保持引用一致，便于移除监听）
  late final VoidCallback _onServiceChanged = notifyListeners;

  // ================= 连接状态 =================

  /// 是否已连接云服务
  bool get isConnected => _service.isConnected;

  /// 是否正在执行连接相关的耗时操作
  bool get isBusy => _service.isBusy;

  /// 是否正在执行同步
  ///
  /// 与 [isBusy] 分开：连接类操作会置忙，同步不会。界面据此判断按钮可用性，
  /// 避免同步进行中还能点「同步预演」再发一轮远端列举
  bool get isSyncing => _service.isSyncing;

  /// 上次同步时间（null 表示尚未同步过）
  DateTime? get lastSyncTime => _service.lastSyncTime;

  /// 上次同步的结果报告（null 表示尚未同步过）
  ///
  /// 报告随配置持久化，界面据此展示上次同步的成败、传输数量与失败明细
  SyncReport? get lastSyncReport => _service.lastSyncReport;

  /// 最近几次同步的结果报告（最新在前）
  List<SyncReport> get syncHistory => _service.syncHistory;

  /// 本月本机已发起的远端请求次数（近似值）
  int get monthRequestCount => _service.monthRequestCount;

  /// 本月已上传的字节数
  int get monthUploadBytes => _service.monthUploadBytes;

  /// 本月已下载的字节数
  int get monthDownloadBytes => _service.monthDownloadBytes;

  /// 本月剩余上传额度（字节）
  int get monthUploadRemaining => _service.monthUploadRemaining;

  /// 本月剩余下载额度（字节）
  int get monthDownloadRemaining => _service.monthDownloadRemaining;

  /// 当前账号是否有每月限量流量（坚果云免费账号才有）
  bool get hasMonthlyTrafficQuota => _service.hasMonthlyTrafficQuota;

  /// 是否仅在 Wi-Fi 下执行自动同步
  bool get onlyAutoSyncOnWifi => _service.onlyAutoSyncOnWifi;

  /// 当前同步进度（没有待处理的文件时为 null）
  SyncProgress? get syncProgress => _service.syncProgress;

  /// 待用户确认的高风险同步（null 表示没有）
  SyncRiskAssessment? get pendingRisk => _service.pendingRisk;

  /// 上次同步是否失败
  ///
  /// 表示同步过程本身出错（网络中断、云端拒绝等），与「有冲突需确认」不同；
  /// 界面据此把状态从「已连接」修正为需要用户处理的异常
  bool get syncFailed => _service.syncFailed;

  /// 本机是否还有尚未推送到云端的改动
  bool get hasUnsyncedChanges => _service.hasUnsyncedChanges;

  /// 云端限流冷却的剩余时长（null 表示未处于冷却期）
  Duration? get syncCooldownRemaining => _service.syncCooldownRemaining;

  /// 连续限流次数（0 表示当前未限流）
  int get syncThrottleCount => _service.syncThrottleCount;

  /// 本轮冷却期内是否有同步请求被暂缓
  bool get hasDeferredAutoSync => _service.hasDeferredAutoSync;

  /// 存储平台类型
  RemoteStorageKind get storageKind => _service.storageKind;

  /// 已保存的服务器地址（WebDAV）
  String get serverUrl => _service.serverUrl;

  /// 已保存的登录账号（WebDAV）
  String get username => _service.username;

  /// 已保存的远端目录
  String get remoteDir => _service.remoteDir;

  /// 已保存的「允许 HTTP 连接」设置（WebDAV）
  bool get allowInsecureHttp => _service.allowInsecureHttp;

  /// 已保存的「忽略证书错误」设置（WebDAV）
  bool get ignoreCertificateErrors => _service.ignoreCertificateErrors;

  /// 章节是否以归档包上传（仅坚果云为 true）
  bool get chapterPackingEnabled => _service.chapterPackingEnabled;

  /// 当前平台的识别结果
  String get platformLabel => _service.platformLabel;

  /// 当前是否指向坚果云
  bool get isJianguoyun => _service.isJianguoyun;

  // ================= 同步设置 =================

  /// 自动同步间隔（分钟，恒为正数）
  int get syncIntervalMinutes => _service.syncIntervalMinutes;

  /// 是否启用实时同步（已下线，恒为 false）
  bool get isRealtimeSync => _service.isRealtimeSync;

  // ================= 连接操作 =================

  /// 测试服务器连接
  Future<CloudSyncResult> testConnection(CloudConnectionConfig config) =>
      _service.testConnection(config);

  /// 建立连接
  Future<CloudSyncResult> connect(CloudConnectionConfig config) =>
      _service.connect(config);

  /// 断开连接
  Future<void> disconnect() => _service.disconnect();

  // ================= 同步操作 =================

  /// 执行一次同步预演（仅统计差异，不传输文件）
  Future<CloudSyncResult> previewSync() => _service.previewSync();

  /// 执行一次同步预演并取回待处理明细
  ///
  /// 设置页的预演对话框据此分组列出将要上传、下载、清理的文件
  Future<SyncPreviewResult> previewPlan() => _service.previewPlan();

  /// 执行一次完整同步
  Future<CloudSyncResult> syncNow() => _service.syncNow();

  /// 清空云端同步数据
  Future<CloudSyncResult> clearRemoteData() => _service.clearRemoteData();

  /// 扫描云端残留的冲突副本
  Future<List<String>> scanRemoteConflictCopies() =>
      _service.scanRemoteConflictCopies();

  /// 删除云端残留的冲突副本
  Future<CloudSyncResult> deleteRemoteConflictCopies(Iterable<String> keys) =>
      _service.deleteRemoteConflictCopies(keys);

  /// 记录已处理掉的冲突副本
  ///
  /// 冲突副本属于同步之后留给用户的收尾工作，处理完要从上次同步的报告里
  /// 去掉，设置页的待处理份数才会跟着减少
  Future<void> markConflictCopiesHandled(Iterable<String> copyPaths) =>
      _service.markConflictCopiesHandled(copyPaths);

  /// 标记报告里的失败明细、未确认条目或限流待办为已处理
  ///
  /// 这些条目属于事后复查的待办，用户确认过后不再重复提示
  Future<void> dismissReportEntries({
    List<String> failureKeys = const [],
    List<String> integrityKeys = const [],
    List<String> abortedKeys = const [],
  }) => _service.dismissReportEntries(
    failureKeys: failureKeys,
    integrityKeys: integrityKeys,
    abortedKeys: abortedKeys,
  );

  // ================= 同步设置更新 =================

  /// 更新「仅 Wi-Fi 下自动同步」开关
  Future<void> setOnlyAutoSyncOnWifi(bool value) =>
      _service.setOnlyAutoSyncOnWifi(value);

  // ================= 生命周期 =================

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }
}
