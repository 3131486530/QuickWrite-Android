import 'package:material_ui/material_ui.dart';
import 'package:yunmeng/core/models/kakuyomu_models.dart';
import 'package:yunmeng/core/services/kakuyomu/kakuyomu_api.dart';
import 'package:yunmeng/core/utils/typography_extension.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_text.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_work_page.dart';

/// 单条自主企划（/user_events/{id}）
///
/// 一页装下三件事：主办方写的征集规则、参加方法（站点固定文案）、以及挂在这条
/// 企划下的参加作品。规则照原文搬，不做取舍——能不能参加、要不要完稿、限定什么
/// 题材全在那几行里。
class KakuyomuUserEventDetailPage extends StatefulWidget {
  const KakuyomuUserEventDetailPage({
    super.key,
    required this.id,
    this.initialTitle = '',
    this.initialTranslatedTitle = '',
  });

  /// 企划地址最后一段的编号
  final String id;

  final String initialTitle;

  final String initialTranslatedTitle;

  @override
  State<KakuyomuUserEventDetailPage> createState() =>
      _KakuyomuUserEventDetailPageState();
}

class _KakuyomuUserEventDetailPageState
    extends State<KakuyomuUserEventDetailPage> {
  KakuyomuUserEventDetail? _detail;
  bool _loading = true;
  String? _error;

  /// 规则往往几百字，全铺开会把参加方法与作品一覧挤出屏幕
  bool _bodyExpanded = false;

  /// 参加方法只有两三行，默认折起来，点开才展开
  bool _howToExpanded = false;

  /// 正文超过这个长度才给折叠按钮（按译文长度算，译文通常比原文长）
  static const int _collapseChars = 260;

  late final KakuTranslationThrottle _translationThrottle =
      KakuTranslationThrottle(() {
    if (mounted) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    kakuyomuTranslationRevision.addListener(_handleTranslationUpdated);
    _load();
  }

  @override
  void dispose() {
    kakuyomuTranslationRevision.removeListener(_handleTranslationUpdated);
    _translationThrottle.dispose();
    super.dispose();
  }

  void _handleTranslationUpdated() {
    _translationThrottle.schedule();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final KakuyomuUserEventDetail detail = await KakuyomuApi.instance
          .fetchUserEventDetail(id: widget.id);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } on KakuyomuException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    }
  }

  String get _title {
    final KakuyomuUserEventDetail? detail = _detail;
    if (detail == null || detail.event.title.isEmpty) {
      if (widget.initialTranslatedTitle.isNotEmpty) {
        return widget.initialTranslatedTitle;
      }
      return kakuTranslate(widget.initialTitle, priority: true);
    }
    return kakuTranslate(detail.event.title, priority: true);
  }

  void _openWork(KakuyomuUserEventWork work) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => KakuyomuWorkPage(
          workId: work.id,
          initialTitle: work.title,
          initialTranslatedTitle: kakuCachedTranslation(work.title),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _title.isEmpty ? '企划详情' : _title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新企划',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading && _detail == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final String? error = _error;
    final KakuyomuUserEventDetail? detail = _detail;
    if (error != null && detail == null) {
      return _buildError(context, error);
    }
    if (detail == null) {
      return _buildError(context, '没有取到企划内容');
    }
    // 参加过百部的企划不算少见，一次性铺开会把几百张卡片全建出来，
    // 首屏就要等很久；头部照旧按顺序排，作品卡交给 builder 只建视口附近那些
    final List<Widget> head = <Widget>[
      _buildHeader(context, detail),
      if (detail.hasDescription) ...<Widget>[
        const SizedBox(height: 18),
        _buildSectionTitle(context, '企划内容'),
        const SizedBox(height: 8),
        _buildDescription(context, detail),
      ],
      if (detail.hasHowToApply) ...<Widget>[
        const SizedBox(height: 18),
        _buildSectionTitle(context, '参加方法'),
        const SizedBox(height: 8),
        _buildHowToApply(context, detail),
      ],
      const SizedBox(height: 18),
      _buildSectionTitle(context, '参加作品（${detail.workCount}）'),
      const SizedBox(height: 8),
      if (detail.works.isEmpty)
        Text(
          '还没有作品参加这条企划',
          style: context.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
    ];
    final List<Widget> tail = <Widget>[
      if (detail.notices.isNotEmpty) ...<Widget>[
        const SizedBox(height: 18),
        _buildSectionTitle(context, '運営より'),
        const SizedBox(height: 8),
        _buildNotices(context, detail),
      ],
    ];
    final int workCount = detail.works.length;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        itemCount: head.length + workCount + tail.length,
        itemBuilder: (BuildContext context, int index) {
          if (index < head.length) {
            return head[index];
          }
          final int workIndex = index - head.length;
          if (workIndex < workCount) {
            return _buildWorkCard(context, detail.works[workIndex]);
          }
          return tail[workIndex - workCount];
        },
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    KakuyomuUserEventDetail detail,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final KakuyomuUserEventSummary event = detail.event;
    final List<String> facts = <String>[
      if (event.workCountLabel.isNotEmpty) event.workCountLabel,
      if (event.hasDeadline) event.deadlineNote else if (event.ended) '已结束',
      if (detail.hasOrganizer) '主办：${kakuCachedTranslation(detail.organizerName)}',
      if (detail.createdNote.isNotEmpty) detail.createdNote,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          _title,
          style: context.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            _buildStatusLabel(context, event),
            if (event.daysLeft != null)
              Text(
                '还有 ${event.daysLeft} 天',
                style: context.labelSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
        if (facts.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          for (final String fact in facts)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                fact,
                style: context.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildStatusLabel(
    BuildContext context,
    KakuyomuUserEventSummary event,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool opened = !event.ended;
    final String label = event.statusLabel.trim().isEmpty
        ? (opened ? '開催中' : '終了')
        : event.statusLabel;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: opened
            ? colorScheme.tertiaryContainer
            : colorScheme.surfaceContainerHighest,
      ),
      child: Text(
        kakuTranslate(label, priority: true, force: true),
        style: context.labelSmall?.copyWith(
          color: opened
              ? colorScheme.onTertiaryContainer
              : colorScheme.onSurfaceVariant,
          fontWeight: opened ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildSectionTitle(BuildContext context, String title) {
    return Row(
      children: <Widget>[
        Container(
          width: 4,
          height: 15,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: context.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }

  /// 规则正文
  ///
  /// 主办方把条规一条条写着，用站点原文的换行排下来，不做列表化改写——
  /// 「・」和空行都是主办方自己打的，改成统一样式反而会看漏。
  Widget _buildDescription(
    BuildContext context,
    KakuyomuUserEventDetail detail,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final String text = kakuTranslate(detail.description);
    final bool collapsible = text.length > _collapseChars;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            text,
            maxLines: collapsible && !_bodyExpanded ? 14 : null,
            overflow: collapsible && !_bodyExpanded
                ? TextOverflow.ellipsis
                : TextOverflow.clip,
            style: context.bodySmall?.copyWith(height: 1.7),
          ),
          if (collapsible) ...<Widget>[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () {
                  setState(() {
                    _bodyExpanded = !_bodyExpanded;
                  });
                },
                child: Text(_bodyExpanded ? '收起' : '展开全文'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHowToApply(
    BuildContext context,
    KakuyomuUserEventDetail detail,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final String text = kakuTranslate(detail.howToApply);
    final bool collapsible = text.length > _collapseChars;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            text,
            maxLines: collapsible && !_howToExpanded ? 4 : null,
            overflow: collapsible && !_howToExpanded
                ? TextOverflow.ellipsis
                : TextOverflow.clip,
            style: context.bodySmall?.copyWith(height: 1.7),
          ),
          if (collapsible) ...<Widget>[
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () {
                  setState(() {
                    _howToExpanded = !_howToExpanded;
                  });
                },
                child: Text(_howToExpanded ? '收起' : '展开'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWorkCard(
    BuildContext context,
    KakuyomuUserEventWork work,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    // 作品卡滚进视口才排翻译，队列积压时先显示原文，避免几百条一起把队列拉长
    final String title = kakuTranslateWhenQueueFree(work.title);
    final List<String> meta = <String>[
      if (work.genreLabel.isNotEmpty)
        kakuTranslate(work.genreLabel, force: true),
      if (work.statusLabel.isNotEmpty)
        kakuTranslate(work.statusLabel, force: true),
      if (work.episodeCount > 0) '${work.episodeCount} 话',
      if (work.characterCount > 0) '${work.characterCount} 字',
      if (work.reviewPoints.isNotEmpty) work.reviewPoints,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openWork(work),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
                if (work.authorName.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    kakuCachedTranslation(work.authorName),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (work.hasCatchphrase) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    kakuCachedTranslation(work.catchphrase),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.labelSmall?.copyWith(
                      color: colorScheme.primary,
                    ),
                  ),
                ],
                if (work.hasIntroduction) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    kakuIntroPreview(work.introduction),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
                if (meta.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    meta.join(' · '),
                    style: context.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNotices(
    BuildContext context,
    KakuyomuUserEventDetail detail,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final String notice in detail.notices)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '・${kakuCachedTranslation(notice)}',
              style: context.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.6,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildError(BuildContext context, String message) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.groups_outlined,
              size: 40,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: context.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.tonal(
              onPressed: _load,
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}