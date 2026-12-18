import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yunmeng/core/providers/riverpod/home_state_controller.dart';
import 'package:yunmeng/core/providers/riverpod/update_controller.dart';
import 'package:yunmeng/core/services/app_info_service.dart';
import 'package:yunmeng/pages/home/settings/setting_widgets.dart';

/// 更多入口分组（移动端）
///
/// 移动端没有固定侧边栏：工具页收进本分组，与关于页一起提供入口
class MoreSection extends ConsumerWidget {
  const MoreSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(updateProvider);

    return SettingSectionCard(
      title: '更多',
      children: [
        // 工具页不再占用底部导航，统一从设置进入
        _buildEntry(
          context,
          HomePageEnum.tools,
          subtitle: '云同步、回收站与在线翻译等实用功能',
          onTap: () =>
              ref.read(homeStateProvider.notifier).setPage(HomePageEnum.tools),
        ),
        _buildEntry(
          context,
          HomePageEnum.about,
          subtitle: _aboutSubtitle(updateState),
          onTap: () =>
              ref.read(homeStateProvider.notifier).setPage(HomePageEnum.about),
          // 启动检查发现有新版本时显示红点，提醒用户前往关于页查看
          showUpdateDot: updateState.hasUpdate,
        ),
      ],
    );
  }

  /// 关于项的副标题
  ///
  /// 版本号直接展示在入口上，用户无需进入关于页即可确认当前版本；
  /// 检测到新版本时把副标题切换为更新提示，并保留版本号信息。
  String _aboutSubtitle(UpdateState updateState) {
    final String version = AppInfoService.instance.displayVersion;
    if (updateState.hasUpdate) {
      final String? latest = updateState.latestVersion;
      return latest == null || latest.isEmpty
          ? '发现新版本 · 当前 v$version'
          : '发现新版本 v$latest · 当前 v$version';
    }
    return 'v$version · 版本信息、开源许可与问题反馈';
  }

  /// 构建单个入口项
  ///
  /// 图标与名称直接取自页面枚举，保证与侧边栏中的展示保持一致。
  Widget _buildEntry(
    BuildContext context,
    HomePageEnum page, {
    required String subtitle,
    required VoidCallback onTap,
    bool showUpdateDot = false,
  }) {
    return SettingTile(
      icon: page.icon,
      title: page.title,
      subtitle: subtitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 红点置于箭头前，提示该入口内存在可用更新
          if (showUpdateDot) ...[
            _buildUpdateDot(context),
            const SizedBox(width: 10),
          ],
          const Icon(Icons.chevron_right, size: 20),
        ],
      ),
      onTap: onTap,
    );
  }

  /// 提示存在可用更新的红色圆点
  Widget _buildUpdateDot(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.error,
        shape: BoxShape.circle,
      ),
    );
  }
}