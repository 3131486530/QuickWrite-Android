import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 核心工具类：解决 Flutter Windows 平台下 IME 候选框位置不跟随光标的 BUG
///
/// 问题背景：
/// 在 Flutter Windows 桌面端，当使用中文输入法（如微软拼音、搜狗、RIME小狼毫等）时，候选框经常会出现在窗口左上角（0,0）或者发生跳动闪烁。
/// 这是由于 Flutter 引擎底层对WM_IME_STARTCOMPOSITION 和 WM_IME_COMPOSITION 消息处理存在缺陷导致的。
///
/// 解决原理：
/// 1. Dart 侧（此类）：精确计算输入框内真实的光标/组合文本矩形（通过 RenderEditable），
///    一方面通过 MethodChannel 发送给 C++ 侧，另一方面回填给引擎的光标矩形缓存。
/// 2. C++ 侧：通过 Win32 Subclass 劫持 Flutter 子窗口的 IME 消息，在 Flutter 引擎设置了错误坐标后，同步覆盖为正确的坐标。
class ImeCursorFixer {
  ImeCursorFixer._();

  /// 与 C++ 侧通信的通道
  static const MethodChannel _channel = MethodChannel('ime_cursor_channel');

  /// Windows 原生通道（ime_cursor_channel）仅在 Windows 端注册，
  /// Linux runner 没有该通道，向其发消息只会得到 MissingPluginException。
  static bool get _enabled => PlatformCapabilities.needsImeCursorFix;

  /// 引擎光标矩形回填：Windows 与 Linux 都需要，只走 SystemChannels.textInput
  static bool get _engineRectSyncEnabled =>
      PlatformCapabilities.needsImeEngineRectSync;

  /// 上报输入法跟随区域到 C++ 侧缓存
  ///
  /// [globalRect] 光标或组合文本在屏幕上的绝对逻辑矩形。
  /// [textHeight] 文字字形高度（通常取字号），用于把组字窗口锚定在文字行底部，
  /// 使候选框出现在整行文字下方而不是压在行中间。
  ///
  /// 这里保留亚像素精度，不做取整：C++ 侧与引擎使用相同的「先乘 DPI 再截断」
  /// 换算方式，两者才能得到完全一致的物理像素，避免输入法窗口上下抖动。
  static Future<void> reportRect(Rect globalRect, {required double textHeight}) async {
    if (!_enabled) return;
    try {
      await _channel.invokeMethod('updateCursorPosition', {
        'x': globalRect.left,
        'y': globalRect.top,
        'height': globalRect.height,
        'textHeight': textHeight,
      });
    } catch (e) {
      debugPrint('ImeCursorFixer channel error: $e');
    }
  }

  /// 同步编辑区尺寸与坐标变换到 Flutter 引擎
  ///
  /// 引擎会用该变换把光标矩形换算成视图坐标，变换中包含滚动位移。
  /// 滚动后必须重新同步，否则换算结果会停留在滚动前的位置，
  /// 表现为候选框偏移一行且不会自行恢复。
  ///
  /// [transform] 渲染对象到根视图的 4x4 变换矩阵（按列主序展开的 16 个值）。
  static Future<void> reportEditableTransform({
    required Size size,
    required List<double> transform,
  }) async {
    if (!_engineRectSyncEnabled) return;
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.setEditableSizeAndTransform', {
        'width': size.width,
        'height': size.height,
        'transform': transform,
      });
    } catch (e) {
      debugPrint('ImeCursorFixer transform channel error: $e');
    }
  }

  /// 用真实光标矩形覆盖 Flutter 引擎内部记录的光标矩形
  ///
  /// 引擎按这份矩形定位输入法窗口。框架在无组合文本时会把它按文本起始位置上报，
  /// 编辑器滚动后也不会自动跟随，因此需要在光标或滚动位置变化后主动回填，
  /// 让引擎始终基于当前光标定位。
  ///
  /// [localRect] 光标在渲染层局部坐标系下的矩形，与框架上报组合区域时使用的坐标系一致。
  static Future<void> reportCaretRectToEngine(Rect localRect) async {
    if (!_engineRectSyncEnabled || !localRect.isFinite) return;
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.setMarkedTextRect', {
        'x': localRect.left,
        'y': localRect.top,
        'width': localRect.width,
        'height': localRect.height,
      });
    } catch (e) {
      debugPrint('ImeCursorFixer engine channel error: $e');
    }
  }
}

/// 输入法光标修复包装器 Widget
///
/// 用于包裹 TextField，自动监听光标位置、文字变化、焦点状态和窗口大小变化，
/// 并将最新的光标坐标同步给底层。
///
/// 用法：
/// ```dart
/// ImeCursorFixerWrapper(
///   controller: _controller,
///   focusNode: _focusNode,
///   child: TextField(
///     controller: _controller,
///     focusNode: _focusNode,
///   ),
/// )
/// ```
class ImeCursorFixerWrapper extends StatefulWidget {
  /// 输入法光标修复包装器 Widget
  ///
  /// 用于包裹 TextField，自动监听光标位置、文字变化、焦点状态和窗口大小变化，
  /// 并将最新的光标坐标同步给底层。
  const ImeCursorFixerWrapper({super.key, required this.controller, required this.focusNode, required this.child});

  /// 绑定的文本控制器，用于监听输入文字和光标 Selection 变化
  final TextEditingController controller;

  /// 绑定的焦点节点，必须传入且与 TextField 共用同一个实例。
  final FocusNode focusNode;

  /// 被包裹的输入框组件（如 TextField）
  final Widget child;

  @override
  State<ImeCursorFixerWrapper> createState() => _ImeCursorFixerWrapperState();
}

class _ImeCursorFixerWrapperState extends State<ImeCursorFixerWrapper> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // 监听应用生命周期和窗口变化（例如窗口缩放、拖拽）
    WidgetsBinding.instance.addObserver(this);
    // 监听文字/光标变化（等下一帧 layout 更新后上报，保证坐标获取准确）
    widget.controller.addListener(_scheduleReport);
    // 监听焦点变化（获取焦点时立即同步上报）
    widget.focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(ImeCursorFixerWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_scheduleReport);
      widget.controller.addListener(_scheduleReport);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      widget.focusNode.addListener(_onFocusChanged);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_scheduleReport);
    widget.focusNode.removeListener(_onFocusChanged);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    // 窗口大小或位置改变时，如果当前输入框处于焦点状态，重新计算并上报绝对坐标
    if (widget.focusNode.hasFocus) {
      _scheduleReport();
    }
  }

  /// 触发来源 1：文字或光标位置发生变化
  /// 使用 addPostFrameCallback 是因为当前帧的布局可能还未完成，
  /// 需要等待 Flutter 渲染树排版完毕后，才能拿到最准确的光标屏幕坐标。
  void _scheduleReport() {
    // 当前平台不需要修正输入法候选框时，跳过整个上报流程
    if (!PlatformCapabilities.needsImeCursorFix) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryReportNow());
  }

  /// 触发来源 2：焦点获取
  /// 用于修复微软拼音等输入法在输入第一个键时的候选框错位问题。
  void _onFocusChanged() {
    // 当前平台不需要修正输入法候选框时，跳过整个上报流程
    if (!PlatformCapabilities.needsImeCursorFix) return;
    if (!widget.focusNode.hasFocus) return;

    // 获取焦点时同步上报。
    // 此时文字内容没有变化，layout 是当前帧的，getLocalRectForCaret 结果正确。
    // 目的：在用户按下第一个 IME 键（触发 WM_IME_STARTCOMPOSITION）之前，
    // C++ cache 里就已经存有正确的当前光标坐标，
    // 这样 WM_IME_STARTCOMPOSITION 触发时候选框能直接出现在正确位置。
    final reported = _tryReportNow();
    // 万一同步失败（例如 Widget 刚 build 还没 attach 到渲染树），等下一帧重试
    if (!reported) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryReportNow());
    }
  }

  /// 立即尝试读取并上报光标坐标。
  ///
  /// 成功返回 true，失败（RenderEditable 还未 attach）返回 false。
  bool _tryReportNow() {
    if (!mounted) return false;
    // 只有持有焦点的输入框才能决定输入法窗口的锚点：
    // 失焦后控制器仍可能被外部改写，此时上报会把锚点从当前焦点输入框
    // 拉回到这个已失焦的输入框，导致候选框出现在错误的位置
    if (!widget.focusNode.hasFocus) return false;

    // 找到底层的 RenderEditable，它是真正负责文字排版和渲染的节点
    final renderEditable = _findRenderEditable(context as Element);
    if (renderEditable == null || !renderEditable.attached) return false;

    final value = widget.controller.value;
    final selection = value.selection;
    // 输入框刚获得焦点且尚未建立 Selection 时（例如空输入框），
    // 以文本末尾作为光标位置，保证这一次上报不会因为缺少 Selection 而被跳过
    final caret = selection.isValid
        ? selection.extent
        : TextPosition(offset: value.text.length);

    // 与框架上报组合区域的规则保持一致：存在组合文本时取整段组合文本的矩形，
    // 否则取当前光标的矩形。组字窗口锚定矩形左上角，因此候选框不会随着
    // 拼音字符的增加而向右推移，也不会在键起键落时来回震动。
    final composing = value.composing;
    final isComposing = composing.isValid && !composing.isCollapsed;
    Rect? rect;
    if (isComposing) {
      rect = renderEditable.getRectForComposingRange(composing);
    }
    rect ??= renderEditable.getLocalRectForCaret(
      isComposing ? TextPosition(offset: composing.start) : caret,
    );

    // 先同步当前编辑区的尺寸与坐标变换。引擎换算下面的局部光标矩形时使用的是
    // 它最近一次收到的变换，焦点刚切换过来时那还是上一个输入框的变换，
    // 直接上报会让引擎把光标换算到上一个输入框所在的位置。
    final transform = renderEditable.getTransformTo(null);
    ImeCursorFixer.reportEditableTransform(
      size: renderEditable.size,
      transform: transform.storage,
    );

    // 用真实光标矩形覆盖引擎缓存，使引擎自身的定位始终正确：
    // 无组合文本时框架会按文本起始位置上报，导致组字开始时窗口先闪到文本开头。
    ImeCursorFixer.reportCaretRectToEngine(rect);

    // 光标/组合区域在视图坐标系下的绝对矩形，交由 C++ 侧定位输入法窗口
    final globalRect = renderEditable.localToGlobal(rect.topLeft) & rect.size;

    // 字号决定文字字形高度；缺少样式信息时按行高的 70% 估算
    final double textHeight = renderEditable.text?.style?.fontSize ?? rect.height * 0.7;
    ImeCursorFixer.reportRect(globalRect, textHeight: textHeight);
    return true;
  }

  /// 递归查找 TextField 内部真正负责文字渲染的 RenderEditable 节点
  RenderEditable? _findRenderEditable(Element root) {
    RenderEditable? result;
    void visitor(Element element) {
      if (result != null) return;
      if (element.renderObject is RenderEditable) {
        result = element.renderObject as RenderEditable;
      } else {
        element.visitChildren(visitor);
      }
    }

    root.visitChildren(visitor);
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}

/// 主动收起软键盘并释放当前输入焦点
///
/// 弹窗内的输入框在弹窗关闭时仍持有焦点，键盘会随焦点回落「先弹出再收起」，
/// 表现为明显的闪动。因此在触发创建 / 确认 / 取消的第一时间就收起键盘，
/// 再执行弹窗关闭或数据提交。
Future<void> dismissSoftKeyboard() async {
  // 先释放焦点，避免 pop 之后框架把焦点交还给下层输入框而再次拉起键盘
  FocusManager.instance.primaryFocus?.unfocus(disposition: UnfocusDisposition.scope);
  await hideSoftKeyboardOnly();
}

/// 仅隐藏软键盘，不改变焦点归属
Future<void> hideSoftKeyboardOnly() async {
  try {
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  } catch (_) {
    // 部分平台或测试环境未实现 TextInput 通道，忽略即可
  }
}

/// 收起软键盘并关闭当前弹窗路由
///
/// 弹窗路由出栈时，框架会把焦点交还给下层路由记住的输入框
/// （如已打开的设定 / 章节编辑器），键盘会被重新拉起，随后又因页面变化收起，
/// 表现为「先弹出再收起」的闪动。因此除了出栈前释放焦点，
/// 出栈当帧与紧随其后的一小段时间内各再隐藏一次键盘，压住这次反弹。
Future<void> dismissSoftKeyboardAndPop(BuildContext context) async {
  await dismissSoftKeyboard();
  if (!context.mounted) return;

  Navigator.of(context).pop();

  // 出栈后的一小段时间内持续隐藏键盘：路由出栈会把焦点交还下层路由记住的输入框，
  // 下层编辑器也可能在内容读取完成后主动聚焦，两者都会重新拉起键盘
  unawaited(_suppressSoftKeyboardWindow());
}

/// 收起软键盘并在一小段时间内持续压制键盘反弹（不关闭任何路由）
///
/// 移动端目录里切换章节 / 设定时，点击瞬间先把键盘收起，再关闭目录浮层；
/// 否则目录项获取焦点会把键盘拉起，浮层收起后又随焦点变化消失，表现为闪一下。
/// 下层编辑器读取内容完成后也可能主动聚焦，因此这里在收键盘后继续压制一小段时间。
Future<void> dismissSoftKeyboardBeforeContentsSwitch() async {
  await dismissSoftKeyboard();
  unawaited(_suppressSoftKeyboardWindow());
}

/// 在弹窗出栈后的一小段时间内持续隐藏软键盘
///
/// 单次隐藏只能压住出栈当帧的键盘反弹，而下层编辑器的主动聚焦往往延迟到
/// 内容加载完成之后，因此按帧间隔连续隐藏一小段时间，覆盖这段时机差
Future<void> _suppressSoftKeyboardWindow() async {
  for (var i = 0; i < 10; i++) {
    await hideSoftKeyboardOnly();
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }
}
