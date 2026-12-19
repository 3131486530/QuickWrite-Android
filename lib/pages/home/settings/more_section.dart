import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yunmeng/core/providers/riverpod/home_state_controller.dart';
import 'package:yunmeng/core/providers/riverpod/update_controller.dart';
import 'package:yunmeng/core/services/app_info_service.dart';
import 'package:yunmeng/pages/home/settings/setting_widgets.dart';

/// 更多入口分组（移动端）
///
/// 移动端没有固定侧边栏，工具类功能统一收在本分组内。
/// 原「工具」中间页已撤并：云同步、回收站、在线翻译、帮助、关于五个入口
/// 直接列在这里，点一次即可到达，不再经过多余的跳转层。
class MoreSection extends ConsumerWidget {
  const MoreSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(updateProvider);

    return SettingSectionCard(
      title: '更多',
      children: [
        _buildEntry(
          context,
          ref,
          HomePageEnum.cloudSync,
          subtitle: '通过 WebDAV 备份与恢复创作数据',
        ),
        _buildEntry(
          context,
          ref,
          HomePageEnum.recycle,
          subtitle: '查看并恢复已删除的作品与章节',
        ),
        _buildEntry(
          context,
          ref,
          HomePageEnum.translation,
          subtitle: 'Agnes 在线大模型翻译，译文缓存在本地',
        ),
        _buildEntry(
          context,
          ref,
          HomePageEnum.help,
          subtitle: '使用指南与常见问题解答',
        ),
        _buildEntry(
          context,
          ref,
          HomePageEnum.about,
          subtitle: _aboutSubtitle(updateState),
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
  /// 图标与名称直接取自页面枚举，保证与其他入口的展示保持一致。
  Widget _buildEntry(
    BuildContext context,
    WidgetRef ref,
    HomePageEnum page, {
    required String subtitle,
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
      onTap: () => ref.read(homeStateProvider.notifier).setPage(page),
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