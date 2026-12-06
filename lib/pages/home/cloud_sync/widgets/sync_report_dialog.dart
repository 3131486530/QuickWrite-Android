import 'package:flutter/material.dart';
import 'package:quick_write/core/router/router.dart';
import 'package:quick_write/core/services/cloud_sync/sync_models.dart';
import 'sync_conflict_dialog.dart';

/// 展示上次同步的结果明细
///
/// 报告本身已随配置落盘，因此这里既能展示刚结束的一次同步，
/// 也能展示应用重启之前留下的那次结果
Future<void> showSyncReportDialog(
  BuildContext context,
  SyncReport report, {
  Future<void> Function(SyncConflictCopy conflict)? onConflictHandled,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => SyncReportDialog(
      report: report,
      onConflictHandled: onConflictHandled,
    ),
  );
}

/// 上次同步结果明细对话框
class SyncReportDialog extends StatelessWidget {
  /// 待展示的同步报告
  final SyncReport report;

  /// 从明细里处理掉某个冲突副本之后的回调
  final Future<void> Function(SyncConflictCopy conflict)? onConflictHandled;

  const SyncReportDialog({
    super.key,
    required this.report,
    this.onConflictHandled,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accent = report.success ? colorScheme.primary : colorScheme.error;

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            report.success
                ? Icons.cloud_done_outlined
                : Icons.cloud_off_outlined,
            size: 20,
            color: accent,
          ),
          const SizedBox(width: 8),
          const Expanded(child: Text('上次同步结果')),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _headline,
                style: theme.textTheme.titleSmall?.copyWith(color: accent),
              ),
              const SizedBox(height: 4),
              Text(
                '时间：${_formatTime(report.finishedAt)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              ..._buildCountRows(theme),
              if (report.rateLimited) ...[
                const SizedBox(height: 12),
                _buildNote(
                  theme,
                  '本轮被云端限流，剩余内容留待下次同步自动继续',
                  colorScheme.tertiary,
                ),
              ],
              if (report.failures.isNotEmpty) ...[
                const SizedBox(height: 16),
                _buildSectionTitle(theme, '失败明细'),
                for (final failure in report.failures)
                  _buildFailureRow(theme, failure),
              ],
              if (report.conflictCopyPaths.isNotEmpty ||
                  report.conflictCopies.isNotEmpty) ...[
                const SizedBox(height: 16),
                _buildSectionTitle(theme, '另存的双份文件'),
                Text(
                  '两端都改过同一文件时，本机版本被另存到下列位置',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                for (final path in report.conflictCopyPaths)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      path,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                // 报告是事后复查的地方：看完「多出了哪几份」通常会接着处理，
                // 这里直接给一个能逐个对比、用副本替换的入口
                if (report.conflictCopies.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => showSyncConflictDialog(
                        appNavigatorKey,
                        report.conflictCopies,
                        onHandled: onConflictHandled,
                      ),
                      child: Text('处理这些副本（${report.conflictCopies.length}）'),
                    ),
                  ),
              ],
              if (report.integrityMissingKeys.isNotEmpty) ...[
                const SizedBox(height: 16),
                _buildSectionTitle(theme, '未能在云端确认的文件'),
                for (final key in report.integrityMissingKeys)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
              if (report.message.trim().isNotEmpty) ...[
                const SizedBox(height: 16),
                _buildSectionTitle(theme, '结果说明'),
                Text(report.message, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  /// 报告结论：区分未执行、未完成与成功三种情况
  String get _headline {
    if (report.cancelled) return '本次同步未执行';
    return report.success ? '同步成功' : '同步未完成';
  }

  /// 各项数量统计，数量为 0 的项不展示，避免一屏都是 0
  List<Widget> _buildCountRows(ThemeData theme) {
    final rows = <Widget>[];
    void add(String label, int count) {
      if (count <= 0) return;
      rows.add(_buildCountRow(theme, label, '$count 个'));
    }

    add('上传', report.uploadCount);
    add('下载', report.downloadCount);
    add('清理云端伴生文件', report.deleteRemoteCount);
    add('保留双份', report.conflictCount);
    add('失败', report.failedCount);
    add('因限流未处理', report.abortedCount);
    add('未能在云端确认', report.integrityIssueCount);

    if (rows.isEmpty) {
      rows.add(
        Text(
          report.success ? '本轮没有需要传输的内容' : '本轮没有可统计的传输记录',
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    return rows;
  }

  /// 单行数量统计
  Widget _buildCountRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  /// 单条失败明细：文件键一行，失败原因紧随其后
  Widget _buildFailureRow(ThemeData theme, SyncReportFailure failure) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            failure.key,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            failure.rateLimited ? '${failure.message}（服务端限流）' : failure.message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  /// 分组小标题
  Widget _buildSectionTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// 附加说明
  Widget _buildNote(ThemeData theme, String text, Color color) {
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(color: color),
    );
  }

  /// 格式化时间
  String _formatTime(DateTime time) {
    return '${time.year}-'
        '${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}:'
        '${time.second.toString().padLeft(2, '0')}';
  }
}