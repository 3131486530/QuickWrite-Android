import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quick_write/core/services/dictionary/offline_dictionary.dart';
import 'package:quick_write/core/utils/typography_extension.dart';

/// 未覆盖片段
class _Gap {
  _Gap(this.text, this.count);

  final String text;
  final int count;
}

/// 译文测试页
///
/// 把一段日文粘进来，用当前已保存的离线词典即时翻译，并在下面列出译文里
/// 仍然残留的假名片段——这些就是词表没覆盖到的地方。按片段补词、再回来
/// 复测，就能形成「读译文 -> 发现缺口 -> 补词 -> 复测」的闭环。
class OfflineDictionaryTestPage extends StatefulWidget {
  const OfflineDictionaryTestPage({super.key, this.initialText});

  /// 打开时预填的日文（可传编辑器里的草稿）
  final String? initialText;

  @override
  State<OfflineDictionaryTestPage> createState() =>
      _OfflineDictionaryTestPageState();
}

class _OfflineDictionaryTestPageState extends State<OfflineDictionaryTestPage> {
  static const String _sample = '魔女の知識：炎リザードは後ろ二本足で立ち上がり、'
      '喉の奥の炎袋より炎を噴き出す大リザード。\n'
      '「お待たせしました！　炎リザードのテールステーキです！」\n'
      '「わー！　すごい！」';

  late final TextEditingController _controller;
  Timer? _debounce;
  String _translated = '';
  List<_Gap> _gaps = <_Gap>[];

  @override
  void initState() {
    super.initState();
    final String? seed = widget.initialText;
    _controller = TextEditingController(
      text: (seed == null || seed.trim().isEmpty) ? _sample : seed,
    );
    _runAsync();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _run);
  }

  Future<void> _runAsync() async {
    await OfflineDictionaryService.instance.ensureLoaded();
    _run();
  }

  void _run() {
    final String src = _controller.text;
    final String out = OfflineDictionaryService.instance.translate(src);
    if (!mounted) {
      return;
    }
    setState(() {
      _translated = out;
      _gaps = _collectGaps(src, out);
    });
  }

  static final RegExp _kana =
      RegExp(r'[\u3041-\u309f\u30a1-\u30fa\u30fc]+');

  /// 未覆盖片段：词表在原文里没认出来的词（未收录汉字串、假名串），
  /// 再并上译文里仍然残留的假名，按出现次数排序后供补词闭环使用。
  List<_Gap> _collectGaps(String src, String text) {
    final Map<String, int> counter = <String, int>{};
    for (final String tok
        in OfflineDictionaryService.instance.missingTokens(src)) {
      final String s = tok.trim();
      if (s.isEmpty || s == 'ー') {
        continue;
      }
      counter[s] = (counter[s] ?? 0) + 1;
    }
    for (final RegExpMatch m in _kana.allMatches(text)) {
      final String s = m.group(0) ?? '';
      if (s.isEmpty || s == 'ー') {
        continue;
      }
      counter[s] = (counter[s] ?? 0) + 1;
    }
    final List<_Gap> list = <_Gap>[
      for (final MapEntry<String, int> e in counter.entries) _Gap(e.key, e.value),
    ];
    list.sort((_Gap a, _Gap b) => b.count.compareTo(a.count));
    return list;
  }

  Future<void> _copy(String text, String tip) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tip)));
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('译文测试'),
        actions: <Widget>[
          IconButton(
            tooltip: '复制缺词清单',
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: _gaps.isEmpty
                ? null
                : () => _copy(
                      _gaps.map((_Gap gap) => '${gap.text}\t\t').join('\n'),
                      '缺词清单已复制，粘进词表后补中文与词性',
                    ),
          ),
          IconButton(
            tooltip: '用示例复测',
            icon: const Icon(Icons.restart_alt_rounded),
            onPressed: () {
              _controller.text = _sample;
              _runAsync();
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: <Widget>[
          Text(
            '粘贴日文段落，用当前已保存的词表即时翻译；下面的「未覆盖片段」'
            '就是需要补的词。',
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            minLines: 5,
            maxLines: 12,
            onChanged: _onChanged,
            style: context.bodyMedium,
            decoration: InputDecoration(
              labelText: '日文原文',
              alignLabelWithHint: true,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: '清空',
                icon: const Icon(Icons.clear_rounded),
                onPressed: () {
                  _controller.clear();
                  _run();
                },
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '译文 ${_translated.length} 字 · 未覆盖 ${_gaps.length} 种',
                  style: context.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => _copy(_translated, '译文已复制'),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('复制译文'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              _translated,
              style: context.bodyMedium?.copyWith(height: 1.6),
            ),
          ),
          const SizedBox(height: 16),
          if (_gaps.isEmpty)
            Row(
              children: <Widget>[
                Icon(Icons.check_circle_rounded,
                    size: 18, color: colorScheme.primary),
                const SizedBox(width: 6),
                Text('这段没有残留假名', style: context.bodySmall),
              ],
            )
          else ...<Widget>[
            Text(
              '未覆盖片段（按出现次数排序，点右侧复制后可直接新增词条）',
              style: context.titleSmall,
            ),
            const SizedBox(height: 4),
            for (final _Gap gap in _gaps.take(60))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(gap.text, style: context.bodyMedium),
                subtitle: Text('出现 ${gap.count} 次', style: context.bodySmall),
                trailing: IconButton(
                  tooltip: '复制',
                  icon: const Icon(Icons.content_copy_rounded, size: 18),
                  onPressed: () => _copy(gap.text, '已复制「${gap.text}」'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}