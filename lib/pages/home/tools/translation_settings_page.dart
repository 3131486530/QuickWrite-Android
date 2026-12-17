import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quick_write/core/providers/riverpod/home_state_controller.dart';
import 'package:quick_write/core/services/translation/translation_service.dart';
import 'package:quick_write/core/utils/typography_extension.dart';

/// 在线翻译设置页（工具页入口进入）
///
/// 轻小说阅读页的日文翻译走免费通道：火山翻译为主、MyMemory 备用，自动切换。
/// 页面给出开关、运行状态、缓存清理与数据去向说明。
class TranslationSettingsPage extends ConsumerStatefulWidget {
  const TranslationSettingsPage({super.key});

  @override
  ConsumerState<TranslationSettingsPage> createState() =>
      _TranslationSettingsPageState();
}

class _TranslationSettingsPageState
    extends ConsumerState<TranslationSettingsPage> {
  TranslationService get _service => TranslationService.instance;

  /// 刚清过缓存时给一句提示，切换页面或重新进入就消失
  bool _cleared = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 600), (_) {
      if (mounted) setState(() {});
    });
    unawaited(_warmUp());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _warmUp() async {
    await _service.warmUp();
    if (mounted) setState(() {});
  }

  Future<void> _clearCache() async {
    await _service.clearCache();
    if (!mounted) return;
    setState(() => _cleared = true);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: <Widget>[
        _buildHeader(context, colorScheme),
        const SizedBox(height: 16),
        _buildSwitchCard(context, colorScheme),
        const SizedBox(height: 12),
        _buildStatusCard(context, colorScheme),
        const SizedBox(height: 12),
        _buildNoteCard(context, colorScheme),
      ],
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              tooltip: '返回',
              onPressed: () =>
                  ref.read(homeStateProvider.notifier).backToRootPage(),
            ),
            const SizedBox(width: 4),
            Text(
              HomePageEnum.translation.title,
              style: context.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Text(
            '轻小说 的日文正文走免 key 免费通道翻译，火山为主、MyMemory 备用，译文缓存在本地',
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  /// 翻译总开关
  Widget _buildSwitchCard(BuildContext context, ColorScheme colorScheme) {
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        value: _service.enabled,
        onChanged: (bool value) {
          unawaited(_toggle(value));
        },
        title: Text(
          '阅读时翻译为中文',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '打开后，轻小说 里的标题、简介与章节正文在联网时译成中文；关闭则显示站点原文',
          style: context.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
            height: 1.4,
          ),
        ),
        isThreeLine: true,
      ),
    );
  }

  Future<void> _toggle(bool value) async {
    await _service.setEnabled(value);
    if (mounted) setState(() {});
  }

  /// 运行状态：缓存条数、请求数、失败数与暂停提示
  Widget _buildStatusCard(BuildContext context, ColorScheme colorScheme) {
    final bool paused = _service.paused;
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '运行状态',
              style: context.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            _statRow(
              context,
              colorScheme,
              '通道',
              _service.channelName,
            ),
            _statRow(
              context,
              colorScheme,
              '已缓存译文',
              '${_service.cacheSize} 条',
            ),
            _statRow(
              context,
              colorScheme,
              '本次请求',
              '${_service.requestCount} 次',
            ),
            _statRow(
              context,
              colorScheme,
              '待译队列',
              '${_service.pendingCount} 段',
            ),
            _statRow(
              context,
              colorScheme,
              '失败',
              '${_service.failureCount} 次',
            ),
            if (paused) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '当前通道不可用，已暂停 60 秒后自动重试',
                style: context.bodySmall?.copyWith(
                  color: colorScheme.error,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: _service.cacheSize == 0
                    ? null
                    : () {
                        unawaited(_clearCache());
                      },
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('清空译文缓存'),
              ),
            ),
            if (_cleared)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '已清空，读过的章节下次打开会重新请求翻译',
                  style: context.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _statRow(
    BuildContext context,
    ColorScheme colorScheme,
    String label,
    String value,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: context.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Text(
            value,
            style: context.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  /// 数据去向与降级说明
  Widget _buildNoteCard(BuildContext context, ColorScheme colorScheme) {
    return Material(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '关于这条通道',
              style: context.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '· 免 key、免注册，火山翻译与 MyMemory 两条免费通道自动切换\n'
              '· 火山单次上限 3000 字符，长段落会自动按句切分后合并\n'
              '· 要译的日文会发送到第三方服务器，介意内容外发就把开关关掉\n'
              '· 断网或两条通道都失败时正文显示日文原文，本地没有词表兜底\n'
              '· 译文按原文缓存在本机，读过的章节再读直接用缓存，不重复请求',
              style: context.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}