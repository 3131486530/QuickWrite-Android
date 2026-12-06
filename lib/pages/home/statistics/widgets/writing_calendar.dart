import 'package:flutter/material.dart';
import 'package:quick_write/core/services/writing_stats_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/core/utils/word_count_utils.dart';

/// 码字日历
///
/// 展示当月每日的码字字数，号数下方显示对应字数。
/// 有码字的日期按当日字数深浅着色，便于一眼看清当月写作节奏。
/// 点击日期可切换"今日数据"卡片展示的日期，支持上一月/下一月切换。
class WritingCalendar extends StatelessWidget {
  /// 当前查看的月份（指向该月第一天）
  final DateTime month;

  /// 当月每日统计列表
  final List<DailyStat> calendarStats;

  /// 当前选中的日期
  final DateTime selectedDate;

  /// 点击日期回调
  final ValueChanged<DateTime> onDateSelected;

  /// 上一月回调
  final VoidCallback onPreviousMonth;

  /// 下一月回调
  final VoidCallback onNextMonth;

  /// 回到今天（选中今天并复位到当前月份），为空时不展示入口
  final VoidCallback? onBackToToday;

  const WritingCalendar({
    required this.month,
    required this.calendarStats,
    required this.selectedDate,
    required this.onDateSelected,
    required this.onPreviousMonth,
    required this.onNextMonth,
    this.onBackToToday,
    super.key,
  });

  /// 星期表头
  static const List<String> _weekLabels = ['一', '二', '三', '四', '五', '六', '日'];

  /// 日期格子的高度
  ///
  /// 移动端每列变窄且纵向空间紧张，适当压缩格子高度。
  static double get _cellHeight => PlatformCapabilities.isMobile ? 52 : 58;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bool isMobile = PlatformCapabilities.isMobile;

    // 将统计列表转为日期 -> 字数的映射，同时汇总当月战绩
    final statMap = <DateTime, int>{};
    int monthWords = 0;
    int activeDays = 0;
    int monthMaxWords = 0;
    for (final stat in calendarStats) {
      statMap[stat.date] = stat.wordsAdded;
      if (stat.wordsAdded > 0) {
        monthWords += stat.wordsAdded;
        activeDays += 1;
        if (stat.wordsAdded > monthMaxWords) monthMaxWords = stat.wordsAdded;
      }
    }

    // 计算日历网格所需的日期
    final days = _buildMonthDays(month);
    final today = _normalizeDate(DateTime.now());
    final bool isCurrentMonth = month.year == today.year && month.month == today.month;

    // 判断是否可以切换到下一月（禁止翻到未来月份）
    final canGoNext = month.year < today.year ||
        (month.year == today.year && month.month < today.month);

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(isMobile ? 12 : 16, isMobile ? 8 : 12, isMobile ? 12 : 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 月份导航
            Row(
              children: [
                _buildNavButton(
                  icon: Icons.chevron_left_rounded,
                  onPressed: onPreviousMonth,
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      '${month.year}年${month.month}月',
                      style: context.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                // 翻到历史月份时提供一键回今天，避免逐月翻回
                if (onBackToToday != null && !isCurrentMonth)
                  TextButton(
                    onPressed: onBackToToday,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(
                      '回今天',
                      style: context.labelSmall?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                _buildNavButton(
                  icon: Icons.chevron_right_rounded,
                  onPressed: canGoNext ? onNextMonth : null,
                ),
              ],
            ),
            SizedBox(height: isMobile ? 12 : 16),
            // 星期表头
            Row(
              children: _weekLabels.map((label) {
                return Expanded(
                  child: Center(
                    child: Text(
                      label,
                      style: context.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            // 日期网格
            ..._buildWeekRows(context, days, statMap, today, monthMaxWords, colorScheme),
            const SizedBox(height: 2),
            Divider(height: 1, color: colorScheme.outlineVariant.withValues(alpha: 0.4)),
            const SizedBox(height: 8),
            // 当月汇总：与日历网格形成"明细 + 合计"的闭环
            Row(
              children: [
                Icon(
                  Icons.edit_calendar_outlined,
                  size: 14,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '本月 ${WordCountUtils.formatWordCountShort(monthWords, wanThreshold: 100000)} 字'
                    ' · $activeDays 天有记录',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ),
                if (monthMaxWords > 0)
                  Text(
                    '最高 ${WordCountUtils.formatWordCountShort(monthMaxWords, wanThreshold: 100000)} 字',
                    style: context.labelSmall?.copyWith(
                      color: colorScheme.primary.withValues(alpha: 0.85),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 构建月份切换按钮
  Widget _buildNavButton({required IconData icon, VoidCallback? onPressed}) {
    return IconButton(
      icon: Icon(icon, size: 20),
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      padding: EdgeInsets.zero,
    );
  }

  /// 构建日期网格的每一行（按周分组）
  List<Widget> _buildWeekRows(
    BuildContext context,
    List<DateTime?> days,
    Map<DateTime, int> statMap,
    DateTime today,
    int monthMaxWords,
    ColorScheme colorScheme,
  ) {
    // 移动端每列宽度有限，收窄格子左右的留白，避免字数被挤压换行
    final double cellPadding = PlatformCapabilities.isMobile ? 2 : 6;

    final rows = <Widget>[];
    for (int i = 0; i < days.length; i += 7) {
      final weekDays = days.sublist(i, i + 7);
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            children: weekDays.map((date) {
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: cellPadding),
                  child: date == null
                      ? SizedBox(height: _cellHeight)
                      : _buildDayCell(
                          context,
                          date,
                          statMap[date] ?? 0,
                          today,
                          monthMaxWords,
                          colorScheme,
                        ),
                ),
              );
            }).toList(),
          ),
        ),
      );
    }
    return rows;
  }

  /// 构建单个日期格子
  ///
  /// 视觉规则：
  /// - 今天：primary 边框 + 主色号数
  /// - 选中：主色实心背景，号数与字数反色
  /// - 过去有数据：按当月最高字数分档着色（越深写得越多）
  /// - 过去无数据：淡色号数，字数显示 0
  /// - 未来：淡色号数且不显示字数，保留占位高度避免行内错位
  Widget _buildDayCell(
    BuildContext context,
    DateTime date,
    int wordCount,
    DateTime today,
    int monthMaxWords,
    ColorScheme colorScheme,
  ) {
    final isSelected = _normalizeDate(selectedDate) == date;
    final isToday = today == date;
    final isFuture = date.isAfter(today);
    final hasData = wordCount > 0;

    // 号数颜色
    Color dayColor;
    if (isSelected) {
      dayColor = colorScheme.onPrimary;
    } else if (isToday) {
      dayColor = colorScheme.primary;
    } else if (isFuture) {
      dayColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.4);
    } else if (hasData) {
      dayColor = colorScheme.onSurface;
    } else {
      dayColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.8);
    }

    // 背景：选中为实心主色，有数据的日子按强度着色
    Color background = Colors.transparent;
    if (isSelected) {
      background = colorScheme.primary;
    } else if (hasData && !isFuture) {
      background = colorScheme.primary.withValues(
        alpha: _heatAlpha(wordCount, monthMaxWords),
      );
    }

    // 字数文本颜色
    final Color wordColor = isSelected
        ? colorScheme.onPrimary.withValues(alpha: 0.9)
        : hasData
            ? colorScheme.primary.withValues(alpha: 0.9)
            : colorScheme.onSurfaceVariant.withValues(alpha: 0.4);

    return InkWell(
      onTap: isFuture ? null : () => onDateSelected(date),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: _cellHeight,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(6),
          border: isToday && !isSelected
              ? Border.all(color: colorScheme.primary.withValues(alpha: 0.5), width: 1)
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${date.day}',
              style: context.bodyMedium?.copyWith(
                fontSize: PlatformCapabilities.isMobile ? 13 : 14,
                fontWeight: isSelected || isToday ? FontWeight.bold : FontWeight.normal,
                color: dayColor,
              ),
            ),
            const SizedBox(height: 2),
            // 今天和过去都显示字数（哪怕为0）；未来留出等高占位，保证各行号数纵向对齐
            if (isFuture)
              const SizedBox(height: 14)
            else
              Text(
                hasData
                    ? WordCountUtils.formatWordCountShort(wordCount, wanThreshold: 100000)
                    : '0',
                style: context.labelSmall?.copyWith(
                  fontSize: 10,
                  height: 1.2,
                  fontWeight: hasData ? FontWeight.w600 : FontWeight.normal,
                  color: wordColor,
                ),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
  }

  /// 按当日字数占当月最高字数的比例，返回热力背景透明度
  double _heatAlpha(int wordCount, int monthMaxWords) {
    if (monthMaxWords <= 0 || wordCount <= 0) return 0;
    final ratio = wordCount / monthMaxWords;
    if (ratio >= 0.6) return 0.20;
    if (ratio >= 0.3) return 0.13;
    return 0.07;
  }

  /// 构建当月日期列表（含前置空位补齐周一起始）
  List<DateTime?> _buildMonthDays(DateTime month) {
    final firstDay = DateTime(month.year, month.month, 1);
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    // 周一为 1，周日为 7；前置空位数 = (weekday - 1)
    final leadingBlanks = firstDay.weekday - 1;

    final days = <DateTime?>[];
    for (int i = 0; i < leadingBlanks; i++) {
      days.add(null);
    }
    for (int d = 1; d <= daysInMonth; d++) {
      days.add(DateTime(month.year, month.month, d));
    }
    // 尾部补齐到 7 的倍数
    while (days.length % 7 != 0) {
      days.add(null);
    }
    return days;
  }

  /// 将日期归一化为当天零点
  DateTime _normalizeDate(DateTime date) => DateTime(date.year, date.month, date.day);
}
