import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/writing_session_tracker.dart';
import 'package:quick_write/core/providers/writing_stats_provider.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:quick_write/core/services/backup_service.dart';
import 'package:quick_write/core/services/chapter_word_count_service.dart';
import 'package:quick_write/core/services/writing_stats_service.dart';
import 'package:quick_write/core/utils/file_explorer.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/pages/home/settings/setting_widgets.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 目录体积统计结果
class _DirUsage {
  const _DirUsage({this.bytes = 0, this.files = 0, this.truncated = false});

  /// 占用字节数
  final int bytes;

  /// 文件数量
  final int files;

  /// 是否因文件过多提前结束统计（此时数值为下限）
  final bool truncated;

  /// 展示用的体积描述，例如「12.4 MB」
  String get sizeLabel => _formatBytes(bytes);

  /// 展示用的数量描述，例如「128 个文件」
  String get countLabel => truncated ? '$files+ 个文件' : '$files 个文件';

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const List<String> units = ['KB', 'MB', 'GB', 'TB'];
    double value = bytes / 1024;
    int unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024;
      unitIndex++;
    }
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unitIndex]}';
  }
}

/// 数据管理设置分组
///
/// 提供以下功能：
/// - 在文件管理器中打开数据目录、缓存目录、备份目录（仅桌面端提供）
/// - 展示各目录的占用体积，便于判断是否需要清理
/// - 清除缓存文件（窗口状态、编辑位置等临时数据）
/// - 重置码字统计数据
/// - 清除所有备份文件
class DataManagementSection extends StatefulWidget {
  const DataManagementSection({super.key});

  @override
  State<DataManagementSection> createState() => _DataManagementSectionState();
}

class _DataManagementSectionState extends State<DataManagementSection> {
  /// 统计过程中最多遍历的文件数量，避免超大目录阻塞界面
  static const int _maxScannedFiles = 20000;

  /// 各目录体积统计结果，key 为 data / cache / backup
  final Map<String, _DirUsage> _usage = {};

  /// 是否正在进行体积统计
  bool _measuring = true;

  @override
  void initState() {
    super.initState();
    _refreshUsage();
  }

  /// 重新统计三个目录的占用情况
  Future<void> _refreshUsage() async {
    // 首次统计由 initState 触发，此时 _measuring 已为 true，无需再次触发重建
    if (mounted && !_measuring) {
      setState(() => _measuring = true);
    }

    final Map<String, _DirUsage> result = {};
    try {
      result['data'] = await _measureDirectory(AppPaths.instance.appRootPath);
      result['cache'] = await _measureDirectory(await AppPaths.instance.getCachePath());
      result['backup'] = await _measureDirectory(await AppPaths.instance.getBackupPath());
    } catch (_) {
      // 路径未初始化或目录不可读时保持空结果，不阻断整组设置渲染
    }

    if (!mounted) return;
    setState(() {
      _usage
        ..clear()
        ..addAll(result);
      _measuring = false;
    });
  }

  /// 递归统计目录内的文件数量与总字节数
  ///
  /// 目录不存在时返回空结果；文件数量超过上限时提前结束并标记为下限。
  Future<_DirUsage> _measureDirectory(String path) async {
    final Directory dir = Directory(path);
    if (!await dir.exists()) return const _DirUsage();

    int bytes = 0;
    int files = 0;
    bool truncated = false;
    try {
      await for (final FileSystemEntity entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        files++;
        if (files > _maxScannedFiles) {
          truncated = true;
          files = _maxScannedFiles;
          break;
        }
        try {
          bytes += await entity.length();
        } catch (_) {
          // 单个文件读取失败不影响整体统计
        }
      }
    } catch (_) {
      // 权限不足或遍历中断时返回已统计部分
    }
    return _DirUsage(bytes: bytes, files: files, truncated: truncated);
  }

  /// 目录体积的展示文案
  String _usageLabel(String key) {
    if (_measuring) return '统计中…';
    final _DirUsage? usage = _usage[key];
    if (usage == null) return '无法读取';
    if (usage.files == 0) return '空目录';
    return '${usage.sizeLabel} · ${usage.countLabel}';
  }

  @override
  Widget build(BuildContext context) {
    return SettingSectionCard(
      title: '数据管理',
      children: [
        // 目录定位依赖桌面文件管理器，移动端不提供
        if (PlatformCapabilities.supportsFileManagerReveal) ...[
          _buildDataDirTile(context),
          _buildCacheDirTile(context),
          _buildBackupDirTile(context),
        ],
        _buildClearCacheTile(context),
        _buildResetStatsTile(context),
        _buildClearBackupsTile(context),
      ],
    );
  }

  /// 数据目录：在文件管理器中打开应用数据根目录
  Widget _buildDataDirTile(BuildContext context) {
    return SettingTile(
      icon: Icons.folder_outlined,
      title: '数据目录',
      subtitle: '书籍、配置与回收站所在目录，整体占用 ${_usageLabel('data')}',
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => _openDirectory(context, () async {
        return AppPaths.instance.appRootPath;
      }),
    );
  }

  /// 缓存目录：在文件管理器中打开缓存目录
  Widget _buildCacheDirTile(BuildContext context) {
    return SettingTile(
      icon: Icons.storage_outlined,
      title: '缓存目录',
      subtitle: '窗体状态、编辑位置等临时数据，占用 ${_usageLabel('cache')}',
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => _openDirectory(context, AppPaths.instance.getCachePath),
    );
  }

  /// 备份目录：在文件管理器中打开备份目录
  Widget _buildBackupDirTile(BuildContext context) {
    return SettingTile(
      icon: Icons.history_edu_outlined,
      title: '备份目录',
      subtitle: '章节与设定历史备份，占用 ${_usageLabel('backup')}',
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => _openDirectory(context, AppPaths.instance.getBackupPath),
    );
  }

  /// 清除缓存文件：删除缓存目录内的全部临时数据
  Widget _buildClearCacheTile(BuildContext context) {
    return SettingTile(
      icon: Icons.cleaning_services_outlined,
      title: '清除缓存文件',
      subtitle: '当前占用 ${_usageLabel('cache')}，清除后窗口布局与编辑位置会重置',
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: () => _confirmClearCache(context),
    );
  }

  /// 重置码字统计数据：清空全部码字统计记录
  Widget _buildResetStatsTile(BuildContext context) {
    return SettingTile(
      icon: Icons.restart_alt_outlined,
      title: '重置码字统计数据',
      subtitle: '清空所有书籍的码字统计记录，操作不可恢复',
      accentColor: Theme.of(context).colorScheme.error,
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: () => _confirmResetStats(context),
    );
  }

  /// 清除备份文件：删除所有历史备份
  Widget _buildClearBackupsTile(BuildContext context) {
    final String usage = _usageLabel('backup');
    return SettingTile(
      icon: Icons.delete_sweep_outlined,
      title: '清除备份文件',
      subtitle: '当前 $usage，清除后所有历史备份不可恢复',
      accentColor: Theme.of(context).colorScheme.error,
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: () => _confirmClearBackups(context),
    );
  }

  /// 在文件管理器中打开指定目录
  ///
  /// [pathProvider] 返回目录路径的回调，可为同步或异步
  Future<void> _openDirectory(
    BuildContext context,
    Future<String> Function() pathProvider,
  ) async {
    try {
      final path = await pathProvider();
      final success = await FileExplorer.openDirectory(path);
      if (!context.mounted) return;
      SnackBarService.show(
        context,
        success ? '已在文件管理器中打开' : '打开目录失败，请检查目录是否存在',
      );
    } catch (e) {
      if (!context.mounted) return;
      SnackBarService.showError(context, '打开目录失败：$e');
    }
  }

  /// 显示清除缓存的确认对话框
  void _confirmClearCache(BuildContext context) {
    showConfirmDialog(
      context: context,
      title: '清除缓存文件',
      description: '将删除窗口布局、编辑位置等临时缓存数据，不影响书籍内容与备份文件。'
          '清除后窗口尺寸与上次编辑位置会恢复默认。',
      type: ConfirmType.warning,
      confirmText: '清除',
      cancelText: '取消',
      onConfirm: () async {
        final int removed = await _clearCacheFiles();
        await _refreshUsage();
        if (!context.mounted) return;
        SnackBarService.showSuccess(
          context,
          removed > 0 ? '已清除 $removed 项缓存' : '没有需要清除的缓存文件',
        );
      },
    );
  }

  /// 清空缓存目录内的条目，并保留目录本身
  Future<int> _clearCacheFiles() async {
    int removed = 0;
    try {
      final Directory dir = Directory(await AppPaths.instance.getCachePath());
      if (!await dir.exists()) return 0;
      await for (final FileSystemEntity entity in dir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
          removed++;
        } catch (_) {
          // 单个条目删除失败（占用中）时跳过，不影响其余清理
        }
      }
      // 部分逻辑依赖缓存目录存在，删除后重新创建空目录
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
    } catch (_) {
      // 目录不可读时按未清理处理
    }
    return removed;
  }

  /// 显示重置码字统计数据的确认对话框
  void _confirmResetStats(BuildContext context) {
    showConfirmDialog(
      context: context,
      title: '重置码字统计数据',
      description: '将清空所有书籍的累计码字字数、时长等统计记录，此操作不可恢复。',
      type: ConfirmType.delete,
      confirmText: '重置',
      cancelText: '取消',
      onConfirm: () async {
        await WritingStatsService.instance.clearAllStats();
        // 今日章节字数是一份独立持久化的记录（SharedPreferences），
        // 不在 clearAllStats 的清理范围内，必须一并清空，否则重置后统计页仍显示旧数据
        await ChapterWordCountService.instance.clear();
        // 工作台的会话追踪器在内存中仍持有今日字数与待写盘增量：
        // 只清数据库会导致侧边栏继续显示旧数值，且防抖落库会把旧增量写回，
        // 这里把存活实例的今日/会话数据一并归零并丢弃待写盘增量
        WritingSessionTracker.resetAllLive();
        // 刷新统计页数据，避免重置后仍展示重置前的缓存结果
        if (context.mounted) {
          await context.read<WritingStatsProvider>().refresh();
        }
        if (!context.mounted) return;
        SnackBarService.showSuccess(context, '码字统计数据已重置');
      },
    );
  }

  /// 显示清除备份文件的确认对话框
  void _confirmClearBackups(BuildContext context) {
    showConfirmDialog(
      context: context,
      title: '清除备份文件',
      description: '将删除所有书籍的章节和设定历史备份，此操作不可恢复。',
      type: ConfirmType.delete,
      confirmText: '清除',
      cancelText: '取消',
      onConfirm: () async {
        final count = await BackupService.instance.clearAllBackups();
        await _refreshUsage();
        if (!context.mounted) return;
        SnackBarService.showSuccess(
          context,
          count > 0 ? '已清除 $count 个备份文件' : '没有需要清除的备份文件',
        );
      },
    );
  }
}