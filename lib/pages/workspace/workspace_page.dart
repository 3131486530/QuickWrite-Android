import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/providers/window_provider.dart';
import 'package:quick_write/core/services/cache_services/window_cache_service.dart';
import 'package:quick_write/core/services/multi_window_service.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/services/tray_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/tab_close_guard.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/core/utils/word_count_utils.dart';
import 'package:quick_write/pages/workspace/left_sidebar/widgets/left_sidebar_expand_btn.dart';
import 'package:quick_write/pages/workspace/reader/reading_mode_entry.dart';
import 'package:quick_write/pages/workspace/widgets/quick_phrase_panel.dart';
import 'package:quick_write/pages/workspace/widgets/quick_symbol_panel.dart';
import 'package:quick_write/pages/workspace/editor/utils/shortcut_catalog.dart';
import 'package:quick_write/shared/dialogs/word_count_dialog.dart';
import 'package:quick_write/shared/widgets/mobile_contents_card_scope.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'left_sidebar/left_sidebar.dart';
import 'right_sidebar/right_sidebar.dart';
import 'toolbar/workspace_toolbar.dart';
import 'editor/editor_container.dart';
import 'editor/outline_editor.dart';
import 'widgets/cloud_sync_status_icon.dart';
import 'widgets/desktop_outline_toolbar.dart';
import 'widgets/desktop_quick_input_bar.dart';
import 'widgets/mobile_workspace_app_bar.dart';
import 'widgets/mobile_quick_input_bar.dart';
import 'widgets/mobile_outline_toolbar.dart';

/// 工作台页面
class WorkspacePage extends StatelessWidget {
  // 书籍ID，从书架传过来
  final String bookId;

  // 主窗口ID（用于向主窗口发送消息）
  final String? mainWindowId;

  // 同窗口模式下的书籍保存回调（保存章节后通知书架刷新）
  final VoidCallback? onBookSaved;

  const WorkspacePage({super.key, required this.bookId, this.mainWindowId, this.onBookSaved});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => WorkspaceProvider(),
      child: _WorkspaceContent(bookId: bookId, mainWindowId: mainWindowId, onBookSaved: onBookSaved),
    );
  }
}

// 工作台内容组件
class _WorkspaceContent extends StatefulWidget {
  // 书籍ID
  final String bookId;

  // 主窗口ID（用于向主窗口发送消息）
  final String? mainWindowId;

  // 同窗口模式下的书籍保存回调（保存章节后通知书架刷新）
  final VoidCallback? onBookSaved;

  const _WorkspaceContent({required this.bookId, this.mainWindowId, this.onBookSaved});

  @override
  State<_WorkspaceContent> createState() => _WorkspaceContentState();
}

class _WorkspaceContentState extends State<_WorkspaceContent> with WidgetsBindingObserver {
  // 上一次已知的可用宽度，避免重复更新
  double _lastKnownWidth = 0;

  // 软键盘当前是否弹出
  // 只记录显示状态而非键盘高度：键盘升降过程中内边距逐帧变化，
  // 若布局直接依赖内边距，整个工作台会在动画期间逐帧重建，导致掉帧且界面跟不上键盘
  bool _keyboardVisible = false;

  // 保存 WindowProvider 引用，便于在 dispose 中安全清空回调
  // dispose 阶段 widget 已从树中移除，不能再通过 context.read 获取 Provider
  WindowProvider? _windowProvider;

  // 关闭是否已确认并完成收尾
  // 主窗口退出流程会先请求本窗口确认关闭，随后窗口自身关闭时不应再弹窗、再收尾
  bool _closeConfirmed = false;

  // 移动端右抽屉的 Scaffold 控制器，用于将右侧面板状态同步到抽屉开合
  final GlobalKey<ScaffoldState> _mobileScaffoldKey = GlobalKey<ScaffoldState>();

  // 移动端右抽屉是否已完成首次状态同步
  // 首次同步只校正面板状态，不自动弹出抽屉
  bool _mobileRightDrawerSynced = false;

  // 移动端目录浮动卡片是否打开，用于同步顶部目录入口的选中高亮
  bool _isMobileContentsCardOpen = false;

  // 移动端右侧面板浮动卡片是否打开：驱动返回键收起与关闭后的状态回写
  bool _isMobileRightPanelCardOpen = false;

  // 卡片正在异步弹出，避免同一帧内重复打开
  bool _isMobileRightPanelCardOpening = false;

  // 编辑区卡片的缓存实例及构建依据
  // 键盘弹出动画期间，Scaffold 会逐帧缩小 body 的可用高度并触发 LayoutBuilder 重建，
  // 复用同一份实例可让框架只重新布局编辑区，而不重建整棵编辑器子树
  Widget? _cachedEditorCard;
  bool _cachedEditorCardHideTabBar = false;
  bool _cachedEditorCardIsFullscreen = false;
  Color? _cachedEditorCardSurface;

  // 移动端左侧目录抽屉占屏幕宽度的比例
  static const double _mobileDrawerWidthFactor = 0.75;

  // 移动端右侧面板抽屉占屏幕宽度的比例
  static const double _mobileRightDrawerWidthFactor = 0.75;

  // 移动端抽屉的浮动边距：与工具卡片的 screenMargin 完全一致（16）
  static const double _mobileDrawerFloatMargin = 16;

  // 移动端抽屉的圆角半径：与工具卡片 Material 的 borderRadius 完全一致（18）
  static const double _mobileDrawerOuterRadius = 18;

  // 移动端抽屉的材质抬升高度：与工具卡片 Material 的 elevation 完全一致（8）
  static const double _mobileDrawerElevation = 8;

  // 注册到焦点管理器的按键提前拦截回调
  // 保存同一份引用，便于在 dispose 时精确移除
  late final KeyEventResult Function(KeyEvent) _earlyKeyHandler = _handleEarlyKeyEvent;

  @override
  void initState() {
    super.initState();
    // 监听窗口度量变化，仅用于跟踪软键盘的显示状态
    WidgetsBinding.instance.addObserver(this);
    // 底部信息栏的显示开关变化需要即时应用于布局
    SettingsService.instance.addListener(_onSettingsChanged);
    // 全屏模式下的退出按键需在焦点分发前拦截
    // 编辑器内部绑定了 ESC 快捷键并在获取焦点时消费该按键，
    // 只有在分发前处理，才能保证正文或大纲编辑器聚焦时 ESC 依然有效
    FocusManager.instance.addEarlyKeyEventHandler(_earlyKeyHandler);
    // 初始化工作台数据
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final workspaceProvider = context.read<WorkspaceProvider>();
      _windowProvider = context.read<WindowProvider>();

      unawaited(
        workspaceProvider
            .initialize(
              widget.bookId,
              mainWindowId: widget.mainWindowId,
              onBookSaved: widget.onBookSaved,
            )
            .then((_) => _openSmokeTestChapterIfNeeded(workspaceProvider)),
      );

      // 关闭前的确认与收尾：检查未保存内容，保存光标位置与标签页会话后清空标签页
      // 已确认过时直接放行，避免主窗口退出流程与窗口自身关闭流程重复弹窗、重复收尾
      Future<bool> confirmCloseAndCleanup() async {
        if (_closeConfirmed) return true;

        // 关闭窗口前检查未保存内容，让用户选择保存/不保存/取消
        // 选择"保存"会保存所有未保存的标签页；选择"取消"则中止关闭流程
        final shouldClose = await TabCloseGuard.confirmCloseWindow(
          context: context,
          provider: workspaceProvider,
        );
        if (!shouldClose) return false;

        // 保存所有的光标位置
        await workspaceProvider.saveAllCursorPositions();
        // 保存标签页会话，供下次打开作品时恢复
        await workspaceProvider.saveTabSession();
        // 清空所有标签页
        workspaceProvider.closeAllTabs();
        _closeConfirmed = true;
        return true; // 允许关闭
      }

      // 设置窗口关闭前的清理回调
      _windowProvider!.onBeforeClose = confirmCloseAndCleanup;

      // 设置主窗口请求关闭时的回调：主窗口退出时先请求本窗口确认，再关闭本窗口
      MultiWindowService.instance.onRequestClose = confirmCloseAndCleanup;

      // 注册菜单栏入口的离开确认回调
      TrayService.instance.onLeaveWorkspaceBeforeNavigate = () => _confirmBeforeLeaving(
        title: '返回书架',
        descriptionTemplate: '有 {n} 个标签页的修改尚未保存，是否在返回前保存？',
      );

      // 设置从最大化恢复时的回调
      // 在窗口恢复前将边栏宽度调整到恢复后窗口的安全范围内，避免溢出
      _windowProvider!.onBeforeUnmaximize = () async {
        final cache = WindowCacheService.instance;
        final restoredWidth = _windowProvider!.windowType == WindowType.workspace
            ? cache.workspaceWindowSize.width
            : cache.mainWindowSize.width;
        workspaceProvider.clampSidebarsToWidth(restoredWidth);
      };

      // 设置最大化完成后的回调
      // 窗口最大化会使编辑区失去输入焦点，此处将焦点归还给当前标签页的正文编辑器
      _windowProvider!.onAfterMaximize = () async {
        workspaceProvider.requestEditorFocus();
      };

      // 设置从最大化恢复完成后的回调
      // 恢复过程中编辑区同样会失去输入焦点，此处将焦点归还给当前标签页的正文编辑器
      _windowProvider!.onAfterUnmaximize = () async {
        workspaceProvider.requestEditorFocus();
      };
    });
  }

  /// CI 冒烟测试：进入工作台后打开第一章
  ///
  /// 冒烟环境是全新数据库，没有可恢复的标签页会话，工作台会停在空态，
  /// 截图里看不到编辑区与常驻工具条。仅当 QUICKWRITE_SMOKE_TEST=1 时
  /// 新建并打开一个章节，让截图覆盖编辑态布局；正常启动不受影响。
  Future<void> _openSmokeTestChapterIfNeeded(WorkspaceProvider provider) async {
    if (Platform.environment['QUICKWRITE_SMOKE_TEST'] != '1') return;
    if (!mounted || provider.currentTab != null) return;
    final chapter = await provider.addChapter(title: '第一章 冒烟');
    if (chapter == null || !mounted) return;
    provider.openTab(
      EditorTab(
        id: chapter.uuid,
        title: chapter.title,
        type: EditorTabType.chapter,
      ),
    );
    // 冒烟测试下展开右侧设置面板，便于截图核验桌面端设置项
    if (PlatformCapabilities.isMobile) return;
    if (!provider.isRightSidebarExpanded ||
        provider.rightSidebarType != RightSidebarType.other) {
      provider.toggleRightSidebar(RightSidebarType.other);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 挂载或窗口尺寸变化时同步键盘显示状态
    _keyboardVisible = View.of(context).viewInsets.bottom > 0;
    // 监听窗口宽度变化，更新可用宽度并自动调整边栏
    // 仅依赖尺寸一项，键盘内边距变化不会触发本页面重建
    final availableWidth = MediaQuery.sizeOf(context).width;
    if (_lastKnownWidth != availableWidth) {
      _lastKnownWidth = availableWidth;
      // 延迟到当前 build 帧结束后再更新，避免在 build 阶段调用 notifyListeners 导致报错
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<WorkspaceProvider>().updateAvailableWidth(availableWidth);
        }
      });
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    // 工作台布局只在移动端跟踪软键盘
    if (!PlatformCapabilities.isMobile) return;
    // 度量变化当帧布局尚未完成，键盘高度需等布局结束后读取
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final bool isVisible = View.of(context).viewInsets.bottom > 0;
      // 仅在显示状态切换时重建，键盘动画期间的连续变化被合并掉
      if (isVisible != _keyboardVisible) {
        setState(() => _keyboardVisible = isVisible);
      }
    });
  }

  @override
  void dispose() {
    SettingsService.instance.removeListener(_onSettingsChanged);
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_earlyKeyHandler);
    // 使用 initState 中保存的引用清空回调，避免在 dispose 中使用已失效的 context
    // 同窗口模式下从工作台返回书架时，WorkspacePage 会被卸载，
    // 若不清空 onBeforeClose，下次关闭主窗口时会因使用失效的 context 而报错
    _windowProvider?.onBeforeClose = null;
    _windowProvider?.onBeforeUnmaximize = null;
    _windowProvider?.onAfterMaximize = null;
    _windowProvider?.onAfterUnmaximize = null;
    MultiWindowService.instance.onRequestClose = null;
    // 清空菜单栏入口的确认回调，避免持有失效 context
    TrayService.instance.onLeaveWorkspaceBeforeNavigate = null;
    super.dispose();
  }

  /// 设置变化后重建，用于即时应用底部信息栏的显示开关
  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // 移动端采用编辑区全屏 + 左右抽屉的布局
    if (PlatformCapabilities.isMobile) {
      return _buildMobileLayout(context);
    }

    final bool isEditorFullscreen =
        context.select<WorkspaceProvider, bool>((provider) => provider.isEditorFullscreen);

    // 桌面端在工作台外层统一响应全屏快捷键，焦点位于正文或大纲编辑器时均可触发
    // ESC 退出全屏由提前拦截回调处理，编辑器会消费该按键，此处不再重复绑定
    return CallbackShortcuts(
      bindings: {
        // F11 切换编辑区全屏
        const SingleActivator(LogicalKeyboardKey.f11, includeRepeats: false): _toggleEditorFullscreen,
        // macOS 键盘没有可用的 F11，改用 Command+Shift+F 切换编辑区全屏
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true, shift: true, includeRepeats: false):
            _toggleEditorFullscreen,
        // Ctrl+Shift+U 打开插入符号面板，macOS 使用 Command 键
        const SingleActivator(LogicalKeyboardKey.keyU, control: true, shift: true, includeRepeats: false):
            _openSymbolPanel,
        const SingleActivator(LogicalKeyboardKey.keyU, meta: true, shift: true, includeRepeats: false):
            _openSymbolPanel,
        // Ctrl+Shift+P 打开快捷短语面板
        const SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true, includeRepeats: false):
            _openQuickPhrasePanel,
        const SingleActivator(LogicalKeyboardKey.keyP, meta: true, shift: true, includeRepeats: false):
            _openQuickPhrasePanel,
        // Ctrl+Shift+R 进入当前章节的阅读模式
        const SingleActivator(LogicalKeyboardKey.keyR, control: true, shift: true, includeRepeats: false):
            _openReadingModePanel,
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true, shift: true, includeRepeats: false):
            _openReadingModePanel,
      },
      child: _buildDesktopLayout(context, isEditorFullscreen: isEditorFullscreen),
    );
  }

  /// 打开插入符号面板（桌面端快捷键 Ctrl/⌘+Shift+U）
  void _openSymbolPanel() {
    showQuickSymbolPanel(context);
  }

  /// 打开快捷短语面板（桌面端快捷键 Ctrl/⌘+Shift+P）
  void _openQuickPhrasePanel() {
    showQuickPhrasePanel(context);
  }

  /// 进入当前章节的阅读模式（桌面端快捷键 Ctrl/⌘+Shift+R）
  void _openReadingModePanel() {
    openReadingModeForChapter(context, context.read<WorkspaceProvider>());
  }

  /// 在焦点分发前拦截按键
  ///
  /// 仅处理全屏模式下的 ESC，用于退出编辑区全屏；其余按键交回正常分发流程
  KeyEventResult _handleEarlyKeyEvent(KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    // 只响应按下与长按重复，抬起事件不影响退出逻辑
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;

    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    if (!provider.isEditorFullscreen) return KeyEventResult.ignored;

    _toggleEditorFullscreen();
    return KeyEventResult.handled;
  }

  /// 切换编辑区全屏模式
  void _toggleEditorFullscreen() {
    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    _setEditorFullscreen(!provider.isEditorFullscreen);
  }

  /// 设置编辑区全屏模式
  ///
  /// 界面元素隐藏与系统窗口全屏同步切换，使编辑区铺满整个屏幕
  void _setEditorFullscreen(bool fullscreen) {
    context.read<WorkspaceProvider>().setEditorFullscreen(fullscreen);
    context.read<WindowProvider>().setFullScreen(fullscreen);

    // 进入全屏后界面元素全部隐藏，通过浮动提示告知退出方式
    if (fullscreen) {
      SnackBarService.show(context, '已进入全屏，按 Esc 或 $editorFullscreenShortcutKeys 退出');
    }
  }

  /// 构建桌面端布局：标题栏 + 顶部工具栏 + 左右侧边栏 + 底部状态栏
  ///
  /// 编辑区全屏模式下其余界面元素通过 Offstage 隐藏，
  /// 保持控件树结构不变，避免编辑区在切换全屏时被重建而丢失编辑状态
  Widget _buildDesktopLayout(BuildContext context, {required bool isEditorFullscreen}) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
      // 全屏时使用零高度占位替代标题栏，保证 Scaffold 子级结构稳定
      appBar: isEditorFullscreen
          ? const PreferredSize(preferredSize: Size.zero, child: SizedBox.shrink())
          : _workspaceTitleBar(context),
      body: Column(
        children: [
          // 顶部工具栏（与标题栏视觉一体）
          Offstage(offstage: isEditorFullscreen, child: const WorkspaceToolbar()),

          // 主要内容区域
          Expanded(
            child: Stack(
              children: [
                // 底层布局
                Row(
                  children: [
                    // 左侧边栏（章节目录 + 设定）
                    Offstage(offstage: isEditorFullscreen, child: const LeftSidebar()),

                    // 中间编辑区（多标签页），全屏模式下收起标签页栏并铺满整窗
                    Expanded(
                      child: _buildEditorCard(
                        context,
                        hideTabBar: isEditorFullscreen,
                        isFullscreen: isEditorFullscreen,
                      ),
                    ),

                    // 右侧边栏（属性面板）
                    Offstage(offstage: isEditorFullscreen, child: const RightSidebar()),
                  ],
                ),

                // 左侧边栏拖拽分隔条（浮层，不占用布局空间）
                // 仅在左侧边栏展开时显示
                // 定位：控制器中心对齐侧边栏边缘
                if (!isEditorFullscreen && context.watch<WorkspaceProvider>().isLeftSidebarExpanded)
                  Positioned(
                    left: context.watch<WorkspaceProvider>().leftSidebarWidth,
                    top: 0,
                    bottom: 0,
                    child: ResizableDivider(
                      direction: ResizeDirection.left,
                      getCurrentWidth: () => context.read<WorkspaceProvider>().leftSidebarWidth,
                      onWidthChanged: (width) {
                        context.read<WorkspaceProvider>().setLeftSidebarWidth(width);
                      },
                    ),
                  ),

                // 右侧边栏拖拽分隔条（浮层，不占用布局空间）
                // 定位：控制器中心对齐侧边栏边缘
                if (!isEditorFullscreen && context.watch<WorkspaceProvider>().isRightSidebarExpanded)
                  Positioned(
                    right: context.watch<WorkspaceProvider>().rightSidebarWidth,
                    top: 0,
                    bottom: 0,
                    child: ResizableDivider(
                      direction: ResizeDirection.right,
                      getCurrentWidth: () => context.read<WorkspaceProvider>().rightSidebarWidth,
                      onWidthChanged: (width) {
                        context.read<WorkspaceProvider>().setRightSidebarWidth(width);
                      },
                    ),
                  ),

                // 左侧边栏收起时的展开按钮（贴边长按钮）
                if (!isEditorFullscreen && !context.watch<WorkspaceProvider>().isLeftSidebarExpanded)
                  _buildLeftSidebarExpandButton(context),
              ],
            ),
          ),

          // 底部状态栏（紧凑卡片样式，可在「其他设置」中关闭）
          if (SettingsService.instance.bottomStatusBarEnabled)
            Offstage(offstage: isEditorFullscreen, child: _buildBottomStatusBar(context)),
        ],
      ),
    );
  }

  /// 在顶部操作栏下方弹出移动端目录浮动卡片
  ///
  /// 目录不再以整高抽屉滑出，改为与工具卡片、格式设置卡片同款的自定义浮动卡片：
  /// 卡片贴在顶部操作栏下方、左侧留 16 的浮动边距，surface 底色 + elevation 8 + 18 圆角；
  /// 遮罩透明使正文保持可见，点击卡片之外的区域仅关闭卡片，收起后把光标还给编辑器
  Future<void> _openMobileContentsCard() async {
    if (_isMobileContentsCardOpen) return;

    // 弹窗路由不在工作台 Provider 之下，先取出目录依赖的状态，在卡片内重新提供
    final workspaceProvider = context.read<WorkspaceProvider>();
    final colorScheme = Theme.of(context).colorScheme;
    final screenSize = MediaQuery.sizeOf(context);
    // 顶部系统状态栏高度取窗口视图的原始内边距，避免键盘开合引起卡片位置跳动
    final topInset = View.of(context).padding.top / View.of(context).devicePixelRatio;
    // 卡片顶端对齐顶部操作栏下边缘，留 8 的呼吸距离
    final cardTop = topInset + MobileWorkspaceAppBar.contentHeight + 8;
    // 宽度沿用目录占屏 75% 的观感，同时保证左右各留 16 的浮动边距
    final cardWidth = math.min(
      screenSize.width * _mobileDrawerWidthFactor,
      screenSize.width - _mobileDrawerFloatMargin * 2,
    );
    // 高度取顶栏以下的剩余空间，内容超出时由面板内部滚动
    final cardHeight = math.max(200.0, screenSize.height - cardTop - _mobileDrawerFloatMargin);

    setState(() => _isMobileContentsCardOpen = true);
    await showGeneralDialog<void>(
      transitionDuration: Duration.zero,
      context: context,
      barrierDismissible: true,
      // 与格式设置卡片一致：遮罩全透明，层次由卡片底色与投影表达
      barrierColor: Colors.transparent,
      barrierLabel: '关闭目录',
      pageBuilder: (dialogContext, _, _) => Stack(
        children: [
          Positioned(
            left: _mobileDrawerFloatMargin,
            top: cardTop,
            width: cardWidth,
            height: cardHeight,
            child: Material(
              color: colorScheme.surface,
              elevation: _mobileDrawerElevation,
              borderRadius: BorderRadius.circular(_mobileDrawerOuterRadius),
              clipBehavior: Clip.antiAlias,
              // 卡片内容加绘制隔离：开合只改变浮层位置，无需重绘目录列表
              child: RepaintBoundary(
                child: ChangeNotifierProvider<WorkspaceProvider>.value(
                  value: workspaceProvider,
                  // 向下提供关闭通道，面板里「打开章节后收起目录」仍能生效
                  child: MobileContentsCardScope(
                    onClose: () => Navigator.of(dialogContext).pop(),
                    child: const LeftSidebar(forceExpanded: true),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _isMobileContentsCardOpen = false);
    // 卡片收起后把光标还给编辑器：翻目录会打断输入，关闭后应能直接继续写
    context.read<WorkspaceProvider>().restoreEditorFocus();
  }

  /// 在右侧弹出属性与工具面板的浮动卡片
  ///
  /// 与目录卡片同一套形态：贴在顶部操作栏下方、右侧留 16 的浮动边距，
  /// surface 底色 + elevation 8 + 18 圆角；遮罩透明，点击卡片之外仅收起面板。
  /// 面板内的关闭按钮仍然只调用 provider.closeRightSidebar()，
  /// 由卡片内的监听翻译成一次弹窗关闭，避免面板状态与浮层脱节。
  Future<void> _openMobileRightPanelCard() async {
    if (_isMobileRightPanelCardOpen || _isMobileRightPanelCardOpening) return;
    _isMobileRightPanelCardOpening = true;

    // 弹窗路由不在工作台 Provider 之下，先取出面板依赖的状态，在卡片内重新提供
    final WorkspaceProvider workspaceProvider = context.read<WorkspaceProvider>();
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Size screenSize = MediaQuery.sizeOf(context);
    // 顶部系统状态栏高度取窗口视图的原始内边距，避免键盘开合引起卡片位置跳动
    final double topInset = View.of(context).padding.top / View.of(context).devicePixelRatio;
    // 卡片顶端对齐顶部操作栏下边缘，留 8 的呼吸距离
    final double cardTop = topInset + MobileWorkspaceAppBar.contentHeight + 8;
    // 宽度沿用面板占屏 75% 的观感，同时保证左右各留 16 的浮动边距
    final double cardWidth = math.min(
      screenSize.width * _mobileRightDrawerWidthFactor,
      screenSize.width - _mobileDrawerFloatMargin * 2,
    );
    // 高度取顶栏以下的剩余空间，内容超出时由面板内部滚动
    final double cardHeight = math.max(200.0, screenSize.height - cardTop - _mobileDrawerFloatMargin);
    // 卡片靠右对齐，与目录卡片形成左右对称的浮动边距
    final double cardLeft = screenSize.width - _mobileDrawerFloatMargin - cardWidth;

    if (!workspaceProvider.isRightSidebarExpanded) {
      workspaceProvider.openRightSidebar(workspaceProvider.rightSidebarType);
    }
    setState(() => _isMobileRightPanelCardOpen = true);
    await showGeneralDialog<void>(
      transitionDuration: Duration.zero,
      context: context,
      barrierDismissible: true,
      // 与目录卡片一致：遮罩全透明，层次由卡片底色与投影表达
      barrierColor: Colors.transparent,
      barrierLabel: '关闭面板',
      pageBuilder: (dialogContext, _, _) => Stack(
        children: [
          Positioned(
            left: cardLeft,
            top: cardTop,
            width: cardWidth,
            height: cardHeight,
            child: Material(
              color: colorScheme.surface,
              elevation: _mobileDrawerElevation,
              borderRadius: BorderRadius.circular(_mobileDrawerOuterRadius),
              clipBehavior: Clip.antiAlias,
              // 卡片内容加绘制隔离：开合只改变浮层位置，无需重绘面板列表
              child: RepaintBoundary(
                child: ChangeNotifierProvider<WorkspaceProvider>.value(
                  value: workspaceProvider,
                  child: ListenableBuilder(
                    listenable: workspaceProvider,
                    // 面板内的关闭按钮只改 Provider 状态，这里据此收起浮层
                    builder: (BuildContext context, Widget? child) {
                      if (!workspaceProvider.isRightSidebarExpanded) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!dialogContext.mounted) return;
                          if (!_isMobileRightPanelCardOpen) return;
                          Navigator.of(dialogContext).pop();
                        });
                      }
                      return child ?? const SizedBox.shrink();
                    },
                    child: const RightSidebar(forceExpanded: true),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    _isMobileRightPanelCardOpening = false;
    if (!mounted) return;
    setState(() => _isMobileRightPanelCardOpen = false);
    // 遮罩点击与系统返回只收起浮层，面板状态需要在这里同步归零
    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    if (provider.isRightSidebarExpanded) provider.closeRightSidebar();
    // 面板收起后把光标还给编辑器，关闭面板后可继续写作
    provider.restoreEditorFocus();
  }

  /// 构建移动端布局：编辑区全屏，目录以浮动卡片弹出，属性面板收纳为右侧抽屉
  Widget _buildMobileLayout(BuildContext context) {
    final workspaceProvider = context.watch<WorkspaceProvider>();
    final colorScheme = Theme.of(context).colorScheme;
    // 右侧面板的开合与右抽屉保持同步
    _scheduleMobileRightPanelCard(workspaceProvider.isRightSidebarExpanded);

    // 横屏且输入法弹出时进入沉浸编辑：顶部操作栏与标签页栏一并收起，
    // 避免两层固定栏与键盘上方的工具栏互相挤压，同时让正文可见区域最大化；
    // 键盘收起后两层固定栏自动恢复
    final bool immersiveEditing = MediaQuery.orientationOf(context) == Orientation.landscape && _keyboardVisible;

    // 顶部系统状态栏高度：取窗口视图的原始内边距，
    // 避免依赖会随键盘升降变化的应用内边距而触发重建
    final double topInset = View.of(context).padding.top / View.of(context).devicePixelRatio;

    return PopScope(
      // 拦截系统返回键，交由 _handleMobileBack 处理，避免直接退出应用
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleMobileBack();
      },
      child: Scaffold(
        key: _mobileScaffoldKey,
        backgroundColor: colorScheme.secondaryContainer,
        // 左侧目录与右侧属性/工具面板都已改为浮动卡片，不再有抽屉滑出，
        // 遮罩保持透明：层次由卡片底色与投影表达，正文始终可见
        drawerScrimColor: Colors.transparent,
        // 常规状态下应用界面延伸到系统状态栏后方，由顶部操作栏自行避让系统状态栏；
        // 沉浸编辑时顶部操作栏已收起，改由下方 AnimatedPadding 避让，避免正文被系统状态栏压住。
        // 底部间距交由下方状态栏自行避让系统导航栏，此处不再重复避让
        body: SafeArea(
          top: false,
          bottom: false,
          // 正文区域加绘制隔离：抽屉滑出与收回期间正文保持静止，可直接复用已缓存的图层
          child: RepaintBoundary(
            // 屏蔽键盘内边距对子树的影响，避免整个编辑区在键盘动画期间逐帧重建
            child: _KeyboardStableMediaQuery(
              child: AnimatedPadding(
                // 沉浸编辑时补上系统状态栏高度，与顶部操作栏的收起动画同步，全程无跳动
                duration: Duration.zero,
                curve: Curves.easeOut,
                padding: EdgeInsets.only(top: immersiveEditing ? topInset : 0),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // 键盘上方工具栏可占用的最大高度：扣除顶部操作栏（含其状态栏安全区）后的剩余高度。
                    // 沉浸编辑时顶部操作栏已收起，无需扣减；横屏等纵向空间紧张的场景下
                    // 工具栏会被压缩到该上限内，保证整列布局不溢出
                    final double chromeHeight =
                        immersiveEditing ? 0.0 : MobileWorkspaceAppBar.contentHeight + topInset;
                    final double barsMaxHeight = math.max(0.0, constraints.maxHeight - chromeHeight);

                    return Column(
                      children: [
                        // 顶部操作栏（自定义，不占用 Scaffold 的 appBar 槽位）
                        // 移动端横屏输入法弹出时收起，把纵向空间全部让给编辑区；
                        // 占满整宽由外层 SizedBox 保证，使收起/恢复动画只发生在纵向
                        SizedBox(
                          width: double.infinity,
                          child: AnimatedSize(
                            duration: Duration.zero,
                            curve: Curves.easeOut,
                            alignment: Alignment.topCenter,
                            child: immersiveEditing
                                ? const SizedBox.shrink()
                                // 监听专用的历史状态通知器，仅刷新撤销/恢复按钮的禁用态
                                // 槽位图标需要反映标签的打开/切换/未保存状态，故一并监听工作台状态
                                : ListenableBuilder(
                                    listenable: Listenable.merge([
                                      workspaceProvider.editHistoryNotifier,
                                      workspaceProvider,
                                    ]),
                                    builder: (context, _) {
                                      final chapterTab = workspaceProvider.chapterSlotTab;
                                      final settingTab = workspaceProvider.settingSlotTab;
                                      final currentTab = workspaceProvider.currentTab;

                                      return MobileWorkspaceAppBar(
                                        onBack: _handleBackToShelf,
                                        onUndo: workspaceProvider.undo,
                                        onRedo: workspaceProvider.redo,
                                        canUndo: workspaceProvider.canUndo,
                                        canRedo: workspaceProvider.canRedo,
                                        onContents: _openMobileContentsCard,
                                        isContentsSelected: _isMobileContentsCardOpen,
                                        // 章节槽位（含章节历史备份预览）
                                        chapterSlot: chapterTab == null
                                            ? null
                                            : (
                                                title: chapterTab.title,
                                                isActive: currentTab?.id == chapterTab.id,
                                                isModified: chapterTab.isModified,
                                              ),
                                        // 设定位（含设定项历史备份预览）
                                        settingSlot: settingTab == null
                                            ? null
                                            : (
                                                title: settingTab.title,
                                                isActive: currentTab?.id == settingTab.id,
                                                isModified: settingTab.isModified,
                                              ),
                                        onSwitchChapter: chapterTab == null
                                            ? null
                                            : () => workspaceProvider.switchToTabById(chapterTab.id),
                                        onSwitchSetting: settingTab == null
                                            ? null
                                            : () => workspaceProvider.switchToTabById(settingTab.id),
                                        // 关闭前先把未保存内容落盘，避免隐藏标签栏后关掉就丢稿
                                        onCloseChapter: chapterTab == null
                                            ? null
                                            : () => workspaceProvider.closeTabWithFlush(chapterTab.id),
                                        onCloseSetting: settingTab == null
                                            ? null
                                            : () => workspaceProvider.closeTabWithFlush(settingTab.id),
                                      );
                                    },
                                  ),
                          ),
                        ),

                        // 编辑区占满剩余空间（移动端标签栏已隐藏，标签切换与关闭交由顶栏槽位图标）
                        Expanded(child: _buildEditorCard(context, hideTabBar: true)),

                        // 键盘上方的快捷输入栏（键盘弹出时显示）
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: barsMaxHeight),
                          child: const MobileQuickInputBar(),
                        ),

                        // 键盘上方的大纲编辑器工具栏（键盘弹出或节点批量选择模式下显示）
                        // 与快捷输入栏分属不同类型的标签页，同一时刻只会显示其中一个
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: barsMaxHeight),
                          child: const MobileOutlineToolbar(),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),

        // 底部状态栏（精简信息，仅保留保存状态与字数）
        // 固定在屏幕底部，键盘弹出时由输入法直接覆盖，不随输入法上移
        // 底部信息栏可在「其他设置」中关闭
        bottomNavigationBar: SettingsService.instance.bottomStatusBarEnabled
            ? SafeArea(
                top: false,
                child: _buildMobileBottomStatusBar(context),
              )
            : null,
      ),
    );
  }

  /// 右侧面板展开状态变化时弹出浮动卡片
  ///
  /// 工具栏按钮、快捷键与面板内的关闭按钮都只改 Provider 状态，
  /// 这里把「状态为展开但卡片尚未打开」翻译成一次卡片弹出；
  /// 关闭方向交给卡片内部的监听处理，避免与弹窗自身的收起重复。
  void _scheduleMobileRightPanelCard(bool expanded) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      // 首次同步：进入工作台时不自动弹出面板，
      // 把从缓存恢复的展开状态归零，使其与关闭状态的卡片保持一致
      if (!_mobileRightDrawerSynced) {
        _mobileRightDrawerSynced = true;
        if (expanded) context.read<WorkspaceProvider>().closeRightSidebar();
        return;
      }

      if (!expanded) return;
      if (_isMobileRightPanelCardOpen || _isMobileRightPanelCardOpening) return;
      unawaited(_openMobileRightPanelCard());
    });
  }

  /// 构建编辑器卡片
  ///
  /// [hideTabBar] 为 true 时收起编辑区内部的标签页栏（移动端始终收起，改由顶栏槽位图标切换）
  /// [isFullscreen] 为 true 时为编辑区全屏模式，卡片铺满整窗且不保留外边距与圆角
  Widget _buildEditorCard(BuildContext context, {bool hideTabBar = false, bool isFullscreen = false}) {
    final Color surface = Theme.of(context).colorScheme.surface;
    // 移动端与全屏模式都让编辑区铺满可用区域：不保留外边距与圆角。
    // 原左右外边距为 left 2 / right 4，在深色主题下会露出父级底色，
    // 且左右宽度不等，视觉上右侧缝隙约为左侧两倍。
    final bool fillArea = isFullscreen || PlatformCapabilities.isMobile;

    // 构建依据未变时复用上一次的实例，使父级因约束变化重建时不连带重建编辑器子树
    if (_cachedEditorCard != null &&
        _cachedEditorCardHideTabBar == hideTabBar &&
        _cachedEditorCardIsFullscreen == isFullscreen &&
        _cachedEditorCardSurface == surface) {
      return _cachedEditorCard!;
    }
    _cachedEditorCardHideTabBar = hideTabBar;
    _cachedEditorCardIsFullscreen = isFullscreen;
    _cachedEditorCardSurface = surface;

    return _cachedEditorCard = Container(
      margin: fillArea ? EdgeInsets.zero : const EdgeInsets.only(left: 2, right: 4, top: 2, bottom: 2),
      decoration: BoxDecoration(
        color: surface,
        // 铺满时不保留圆角，否则四角会透出父级底色
        borderRadius: fillArea ? null : BorderRadius.circular(6),
      ),
      // 裁剪子组件，确保圆角生效
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // 桌面端大纲工具条：节点层级、字形样式与插入操作的可视化入口
          // 内部按平台与标签页类型自判，非桌面端或非大纲页时为零高度
          const DesktopOutlineToolbar(),
          Expanded(child: EditorContainer(hideTabBar: hideTabBar)),
          // 桌面端正文常驻快捷符号条：对应移动端键盘上方的快捷输入栏
          // 内部按平台、开关与标签页类型自判，不满足时为零高度
          const DesktopQuickInputBar(),
        ],
      ),
    );
  }

  /// 构建左侧边栏展开按钮（贴边按钮）
  /// 当左侧边栏收起时显示在左侧边缘，点击后展开左侧边栏并隐藏此按钮
  Widget _buildLeftSidebarExpandButton(BuildContext context) {
    return const Positioned(left: 0, top: 0, bottom: 0, child: Center(child: LeftSidebarExpandButton()));
  }

  /// 构建底部状态栏（桌面端）
  Widget _buildBottomStatusBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final workspaceProvider = context.watch<WorkspaceProvider>();
    final currentTab = workspaceProvider.currentTab;

    return Container(
      height: 28,
      margin: const EdgeInsets.fromLTRB(2, 0, 2, 2),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: colorScheme.surface, borderRadius: BorderRadius.circular(6)),
      child: Row(
        children: [
          // 左侧：当前文件信息（实时同步开启时图标反映云同步状态，整块信息悬停显示状态说明）
          // 自动保存完成后全局不再通知，这里单独监听保存状态通知器刷新
          ListenableBuilder(
            listenable: workspaceProvider.tabSavedStateNotifier,
            builder: (context, _) => CloudSyncStatusTooltip(
              hasPendingLocalEdits: currentTab?.isModified ?? false,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CloudSyncStatusIcon(size: 14, hasPendingLocalEdits: currentTab?.isModified ?? false),
                  const SizedBox(width: 6),
                  Text(currentTab?.title ?? '未打开文件', style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),

          const Spacer(),

          // 大纲标签页额外显示主题数，正文标签页仅显示字数
          if (currentTab?.usesOutlineEditor ?? false) ...[
            // 监听专用的字数通知器，主题数变化时仅重建此区域
            ListenableBuilder(
              listenable: workspaceProvider.wordCountNotifier,
              builder: (context, _) {
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.account_tree_outlined, size: 14),
                      const SizedBox(width: 4),
                      Text('主题：${currentTab?.topicCount ?? 0}', style: context.bodySmall),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(width: 16),
          ],

          // 字数统计
          _buildWordCountIndicator(context, workspaceProvider, currentTab),

          const SizedBox(width: 16),

          // 右侧：保存状态信息
          _buildSaveStatusIndicator(context, colorScheme, workspaceProvider, currentTab),

          const SizedBox(width: 12),

          // 最右侧：全屏切换按钮
          _buildFullScreenButton(context),
        ],
      ),
    );
  }

  /// 构建底部状态栏（移动端）
  ///
  /// 精简信息以防窄屏溢出：左侧显示当前文件信息（最多占状态栏一半宽度），
  /// 右侧保留主题数与字数统计
  Widget _buildMobileBottomStatusBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final workspaceProvider = context.watch<WorkspaceProvider>();
    final currentTab = workspaceProvider.currentTab;

    return Container(
      height: 28,
      margin: const EdgeInsets.fromLTRB(2, 0, 2, 2),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: colorScheme.surface, borderRadius: BorderRadius.circular(6)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 左侧文件信息最多占用状态栏一半宽度，剩余空间留给右侧统计
          final double halfWidth = constraints.maxWidth / 2;

          return Row(
            children: [
              // 左侧：当前文件信息（实时同步开启时图标反映云同步状态，过长时省略号截断，整块信息悬停显示状态说明）
              Expanded(
                // 自动保存完成后全局不再通知，这里单独监听保存状态通知器刷新
                child: ListenableBuilder(
                  listenable: workspaceProvider.tabSavedStateNotifier,
                  builder: (context, _) => CloudSyncStatusTooltip(
                    hasPendingLocalEdits: currentTab?.isModified ?? false,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: halfWidth),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CloudSyncStatusIcon(
                              size: 14,
                              hasPendingLocalEdits: currentTab?.isModified ?? false,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                currentTab?.title ?? '未打开文件',
                                style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 12),

              // 大纲标签页额外显示主题数，正文标签页仅显示字数
              if (currentTab?.usesOutlineEditor ?? false) ...[
                // 监听专用的字数通知器，主题数变化时仅重建此区域
                ListenableBuilder(
                  listenable: workspaceProvider.wordCountNotifier,
                  builder: (context, _) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.account_tree_outlined, size: 14),
                      const SizedBox(width: 4),
                      Text('主题：${currentTab?.topicCount ?? 0}', style: context.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
              ],

              // 右侧：字数统计
              _buildWordCountIndicator(context, workspaceProvider, currentTab),
            ],
          );
        },
      ),
    );
  }

  /// 构建全屏切换按钮
  ///
  /// 图标随编辑区全屏状态切换，点击切换编辑区全屏模式
  Widget _buildFullScreenButton(BuildContext context) {
    final bool isEditorFullscreen = context.select<WorkspaceProvider, bool>((provider) => provider.isEditorFullscreen);
    final colorScheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: isEditorFullscreen
          ? '退出全屏（$editorFullscreenShortcutKeys / Esc）'
          : '全屏（$editorFullscreenShortcutKeys）',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleEditorFullscreen,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Padding(
            // 图标两侧留出点击余量，避免过小的点击区域难以命中
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Icon(
              isEditorFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
              size: 14,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  /// 构建保存状态指示（图标 + 文案，存在未保存修改时用错误色提示）
  ///
  /// 自动保存完成后只通过保存状态通知器局部通知，
  /// 因此这里单独监听，保证「未保存/已保存」文案始终与标签页状态一致。
  Widget _buildSaveStatusIndicator(
    BuildContext context,
    ColorScheme colorScheme,
    WorkspaceProvider provider,
    EditorTab? currentTab,
  ) {
    return ListenableBuilder(
      listenable: provider.tabSavedStateNotifier,
      builder: (context, _) {
        final isModified = currentTab?.isModified == true;
        final color = isModified ? colorScheme.error : colorScheme.onSurfaceVariant;

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.save_outlined, size: 14, color: color),
            const SizedBox(width: 4),
            Text(isModified ? '未保存' : '已保存', style: context.bodySmall?.copyWith(color: color)),
          ],
        );
      },
    );
  }

  /// 构建字数统计指示（点击可打开详细字数统计弹窗）
  ///
  /// 通过 ListenableBuilder 监听专用的字数通知器，编辑器内容变化时仅重建此区域；
  /// 内部再以 ValueListenableBuilder 监听选中字数变化，避免整个状态栏与编辑器重建
  Widget _buildWordCountIndicator(BuildContext context, WorkspaceProvider provider, EditorTab? currentTab) {
    return ListenableBuilder(
      listenable: provider.wordCountNotifier,
      builder: (context, _) {
        // 获取当前章节字数
        final currentWordCount = currentTab?.wordCount ?? 0;
        // 获取选中字数通知器（为空时直接显示总字数，无需监听）
        final selectedWordCountNotifier = currentTab?.selectedWordCountNotifier;

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => _showWordCountDialog(context, provider),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.text_fields, size: 14),
                const SizedBox(width: 4),
                if (selectedWordCountNotifier == null)
                  Text('字数：$currentWordCount 字', style: context.bodySmall)
                else
                  ValueListenableBuilder<int>(
                    valueListenable: selectedWordCountNotifier,
                    builder: (context, selectedWordCount, _) {
                      final wordCountText = selectedWordCount > 0
                          ? '字数：$selectedWordCount/$currentWordCount 字'
                          : '字数：$currentWordCount 字';
                      return Text(wordCountText, style: context.bodySmall);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 显示字数统计弹窗
  ///
  /// 小说标签页取文本控制器内容，设定项标签页没有控制器，
  /// 需从大纲节点树导出纯文本，否则点击字数不会弹出统计。
  Future<void> _showWordCountDialog(
    BuildContext context,
    WorkspaceProvider provider,
  ) async {
    final currentTab = provider.currentTab;
    if (currentTab == null) return;

    final String text;
    if (currentTab.usesOutlineEditor) {
      final state = currentTab.editorKey.currentState;
      if (state is! OutlineEditorState) return;
      text = state.serializeToText();
    } else {
      final controller = currentTab.textController;
      if (controller == null) return;
      text = controller.text;
    }

    // 获取详细字数统计（长章节在后台 isolate 计算，避免点击后界面卡顿）
    final result = await WordCountUtils.countWordsDetailAsync(text);
    if (!mounted) return;

    await showWordCountCard(
      context: context,
      result: result,
      chapterTitle: currentTab.title,
    );
    if (!mounted) return;
    // 卡片收起后把光标还给编辑器，点完统计可以接着写
    provider.restoreEditorFocus();
  }

  /// 离开前确认未保存内容并保存光标与会话；返回 false 表示取消
  Future<bool> _confirmBeforeLeaving({
    required String title,
    required String descriptionTemplate,
  }) async {
    if (!mounted) return false;
    // 在 async gap 之前捕获 provider 引用，避免跨 async gap 使用 BuildContext
    final provider = context.read<WorkspaceProvider>();
    final shouldLeave = await TabCloseGuard.confirmCloseWindow(
      context: context,
      provider: provider,
      title: title,
      descriptionTemplate: descriptionTemplate,
      saveText: '保存',
    );
    if (!shouldLeave) return false;
    await provider.saveAllCursorPositions();
    await provider.saveTabSession();
    return true;
  }

  /// 返回书架
  /// 返回前若存在未保存内容，弹窗让用户选择保存/不保存/取消
  Future<void> _handleBackToShelf() async {
    final shouldReturn = await _confirmBeforeLeaving(
      title: '返回书架',
      descriptionTemplate: '有 {n} 个标签页的修改尚未保存，是否在返回前保存？',
    );
    if (!shouldReturn || !mounted) return;

    // 返回前补齐节流窗口内尚未推送的书架刷新，
    // 保证书架上的最近编辑时间与字数立刻是最新的
    context.read<WorkspaceProvider>().flushBookshelfRefresh();

    // 移动端工作台以 push 方式打开，返回时弹出当前页面以播放反向切换动效；
    // 工作台为唯一页面时无页面可弹出，直接跳转到书架
    if (PlatformCapabilities.isMobile && context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  /// 处理移动端系统返回键
  ///
  /// 浮动卡片打开时优先收起卡片，与系统返回键的常规行为一致；
  /// 否则走与顶部返回按钮相同的流程返回书架（含未保存内容的确认）
  void _handleMobileBack() {
    // 目录卡片与右侧面板卡片都是独立弹窗路由，系统返回键会先收起它们；
    // 这里兜底处理卡片仍标记为打开的情况，避免直接退出工作台
    if (_isMobileContentsCardOpen || _isMobileRightPanelCardOpen) {
      Navigator.of(context).maybePop();
      return;
    }
    _handleBackToShelf();
  }

  /// 构建标题栏
  PreferredSizeWidget _workspaceTitleBar(BuildContext context) {
    // 判断是否在新窗口中打开（通过 WindowProvider 的窗口类型判断）
    final windowProvider = context.watch<WindowProvider>();
    final workspaceProvider = context.watch<WorkspaceProvider>();
    final isOpenInNewWindow = windowProvider.windowType == WindowType.workspace;

    // 获取书籍标题
    final bookTitle = workspaceProvider.bookTitle;

    return AppTitleBar(
      // centerTitle: true,
      title: Text('《$bookTitle》 - 正在创作', style: Theme.of(context).textTheme.bodyMedium),
      // 新窗口打开时显示静态 LOGO；否则显示可返回书架的 LOGO 按钮
      // 统一用 Center 包裹：Center 提供松约束，避免 LOGO 被标题栏的紧约束拉伸放大
      leading: isOpenInNewWindow
          ? const Center(child: _AppLogo())
          : Center(child: _LogoBackButton(onPressed: _handleBackToShelf)),
      // 收窄左侧区域宽度与标题间距，让标题贴近 LOGO
      leadingWidth: 40,
      titleSpacing: 4,
      height: 40,
    );
  }
}

/// 键盘无关的 MediaQuery 包装
///
/// 软键盘升降时窗口内边距与底部安全区会逐帧变化，子树中依赖 MediaQuery 的组件
/// 会在键盘动画期间逐帧重建，既造成掉帧也让界面跟不上键盘。
/// 正文区域只关心自身排版、不需要键盘内边距，因此这里把键盘相关字段固定为
/// 键盘收起时的取值，使其在键盘升降期间保持稳定。
class _KeyboardStableMediaQuery extends StatefulWidget {
  /// 被包裹的子树
  final Widget child;

  const _KeyboardStableMediaQuery({required this.child});

  @override
  State<_KeyboardStableMediaQuery> createState() => _KeyboardStableMediaQueryState();
}

class _KeyboardStableMediaQueryState extends State<_KeyboardStableMediaQuery> {
  /// 键盘收起时的底部安全区高度
  double _bottomPadding = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final MediaQueryData data = MediaQuery.of(context);
    // 仅在键盘收起时记录：键盘弹出后底部安全区被输入法覆盖，此时取值不再有效
    if (data.viewInsets.bottom <= 0) {
      _bottomPadding = data.padding.bottom;
    }
  }

  @override
  Widget build(BuildContext context) {
    final MediaQueryData data = MediaQuery.of(context);
    return MediaQuery(
      // 清空键盘内边距并还原键盘收起时的底部安全区，使子树不随键盘升降重建
      data: data.copyWith(
        viewInsets: EdgeInsets.zero,
        padding: data.padding.copyWith(bottom: _bottomPadding),
      ),
      child: widget.child,
    );
  }
}

/// 应用 LOGO 图标
///
/// 根据主题亮度自动切换图片：浅色使用 icon1，深色使用 icon2
class _AppLogo extends StatelessWidget {
  const _AppLogo();

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      Theme.of(context).brightness == Brightness.dark
          ? 'assets/icon/icon2.png'
          : 'assets/icon/icon1.png',
      // LOGO 显示尺寸
      width: 24,
      height: 24,
      fit: BoxFit.contain, // 保持比例，避免拉伸变形
    );
  }
}

/// 返回按钮
///
/// - 默认显示应用 LOGO
/// - 悬停时切换为返回箭头，并显示主色高亮背景
class _LogoBackButton extends StatefulWidget {
  // 点击返回时执行的回调
  final VoidCallback onPressed;

  const _LogoBackButton({required this.onPressed});

  @override
  State<_LogoBackButton> createState() => _LogoBackButtonState();
}

class _LogoBackButtonState extends State<_LogoBackButton> {
  // 记录鼠标是否悬停，用于在 LOGO 与返回箭头之间切换
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          hoverColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
          onTap: widget.onPressed,
          // 高亮框尺寸，略小于标题栏高度，使上下边缘留出间距
          child: SizedBox(
            width: 32,
            height: 32,
            child: Center(
              // 悬停显示返回箭头，默认显示应用 LOGO
              child: _isHovered ? const Icon(Icons.arrow_back, size: 18) : const _AppLogo(),
            ),
          ),
        ),
      ),
    );
  }
}
