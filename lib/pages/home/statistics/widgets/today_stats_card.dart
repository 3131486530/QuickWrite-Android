import 'package:flutter/material.dart';
import 'package:quick_write/core/services/writing_stats_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/core/utils/word_count_utils.dart';

/// 今日数据卡片
///
/// 展示选中日期的码字字数、码字时长、码字速度、连续码字天数。
/// 默认展示今日数据，点击码字日历上的日期可切换查看其他日期。
class TodayStatsCard extends StatelessWidget {
  /// 选中日期的统计
  final DailyStat stat;

  /// 连续码字天数
  final int consecutiveDays;

  /// 统计是否包含粘贴字数（与统计设置保持一致，用于解释字数构成）
  final bool includePasteWords;

  const TodayStatsCard({
    required this.stat,
    required this.consecutiveDays,
    this.includePasteWords = true,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // 码字速度 = 键盘输入字数 / 时长（小时），排除粘贴字数，无时长时为 0
    final hours = stat.durationSeconds / 3600.0;
    final speed = hours > 0 ? (stat.typedWords / hours).round() : 0;
    final bool isMobile = PlatformCapabilities.isMobile;
    final bool isTodaySelected = _normalizeDate(stat.date) == _normalizeDate(DateTime.now());

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.all(isMobile ? 16 : 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 标题：展示选中日期
            Row(
              children: [
                Icon(Icons.insights_rounded, size: 22, color: colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _formatDateLabel(stat.date),
                    style: context.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            SizedBox(height: isMobile ? 12 : 16),
            // 码字字数（核心指标，放大显示）
            Padding(
              padding: EdgeInsets.symmetric(vertical: isMobile ? 8 : 12),
              child: _buildPrimaryMetric(
                context,
                label: '码字字数',
                value: WordCountUtils.formatWordCount(stat.wordsAdded, wanThreshold: 100000),
                icon: Icons.text_fields,
                color: colorScheme.primary,
                note: _buildWordCountNote(isTodaySelected),
              ),
            ),
            const Divider(height: 24),
            // 次要指标：移动端每项独占一行，桌面端两列并排
            ...(isMobile
                ? _buildMobileMetrics(context, speed: speed, isTodaySelected: isTodaySelected)
                : _buildDesktopMetrics(context, speed: speed, isTodaySelected: isTodaySelected)),
          ],
        ),
      ),
    );
  }

  /// 字数构成说明：区分键盘输入与粘贴，并解释为空或已排除粘贴的情况
  String? _buildWordCountNote(bool isTodaySelected) {
    final pasteWords = stat.wordsAdded - stat.typedWords;
    if (stat.wordsAdded == 0) {
      return isTodaySelected ? '今天还没有码字记录' : '这一天没有码字记录';
    }
    // 净增字数为负：当天删减多于新增，此前的"全部为键盘输入"提示会误导
    if (stat.wordsAdded < 0) {
      final deleted = WordCountUtils.formatWordCountShort(-stat.wordsAdded, wanThreshold: 100000);
      return isTodaySelected ? '今日删减多于新增，净减 $deleted 字' : '这一天删减多于新增，净减 $deleted 字';
    }
    if (!includePasteWords) {
      return '已排除粘贴字数，仅统计键盘输入';
    }
    if (pasteWords > 0) {
      return '键盘输入 ${WordCountUtils.formatWordCountShort(stat.typedWords, wanThreshold: 100000)} 字'
          ' · 粘贴 $pasteWords 字';
    }
    return '全部为键盘输入';
  }

  /// 构建桌面端次要指标：时长与速度两列并排，连续码字单独一行
  List<Widget> _buildDesktopMetrics(
    BuildContext context, {
    required int speed,
    required bool isTodaySelected,
  }) {
    // 没有时长就没有速度，显示占位符比 0 字/时更准确
    final speedText = stat.durationSeconds > 0 ? '$speed 字/时' : '—';
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _buildMetric(
              context,
              label: '码字时长',
              value: _formatDuration(stat.durationSeconds),
              icon: Icons.timer_outlined,
            ),
          ),
          Expanded(
            child: _buildMetric(
              context,
              label: '码字速度',
              value: speedText,
              icon: Icons.speed_rounded,
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _buildMetric(
              context,
              label: isTodaySelected ? '连续码字' : '当前连续',
              value: '$consecutiveDays 天',
              icon: Icons.local_fire_department_outlined,
            ),
          ),
          const Expanded(child: SizedBox()),
        ],
      ),
    ];
  }

  /// 构建移动端次要指标：每项独占一行，标签居左、数值居右，避免数值被横向挤压
  List<Widget> _buildMobileMetrics(
    BuildContext context, {
    required int speed,
    required bool isTodaySelected,
  }) {
    // 没有时长就没有速度，显示占位符比 0 字/时更准确
    final speedText = stat.durationSeconds > 0 ? '$speed 字/时' : '—';
    return [
      _buildMetricRow(
        context,
        label: '码字时长',
        value: _formatDuration(stat.durationSeconds),
        icon: Icons.timer_outlined,
      ),
      _buildMobileDivider(context),
      _buildMetricRow(context, label: '码字速度', value: speedText, icon: Icons.speed_rounded),
      _buildMobileDivider(context),
      _buildMetricRow(
        context,
        label: isTodaySelected ? '连续码字' : '当前连续',
        value: '$consecutiveDays 天',
        icon: Icons.local_fire_department_outlined,
      ),
    ];
  }

  /// 移动端次要指标之间的细分隔线
  Widget _buildMobileDivider(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.35),
    );
  }

  /// 构建主要指标（大字号突出显示）
  Widget _buildPrimaryMetric(
    BuildContext context, {
    required String label,
    required String value,
    required IconData icon,
    required Color color,
    String? note,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 28, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: context.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
              const SizedBox(height: 4),
              Text(
                value,
                style: context.headlineLarge?.copyWith(fontWeight: FontWeight.bold, color: color),
              ),
              if (note != null) ...[
                const SizedBox(height: 4),
                Text(
                  note,
                  style: context.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 构建次要指标（紧凑布局）
  Widget _buildMetric(
    BuildContext context, {
    required String label,
    required String value,
    required IconData icon,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: context.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
              const SizedBox(height: 2),
              Text(value, style: context.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ],
    );
  }

  /// 构建移动端次要指标条目（标签居左、数值居右）
  Widget _buildMetricRow(
    BuildContext context, {
    required String label,
    required String value,
    required IconData icon,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
          // 图标与标签间距收紧，避免图标与文字显得松散
          const SizedBox(width: 6),
          Text(label, style: context.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  /// 格式化日期标签
  String _formatDateLabel(DateTime date) {
    final today = _normalizeDate(DateTime.now());
    if (_normalizeDate(date) == today) return '今日数据';
    return '${date.month}月${date.day}日数据';
  }

  /// 格式化时长（秒 -> "X时Y分" / "Y分" / "不足 1 分"）
  String _formatDuration(int seconds) {
    if (seconds <= 0) return '0 分';
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    if (hours > 0) {
      return '$hours 时 $minutes 分';
    }
    // 不足 1 分钟不能落到「0 分」：同一张卡片的码字速度按 durationSeconds > 0
    // 判断，会出现「时长 0 分」却有速度值的自相矛盾展示；文案与总览、图表汇总对齐
    if (minutes == 0) return '不足 1 分';
    return '$minutes 分';
  }

  /// 将日期归一化为当天零点
  DateTime _normalizeDate(DateTime date) => DateTime(date.year, date.month, date.day);
}
