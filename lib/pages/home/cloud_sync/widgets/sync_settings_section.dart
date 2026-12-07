import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/cloud_sync_provider.dart';
import 'package:quick_write/pages/home/settings/setting_widgets.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 云同步 - 同步设置分组
///
/// 只保留自动同步开关：间隔固定为 15 分钟，不提供档位选择；
/// 启动同步已改为固定行为、退出同步已下线，两者都不再有开关。
class SyncSettingsSection extends StatelessWidget {
  const SyncSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CloudSyncProvider>();

    return SettingSectionCard(
      title: '同步设置',
      children: [
        _buildAutoSyncTile(provider),
        _buildWifiOnlyTile(provider),
        _buildIntervalTile(provider),
      ],
    );
  }

  /// 自动同步：开启后按固定间隔自动执行同步
  Widget _buildAutoSyncTile(CloudSyncProvider provider) {
    return SettingTile(
      icon: Icons.sync_outlined,
      title: '自动同步',
      subtitle:
          '开启后每 ${provider.syncIntervalMinutes} 分钟自动将本地变更同步到云端；'
          '关闭后仅在应用启动时补同步一次',
      trailing: QwSwitch(
        value: provider.autoSyncEnabled,
        onChanged: (value) => provider.setAutoSyncEnabled(value),
      ),
    );
  }

  /// 仅 Wi-Fi 下自动同步：移动网络下跳过自动同步，避免消耗流量
  ///
  /// 只约束自动同步：手动点「立即同步」始终可用，否则用户在移动网络下
  /// 想临时同步一次会找不到入口
  Widget _buildWifiOnlyTile(CloudSyncProvider provider) {
    return SettingTile(
      icon: Icons.wifi_outlined,
      title: '仅 Wi-Fi 下自动同步',
      subtitle: '开启后在移动网络下跳过自动同步（含启动补同步）；手动同步不受限制',
      trailing: QwSwitch(
        value: provider.onlyAutoSyncOnWifi,
        onChanged: (value) => provider.setOnlyAutoSyncOnWifi(value),
      ),
    );
  }

  /// 同步间隔：固定值，仅作说明，不提供选择
  Widget _buildIntervalTile(CloudSyncProvider provider) {
    return SettingTile(
      icon: Icons.timer_outlined,
      title: '同步间隔',
      subtitle: '固定每 ${provider.syncIntervalMinutes} 分钟同步一次',
    );
  }
}
