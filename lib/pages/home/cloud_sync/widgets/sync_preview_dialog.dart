import 'package:flutter/material.dart';
import 'package:quick_write/core/services/cloud_sync/sync_models.dart';

/// 展示同步预演的待处理明细
///
/// 预演不改动任何内容，这里只是把「将要动到哪些文件」摊开，
/// 让用户在点下立即同步之前就能核对规模与对象
/// 返回 true 表示用户在明细里选择了立即同步
///
/// 核对完规模却必须退出弹窗再点一次同步，多一步也容易让人放弃；
/// 待处理项目较多时直接给出入口，是否真的执行由调用方再核一次状态
Future<bool> showSyncPreviewDialog(
  BuildContext context,
  SyncPreviewResult result, {
  bool canSync = false,
}) async {
  final goSync = await showDialog<bool>(
    context: context,
    builder: (context) => SyncPreviewDialog(result: result, canSync: canSync),
  );
  return goSync ?? false;
}

/// 同步预演明细对话框
class SyncPreviewDialog extends StatelessWidget {
  /// 预演结果
  final SyncPreviewResult result;

  /// 是否允许在明细里直接发起同步
  ///
  /// 冷却期、同步进行中等情况下由调用方传 false，弹窗只做展示
  final bool canSync;

  const SyncPreviewDialog({
    super.key,
    required this.result,
    this.canSync = false,
  });

  /// 每组最多列出的条目数
  ///
  /// 只展示样本而非全量清单：预演的目的是让用户判断规模是否合理，
  /// 列上百条既看不清也拖慢弹窗
  static const int _sampleLimit = 6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final failed = !result.success;

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            failed ? Icons.error_outline : Icons.fact_check_outlined,
            size: 20,
            color: failed ? colorScheme.error : colorScheme.primary,
          ),
          const SizedBox(width: 8),
          const Expanded(child: Text('同步预演')),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(result.message, style: theme.textTheme.bodyMedium),
              if (!failed) ...[
                const SizedBox(height: 6),
                Text(
                  '预演只比对差异，没有上传、下载或删除任何文件',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                ..._buildGroups(theme),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('关闭'),
        ),
        // 两端完全一致时不摆同步按钮：点了也只是空转一轮，还多消耗一次请求配额
        if (canSync && !failed && (result.plan?.hasChanges ?? false))
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('立即同步'),
          ),
      ],
    );
  }

  /// 按动作分组列出待处理项目
  List<Widget> _buildGroups(ThemeData theme) {
    final plan = result.plan;
    if (plan == null || !plan.hasChanges) {
      return [
        Text(
          '本地与云端内容一致，没有待处理的项目',
          style: theme.textTheme.bodySmall,
        ),
      ];
    }

    final widgets = <Widget>[];

    void addGroup(String title, SyncAction action, int total) {
      if (total <= 0) return;
      final samples = plan.previewOf(action, limit: _sampleLimit);
      if (widgets.isNotEmpty) {
        widgets.add(const SizedBox(height: 16));
      }
      widgets.add(_buildSectionTitle(theme, '$title · $total 个'));
      for (final item in samples) {
        widgets.add(_buildItemRow(theme, item.key));
      }
      if (total > samples.length) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '另有 ${total - samples.length} 个未列出',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }
    }

    addGroup('将要上传', SyncAction.upload, plan.uploadCount);
    addGroup('将要下载', SyncAction.download, plan.downloadCount);
    addGroup('将保留双份', SyncAction.keepBoth, plan.conflictCount);
    addGroup('将清理云端伴生文件', SyncAction.deleteRemote, plan.deleteCount);

    return widgets;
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

  /// 单个待处理项目：逻辑键过长时省略中段，保留首尾便于辨认
  Widget _buildItemRow(ThemeData theme, String key) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 5, right: 6),
            child: Icon(Icons.circle, size: 4),
          ),
          Expanded(
            child: Text(
              key,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}