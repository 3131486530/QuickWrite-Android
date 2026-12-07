import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/cloud_sync_provider.dart';
import 'package:quick_write/pages/home/settings/setting_widgets.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 云同步 - 同步设置分组
///
/// 自动同步已取消全部开关：连上云盘即按固定 15 分钟间隔执行，
/// 不区分网络类型，想暂停后台同步只能断开连接。分组只保留间隔说明。
class SyncSettingsSection extends StatelessWidget {
  const SyncSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CloudSyncProvider>();

    return SettingSectionCard(
      title: '同步设置',
      children: [_buildIntervalTile(provider)],
    );
  }

  /// 同步间隔：固定值，仅作说明，不提供选择
  Widget _buildIntervalTile(CloudSyncProvider provider) {
    return SettingTile(
      icon: Icons.timer_outlined,
      title: '同步间隔',
      subtitle: '固定每 ${provider.syncIntervalMinutes} 分钟同步一次，不可调整',
    );
  }
}
