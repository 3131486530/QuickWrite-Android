import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/cloud_sync_provider.dart';
import 'package:quick_write/pages/home/settings/setting_widgets.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 云同步 - 同步设置分组
///
/// 自动同步已取消开关：连上云盘即按固定 15 分钟间隔执行，不能关闭；
/// 想暂停后台同步只能断开连接。分组只保留 Wi-Fi 限制与间隔说明。
class SyncSettingsSection extends StatelessWidget {
  const SyncSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CloudSyncProvider>();

    return SettingSectionCard(
      title: '同步设置',
      children: [
        _buildWifiOnlyTile(provider),
        _buildIntervalTile(provider),
      ],
    );
  }

  /// 仅 Wi-Fi 下自动同步：移动网络下跳过自动同步，避免消耗流量
  ///
  /// 只约束自动同步：手动点「立即同步」始终可用，否则用户在移动网络下
  /// 想临时同步一次会找不到入口。自动同步没有开关后，这是唯一还能影响
  /// 后台同步行为的设置，仍值得保留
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
      subtitle: '固定每 ${provider.syncIntervalMinutes} 分钟同步一次，不可调整',
    );
  }
}
