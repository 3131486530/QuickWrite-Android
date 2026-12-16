import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_write/core/providers/riverpod/cloud_sync_controller.dart';
import 'package:quick_write/pages/home/settings/setting_widgets.dart';

/// 云同步 - 同步设置分组
///
/// 自动同步已取消全部开关：连上云盘即按固定 15 分钟间隔执行，
/// 不区分网络类型，想暂停后台同步只能断开连接。分组只保留间隔说明。
class SyncSettingsSection extends ConsumerWidget {
  const SyncSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(cloudSyncProvider);

    return SettingSectionCard(
      title: '同步设置',
      children: [_buildIntervalTile(state)],
    );
  }

  /// 同步间隔：固定值，仅作说明，不提供选择
  Widget _buildIntervalTile(CloudSyncState state) {
    return SettingTile(
      icon: Icons.timer_outlined,
      title: '同步间隔',
      subtitle: '固定每 ${state.syncIntervalMinutes} 分钟同步一次，不可调整',
    );
  }
}
