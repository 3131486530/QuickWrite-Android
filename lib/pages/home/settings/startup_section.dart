import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_write/core/providers/riverpod/settings_controller.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/pages/home/settings/setting_widgets.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 启动与恢复设置分组
///
/// 包含启动时自动打开上次编辑的作品、打开作品时恢复章节与设定两个开关。
/// 两个开关互不依赖：前者决定启动后落在哪个页面，后者决定打开作品时恢复哪些标签页。
class StartupSection extends StatelessWidget {
  const StartupSection({super.key});

  @override
  Widget build(BuildContext context) {
    final settingsService = SettingsService.instance;

    return Consumer(
      builder: (context, ref, _) {
        ref.watch(settingsProvider.select((state) => state.revision));
        return SettingSectionCard(
          title: '启动与恢复',
          children: [
            _buildSummaryTile(settingsService),
            _buildAutoOpenTile(settingsService),
            _buildRestoreTabsTile(settingsService),
          ],
        );
      },
    );
  }

  /// 当前启动行为摘要
  ///
  /// 把两个开关的组合结果直接翻译成一句话，避免用户只看开关猜不到实际效果。
  Widget _buildSummaryTile(SettingsService settingsService) {
    final bool autoOpen = settingsService.autoOpenLastWorkOnStartup;
    final bool restoreTabs = settingsService.restoreTabsOnOpenWork;

    final String startupDesc = autoOpen
        ? '启动后自动进入上次编辑的作品'
        : '启动后进入工作台首页';
    // 恢复的对象只有章节与设定两类标签，说「标签页」容易被理解成
    // 浏览器那种任意页签，这里直接点名恢复的是什么
    final String tabsDesc = restoreTabs
        ? '打开作品时恢复上次的章节与设定'
        : '打开作品时只打开作品首页标签';

    return SettingTile(
      icon: Icons.info_outline,
      title: '当前启动行为',
      subtitle: '$startupDesc，$tabsDesc',
    );
  }

  /// 构建"启动时自动打开上一次编辑的作品"设置项
  Widget _buildAutoOpenTile(SettingsService settingsService) {
    final bool enabled = settingsService.autoOpenLastWorkOnStartup;

    return SettingTile(
      icon: Icons.restart_alt,
      title: '启动时打开上次编辑的作品',
      subtitle: enabled
          ? '已开启：启动后跳过工作台，直接打开最近编辑的作品'
          : '已关闭：每次启动都停留在工作台首页',
      trailing: QwSwitch(
        value: enabled,
        onChanged: (value) {
          settingsService.updateAutoOpenLastWorkOnStartup(value);
        },
      ),
    );
  }

  /// 构建"打开作品时恢复上一次退出时的标签页"设置项
  Widget _buildRestoreTabsTile(SettingsService settingsService) {
    final bool enabled = settingsService.restoreTabsOnOpenWork;
    final bool autoOpen = settingsService.autoOpenLastWorkOnStartup;

    String subtitle;
    if (enabled) {
      subtitle = autoOpen
          ? '已开启：启动打开的作品与手动打开的作品都会回到上次的章节与设定'
          : '已开启：手动打开作品时回到上次退出时所在的章节与设定';
    } else {
      subtitle = '已关闭：打开作品时只显示作品首页，之前打开的章节与设定需要重新打开';
    }

    return SettingTile(
      icon: Icons.tab_unselected,
      title: '打开作品时恢复章节与设定',
      subtitle: subtitle,
      trailing: QwSwitch(
        value: enabled,
        onChanged: (value) {
          settingsService.updateRestoreTabsOnOpenWork(value);
        },
      ),
    );
  }
}