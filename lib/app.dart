import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as flutter_l10n;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/constants.dart';
import 'package:quick_write/core/providers/bookshelf_provider.dart';
import 'package:quick_write/core/providers/theme_provider.dart';
import 'package:quick_write/core/providers/riverpod/update_controller.dart';
import 'package:quick_write/core/providers/window_provider.dart';
import 'package:quick_write/core/providers/writing_stats_provider.dart';
import 'package:quick_write/core/router/router.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';

/// 将应用内容包裹在按界面字号缩放的 MediaQuery 中
///
/// [scale] 界面字号缩放倍数，1.0 表示默认大小；
/// 编辑器内容会在其所在位置排除该缩放，从而保持独立的字体大小设置
Widget _wrapWithAppFontScale(BuildContext context, Widget? child, double scale) {
  return MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child ?? const SizedBox.shrink(),
  );
}

/// 让文本选择手柄（光标下方的水滴）跟随自定义光标颜色
///
/// 光标颜色由用户单独配置，系统默认的水滴取主题主色，两者不同色会显得割裂；
/// 这里在应用根部覆盖 textSelectionTheme 的 selectionHandleColor，
/// 并监听设置变化即时生效；未自定义光标颜色时仍回落到主题主色。
Widget _wrapWithCursorHandleColor(BuildContext context, Widget? child) {
  return ListenableBuilder(
    listenable: SettingsService.instance,
    builder: (context, _) {
      final ThemeData theme = Theme.of(context);
      final Color handleColor = ColorUtils.getCursorColorForTheme(
        context,
        theme.colorScheme.primary,
      );
      return Theme(
        data: theme.copyWith(
          textSelectionTheme: theme.textSelectionTheme.copyWith(
            selectionHandleColor: handleColor,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      );
    },
  );
}

/// 主应用（书架页面）
class MyWriterApp extends ConsumerStatefulWidget {
  const MyWriterApp({super.key});

  @override
  ConsumerState<MyWriterApp> createState() => _MyWriterAppState();
}

class _MyWriterAppState extends ConsumerState<MyWriterApp> {
  @override
  void initState() {
    super.initState();
    // 启动检查更新：与原 lazy:false 的 ChangeNotifierProvider 创建时机一致，
    // 首帧挂载即触发一次，内部自己等首帧结束再发请求
    ref.read(updateProvider.notifier).checkOnStartup();
  }

  @override
  Widget build(BuildContext context) {
    // 使用 MultiProvider 包装应用，注册所有全局状态管理 Provider
    return MultiProvider(
      providers: [
        // 注册窗口状态 Provider，管理工作台与书架共用的窗口状态
        ChangeNotifierProvider(
          lazy: false,
          create: (_) => WindowProvider(),
        ),
        // 注册主题状态 Provider，管理应用的主题模式
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        // 注册书架 Provider，管理书籍列表
        ChangeNotifierProvider(create: (_) => BookshelfProvider()),
        // 注册码字统计 Provider，管理统计数据与筛选状态
        ChangeNotifierProvider(create: (_) => WritingStatsProvider()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, themeProvider, child) {
          return MaterialApp.router(
            // 本地化代理
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              flutter_l10n.GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            // 支持的语言
            supportedLocales: [
              const Locale('zh', 'CN'), // 简体中文
            ],
            // 强制中文
            locale: const Locale('zh', 'CN'),
            title: GlobalConstants.appTitle,
            theme: themeProvider.lightTheme,
            darkTheme: themeProvider.darkTheme,
            themeMode: themeProvider.themeMode,
            // 全局无动画：主题切换直接生效，不做颜色渐变过渡
            themeAnimationDuration: Duration.zero,
            debugShowCheckedModeBanner: false,
            routerConfig: appRouter,
            // 应用界面字号缩放：包裹整个界面，使界面文字按设定倍数显示
            builder: (context, child) => _wrapWithAppFontScale(
              context,
              _wrapWithCursorHandleColor(context, child),
              themeProvider.appFontScale,
            ),
          );
        },
      ),
    );
  }
}
