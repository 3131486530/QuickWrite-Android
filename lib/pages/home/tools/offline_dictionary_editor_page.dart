import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quick_write/core/services/dictionary/offline_dictionary.dart';
import 'package:quick_write/pages/home/tools/offline_dictionary_test_page.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:re_editor/re_editor.dart';

/// 词条行
///
/// [valid] 为 false 表示原始词表里这一行无法解析（缺少分隔符等），
/// 编辑器会原样保留并在保存时写回，避免编辑动作静默丢数据。
/// 词表第三列允许的词性取值，与引擎词性一致
const Set<String> _dictPosValues = <String>{
  'n',
  'v1',
  'v5',
  'vs',
  'a',
  'na',
  'adv',
  'nl',
  'pn',
  'prt',
  'conj',
  'num',
  'intj',
  'vk',
};

class _DictRow {
  _DictRow({
    required this.source,
    required this.target,
    required this.predicate,
    this.pos = '',
    this.valid = true,
    this.raw = '',
  });

  String source;
  String target;
  bool predicate;

  /// 第三列词性（n/v5/v1/a/na/adv…），空表示不标注
  String pos;
  bool valid;
  String raw;

  /// 右值为 ~ 表示译文里删掉这个词
  bool get isDrop => target.trim() == '~';

  /// 译文为空：从缺词清单导入后还没填中文的待补条目
  bool get isBlank => valid && target.trim().isEmpty;

  String get line {
    if (!valid) {
      return raw;
    }
    final String head = '${predicate ? '-' : ''}$source\t$target';
    return pos.isEmpty ? head : '$head\t$pos';
  }
}

/// 条目列表筛选维度
enum _RowFilter { all, predicate, drop, blank, invalid }

/// 词性分类维度：第三列词性归入大类，便于逐类核对与补词
enum _PosFilter { all, noun, verb, adj, na, adv, other }

/// 离线词典编辑页
///
/// 提供两种视图：
/// - 条目视图：虚拟化列表逐条查看、搜索、筛选、编辑、删除，适合上万条词表的日常维护
/// - 源码视图：复用章节编辑器同款的 re_editor 内核，直接批量改文本
///
/// 两个视图共享同一份数据：切换时按行重建，保存时写回 [OfflineDictionaryService]。
class OfflineDictionaryEditorPage extends StatefulWidget {
  const OfflineDictionaryEditorPage({super.key});

  @override
  State<OfflineDictionaryEditorPage> createState() =>
      _OfflineDictionaryEditorPageState();
}

class _OfflineDictionaryEditorPageState
    extends State<OfflineDictionaryEditorPage> {
  /// 全部词条，顺序即词表顺序
  final List<_DictRow> _rows = <_DictRow>[];

  /// 词表头部的注释行，保存时原样保留
  final List<String> _headers = <String>[];

  final TextEditingController _searchController = TextEditingController();

  /// 源码视图的编辑器内核
  ///
  /// 切到源码视图时整体重建，省去与条目视图逐行比对同步的开销。
  late final CodeLineEditingController _codeController;

  /// 重建控制器时递增，用作 CodeEditor 的 key，强制其挂载新控制器
  int _codeKey = 0;

  /// true 表示当前是源码视图
  bool _sourceMode = false;

  String _query = '';
  _RowFilter _filter = _RowFilter.all;

  /// 词性分类筛选
  _PosFilter _posFilter = _PosFilter.all;

  /// 词性分类计数缓存
  Map<_PosFilter, int>? _posStats;

  /// 已归类词性，用于「其他」分类判定
  static const Set<String> _knownPos = <String>{
    'n',
    'pn',
    'nl',
    'num',
    'v5',
    'v1',
    'vk',
    'vs',
    'aux',
    'a',
    'adj',
    'na',
    'adv',
    'prt',
    'intj',
    'conj',
  };

  /// 筛选后命中的行下标，查询或筛选变化时重算一次
  List<int> _visible = <int>[];

  /// 源码视图下的统计（列表视图用 _rows 现算）
  Map<String, int>? _sourceStats;

  /// 列表视图统计缓存
  Map<String, int>? _rowsStats;

  Timer? _debounce;
  bool _saving = false;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    final String text = OfflineDictionaryService.instance.rawText;
    _loadFromText(text);
    _codeController = CodeLineEditingController.fromText(text);
    _rebuildVisible();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  // ── 数据装载与输出 ──────────────────────────────────────────────

  /// 把纯文本词表拆成注释行与词条行
  void _loadFromText(String text) {
    _rows.clear();
    _headers.clear();
    _rowsStats = null;
    final List<String> lines = text.split('\n');
    for (final String rawLine in lines) {
      final String line = rawLine.replaceAll('\r', '');
      if (line.trim().isEmpty) {
        continue;
      }
      if (line.trimLeft().startsWith('#')) {
        _headers.add(line);
        continue;
      }
      final int tab = line.indexOf('\t');
      if (tab <= 0) {
        _rows.add(
          _DictRow(
            source: '',
            target: '',
            predicate: false,
            valid: false,
            raw: line,
          ),
        );
        continue;
      }
      final List<String> cells = line.split('\t');
      String source = cells.first.trim();
      String target = cells.length > 1 ? cells[1].trim() : '';
      String pos = '';
      if (cells.length > 2) {
        final String rest = cells.sublist(2).join('\t').trim();
        if (_dictPosValues.contains(rest)) {
          pos = rest;
        } else if (rest.isNotEmpty) {
          // 认不出的第三列并回译文，避免历史数据丢内容
          target = '$target\t$rest';
        }
      }
      bool predicate = false;
      if (source.startsWith('-')) {
        predicate = true;
        source = source.substring(1).trim();
      }
      if (source.isEmpty) {
        _rows.add(
          _DictRow(
            source: '',
            target: '',
            predicate: false,
            valid: false,
            raw: line,
          ),
        );
        continue;
      }
      _rows.add(
        _DictRow(
          source: source,
          target: target,
          predicate: predicate,
          pos: pos,
        ),
      );
    }
  }

  /// 把当前数据重新拼成纯文本词表
  String _composeText() {
    final StringBuffer buffer = StringBuffer();
    for (final String header in _headers) {
      buffer.writeln(header);
    }
    for (final _DictRow row in _rows) {
      buffer.writeln(row.line);
    }
    return buffer.toString();
  }

  /// 统计：有效条数、谓词条数、删除标记条数、异常行条数、重复原文条数
  ///
  /// 上万条词表每次重算代价不低，按需算一次后缓存，词条变动时失效。
  Map<String, int> _stats() {
    return _rowsStats ??= _computeStats();
  }

  Map<String, int> _computeStats() {
    int valid = 0;
    int predicate = 0;
    int drop = 0;
    int blank = 0;
    int invalid = 0;
    final Map<String, int> seen = <String, int>{};
    for (final _DictRow row in _rows) {
      if (!row.valid) {
        invalid++;
        continue;
      }
      valid++;
      if (row.predicate) {
        predicate++;
      }
      if (row.isDrop) {
        drop++;
      }
      if (row.isBlank) {
        blank++;
      }
      final String key = '${row.predicate ? '-' : ''}${row.source}';
      seen[key] = (seen[key] ?? 0) + 1;
    }
    int duplicate = 0;
    for (final int count in seen.values) {
      if (count > 1) {
        duplicate += count - 1;
      }
    }
    return <String, int>{
      'valid': valid,
      'predicate': predicate,
      'drop': drop,
      'blank': blank,
      'invalid': invalid,
      'duplicate': duplicate,
    };
  }

  /// 源码视图下按行统计译文为空（待补）的条目
  ///
  /// 不走 parse：空译文行会被解析层当成无效条目丢弃，统计结果会和条目视图对不上。
  int _countBlankLines(String text) {
    int blank = 0;
    for (final String rawLine in text.split('\n')) {
      final String line = rawLine.replaceAll('\r', '');
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) {
        continue;
      }
      final int tab = line.indexOf('\t');
      if (tab <= 0) {
        continue;
      }
      if (line.substring(tab + 1).trim().isEmpty) {
        blank++;
      }
    }
    return blank;
  }

  /// 源码视图下按解析结果统计
  Map<String, int> _statsFromText(String text) {
    final DictionaryParseResult result = OfflineDictionaryService.parse(text);
    int predicate = 0;
    int drop = 0;
    for (final DictionaryEntry entry in result.entries) {
      if (entry.predicate) {
        predicate++;
      }
      if (entry.target.trim() == '~') {
        drop++;
      }
    }
    return <String, int>{
      'valid': result.entryCount,
      'predicate': predicate,
      'drop': drop,
      'blank': _countBlankLines(text),
      'invalid': result.invalidLines.length,
      'duplicate': result.duplicateCount,
    };
  }

  /// 按当前查询与筛选重算可见行
  void _rebuildVisible() {
    final String query = _query.trim();
    final List<int> result = <int>[];
    for (int i = 0; i < _rows.length; i++) {
      final _DictRow row = _rows[i];
      bool hitFilter = true;
      if (_filter == _RowFilter.predicate) {
        hitFilter = row.valid && row.predicate;
      } else if (_filter == _RowFilter.drop) {
        hitFilter = row.valid && row.isDrop;
      } else if (_filter == _RowFilter.blank) {
        hitFilter = row.isBlank;
      } else if (_filter == _RowFilter.invalid) {
        hitFilter = !row.valid;
      }
      if (!hitFilter) {
        continue;
      }
      if (!_matchPos(row, _posFilter)) {
        continue;
      }
      if (query.isNotEmpty) {
        final bool hit =
            row.source.contains(query) ||
            row.target.contains(query) ||
            (!row.valid && row.raw.contains(query));
        if (!hit) {
          continue;
        }
      }
      result.add(i);
    }
    _visible = result;
  }

  /// 列表改动后刷新可见集合与脏标记
  void _refresh({bool dirty = true}) {
    setState(() {
      _rowsStats = null;
      _posStats = null;
      _rebuildVisible();
      if (dirty) {
        _dirty = true;
      }
    });
  }

  // ── 交互 ──────────────────────────────────────────────────────

  void _handleSourceChanged(CodeLineEditingValue value) {
    _markDirty();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) {
        return;
      }
      setState(() {
        _sourceStats = _statsFromText(_codeController.text);
      });
    });
  }

  void _markDirty() {
    if (_dirty) {
      return;
    }
    setState(() => _dirty = true);
  }

  /// 把一段文本灌进源码视图的编辑器，并让其重新挂载（避免内核内部缓存与文本不一致）
  void _syncSourceEditor(String text) {
    _codeController.text = text;
    _codeKey++;
  }

  /// 视图切换：切到源码前把列表数据刷进编辑器，切回列表前重新解析
  void _switchMode(bool sourceMode) {
    if (sourceMode == _sourceMode) {
      return;
    }
    if (sourceMode) {
      final String text = _composeText();
      setState(() {
        _syncSourceEditor(text);
        _sourceMode = true;
        _sourceStats = _statsFromText(text);
      });
    } else {
      final String text = _codeController.text;
      _loadFromText(text);
      setState(() {
        _sourceMode = false;
        _rebuildVisible();
      });
    }
  }

  /// 扫描一段日文里的未收录词，勾选后补成待补译文的词条
  ///
  /// 用编辑器里当前这份词表现场建索引扫描（不落盘、不改动已保存的词表），
  /// 按出现次数排序；补进来的条目复用「待补译文」筛选，填好译文再保存。
  Future<void> _scanMissing() async {
    final TextEditingController inputController = TextEditingController();
    final String dictionaryText =
        _sourceMode ? _codeController.text : _composeText();
    final Set<String> known = <String>{
      for (final _DictRow row in _rows)
        if (row.valid) row.source,
    };
    Map<String, int> hits = <String, int>{};
    final Set<String> picked = <String>{};
    bool busy = false;
    bool scanned = false;
    String? error;

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            void scan() {
              final String body = inputController.text;
              if (body.trim().isEmpty) {
                setDialogState(() => error = '先粘贴要扫描的日文');
                return;
              }
              setDialogState(() {
                busy = true;
                error = null;
              });
              List<String> tokens = const <String>[];
              try {
                tokens = OfflineDictionaryService.instance
                    .scanMissing(dictionaryText, body);
              } catch (e) {
                setDialogState(() {
                  busy = false;
                  error = '扫描失败：$e';
                });
                return;
              }
              final Map<String, int> counter = <String, int>{};
              for (final String token in tokens) {
                final String word = token.trim();
                if (word.isEmpty || known.contains(word)) {
                  continue;
                }
                counter[word] = (counter[word] ?? 0) + 1;
              }
              final List<MapEntry<String, int>> sorted = counter.entries.toList()
                ..sort((MapEntry<String, int> a, MapEntry<String, int> b) {
                  final int byCount = b.value.compareTo(a.value);
                  if (byCount != 0) {
                    return byCount;
                  }
                  return b.key.length.compareTo(a.key.length);
                });
              setDialogState(() {
                hits = <String, int>{
                  for (final MapEntry<String, int> e in sorted) e.key: e.value,
                };
                busy = false;
                scanned = true;
              });
            }

            return AlertDialog(
              title: const Text('扫描未收录词'),
              content: SizedBox(
                width: 420,
                height: 460,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TextField(
                      controller: inputController,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: '要扫描的日文',
                        hintText: '粘贴一段日文原文',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        FilledButton.tonal(
                          onPressed: busy ? null : scan,
                          child: Text(busy ? '扫描中…' : '扫描'),
                        ),
                        const SizedBox(width: 8),
                        if (scanned && hits.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              setDialogState(() {
                                picked
                                  ..clear()
                                  ..addAll(hits.keys);
                              });
                            },
                            child: Text('全选 ${hits.length} 个'),
                          ),
                      ],
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: hits.isEmpty
                          ? Center(
                              child: Text(
                                scanned ? '这段日文没有未收录词' : '扫描后在这里勾选要补的词',
                                style: context.bodySmall?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                            )
                          : ListView.builder(
                              itemCount: hits.length,
                              itemBuilder: (BuildContext context, int index) {
                                final String word = hits.keys.elementAt(index);
                                final int count = hits[word] ?? 0;
                                return CheckboxListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  value: picked.contains(word),
                                  onChanged: (bool? value) {
                                    setDialogState(() {
                                      if (value == true) {
                                        picked.add(word);
                                      } else {
                                        picked.remove(word);
                                      }
                                    });
                                  },
                                  title: Text(word),
                                  subtitle: Text('出现 $count 次'),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: Text('加入词表（${picked.length}）'),
                ),
              ],
            );
          },
        );
      },
    );
    inputController.dispose();
    if (confirmed != true || picked.isEmpty) {
      return;
    }
    final Map<String, int> existing = <String, int>{};
    for (int i = 0; i < _rows.length; i++) {
      if (_rows[i].valid) {
        existing[_rows[i].source] = i;
      }
    }
    int added = 0;
    for (final String word in picked) {
      if (existing.containsKey(word)) {
        continue;
      }
      _rows.add(
        _DictRow(
          source: word,
          target: '',
          predicate: false,
        ),
      );
      added++;
    }
    setState(() {
      _filter = _RowFilter.blank;
      _rebuildVisible();
    });
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已补 $added 条待补译文的词条，填完译文再保存')),
    );
  }

  /// 打开译文测试页，用当前词表试译一段日文
  Future<void> _openTranslateTest() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext routeContext) => OfflineDictionaryTestPage(
          initialText: _sampleForTest,
        ),
      ),
    );
  }

  /// 测试页预填文本：优先用源码视图里的内容
  String get _sampleForTest => _sourceMode ? _codeController.text : '';

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final Map<String, int> pendingStats = _sourceMode
        ? (_sourceStats ?? _statsFromText(_codeController.text))
        : _stats();
    final int pending = pendingStats['blank'] ?? 0;
    if (pending > 0) {
      setState(() {
        _filter = _RowFilter.blank;
        _rebuildVisible();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('还有 $pending 条待补译文，补完再保存')),
      );
      return;
    }
    setState(() => _saving = true);
    final String text = _sourceMode ? _codeController.text : _composeText();
    final DictionaryParseResult result = await OfflineDictionaryService.instance
        .saveText(text);
    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      _dirty = false;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已保存 ${result.entryCount} 条词典条目')));
    Navigator.of(context).pop(true);
  }

  Future<void> _confirmLeave() async {
    final bool? discard = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('放弃修改？'),
          content: const Text('词表改动尚未保存，退出后将恢复为上次保存的内容。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('放弃修改'),
            ),
          ],
        );
      },
    );
    if (discard == true && mounted) {
      Navigator.of(context).pop(false);
    }
  }

  /// 新增或编辑一条词条
  Future<void> _showEditDialog({int? index}) async {
    final _DictRow? origin = index == null ? null : _rows[index];
    final String originTarget = origin == null
        ? ''
        : (origin.isDrop ? '' : origin.target);
    final TextEditingController sourceController = TextEditingController(
      text: origin?.source ?? '',
    );
    final TextEditingController targetController = TextEditingController(
      text: originTarget,
    );
    bool predicate = origin?.predicate ?? false;
    bool drop = origin?.isDrop ?? false;
    String pos = origin?.pos ?? '';
    String? error;

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            return AlertDialog(
              title: Text(origin == null ? '新增词条' : '编辑词条'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TextField(
                      controller: sourceController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: '日文原文',
                        hintText: '例如：食べる',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: targetController,
                      enabled: !drop,
                      decoration: InputDecoration(
                        labelText: '中文译文',
                        hintText: drop ? '该词会被删掉' : '例如：吃',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: pos.isEmpty ? null : pos,
                      decoration: const InputDecoration(
                        labelText: '词性（可选，写回第三列）',
                        border: OutlineInputBorder(),
                      ),
                      items: <DropdownMenuItem<String>>[
                        const DropdownMenuItem<String>(
                          value: '',
                          child: Text('不标注'),
                        ),
                        for (final String value in _dictPosValues.toList()
                          ..sort())
                          DropdownMenuItem<String>(
                            value: value,
                            child: Text(value),
                          ),
                      ],
                      onChanged: (String? value) {
                        setDialogState(() => pos = value ?? '');
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('谓词（动词/形容词）'),
                      subtitle: const Text('翻译后自动吃掉 た/て/ます/ない 等活用后缀'),
                      value: predicate,
                      onChanged: (bool value) {
                        setDialogState(() => predicate = value);
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('中文里删掉该词'),
                      subtitle: const Text('用于は/を/の 这类中文不需要的成分'),
                      value: drop,
                      onChanged: (bool value) {
                        setDialogState(() => drop = value);
                      },
                    ),
                    if (error != null) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () {
                    final String source = sourceController.text.trim();
                    final String target = targetController.text.trim();
                    if (source.isEmpty) {
                      setDialogState(() => error = '日文原文不能为空');
                      return;
                    }
                    if (source.contains('\t') || source.contains('\n')) {
                      setDialogState(() => error = '日文原文不能包含制表符或换行');
                      return;
                    }
                    if (!drop && target.isEmpty) {
                      setDialogState(() => error = '中文译文不能为空，或打开「删掉该词」');
                      return;
                    }
                    setDialogState(() => error = null);
                    final String normalized = drop
                        ? '~'
                        : target.replaceAll('\t', ' ').replaceAll('\n', ' ');
                    if (origin == null) {
                      _rows.add(
                        _DictRow(
                          source: source,
                          target: normalized,
                          predicate: predicate,
                          pos: pos,
                        ),
                      );
                    } else {
                      origin.source = source;
                      origin.target = normalized;
                      origin.predicate = predicate;
                      origin.pos = pos;
                      origin.valid = true;
                      origin.raw = '';
                    }
                    Navigator.of(dialogContext).pop(true);
                  },
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );
    sourceController.dispose();
    targetController.dispose();
    if (confirmed == true) {
      _refresh();
    }
  }

  Future<void> _deleteRow(int index) async {
    if (index >= _rows.length) {
      return;
    }
    final _DictRow row = _rows[index];
    final String label = row.valid ? row.source : row.raw;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('删除该词条？'),
          content: Text(label),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
    if (confirmed == true && index < _rows.length) {
      _rows.removeAt(index);
      _refresh();
    }
  }

  /// 粘贴一段词表文本合并进当前词表：原文已存在则更新译文
  Future<void> _importFromText() async {
    final TextEditingController controller = TextEditingController();
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('导入词表'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('每行「日文 分隔符 中文」，与现有词表合并；原文相同的条目会被新译文覆盖。'),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                minLines: 6,
                maxLines: 12,
                decoration: const InputDecoration(
                  hintText: '食べる\t吃',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('合并'),
            ),
          ],
        );
      },
    );
    final String text = controller.text;
    controller.dispose();
    if (confirmed != true || text.trim().isEmpty) {
      return;
    }

    final Map<String, int> existing = <String, int>{};
    for (int i = 0; i < _rows.length; i++) {
      final _DictRow row = _rows[i];
      if (!row.valid) {
        continue;
      }
      existing['${row.predicate ? '-' : ''}${row.source}'] = i;
    }
    int added = 0;
    int updated = 0;
    int pending = 0;
    for (final String rawLine in text.split('\n')) {
      final String line = rawLine.replaceAll('\r', '').trimRight();
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) {
        continue;
      }
      final int tab = line.indexOf('\t');
      if (tab <= 0) {
        continue;
      }
      final List<String> cells = line.split('\t');
      String source = cells.first.trim();
      String target = cells.length > 1 ? cells[1].trim() : '';
      String pos = '';
      if (cells.length > 2) {
        final String rest = cells.sublist(2).join('\t').trim();
        if (_dictPosValues.contains(rest)) {
          pos = rest;
        } else if (rest.isNotEmpty) {
          // 认不出的第三列并回译文，避免历史数据丢内容
          target = '$target\t$rest';
        }
      }
      bool predicate = false;
      if (source.startsWith('-')) {
        predicate = true;
        source = source.substring(1).trim();
      }
      if (source.isEmpty) {
        continue;
      }
      // 译文为空视为待补词条：试译页「复制缺词清单」导出的就是这种空译文行，
      // 之前整行丢弃会让缺词清单导入后什么也没留下。
      final bool blankTarget = target.isEmpty;
      final String key = '${predicate ? '-' : ''}$source';
      final int? hit = existing[key];
      if (hit != null && hit < _rows.length) {
        final bool hasTarget = _rows[hit].target.trim().isNotEmpty;
        // 空译文只用来占位（缺词清单），不能把已有译文覆盖成空
        if (blankTarget && hasTarget) {
          continue;
        }
        _rows[hit].target = target;
        _rows[hit].predicate = predicate;
        updated++;
      } else {
        existing[key] = _rows.length;
        _rows.add(
          _DictRow(
            source: source,
            target: target,
            predicate: predicate,
            pos: pos,
          ),
        );
        added++;
        if (blankTarget) {
          pending++;
        }
      }
    }
    _refresh();
    if (!mounted) {
      return;
    }
    if (pending > 0) {
      // 导入的全是缺词：直接切到待补筛选，省得再手动找
      setState(() {
        _filter = _RowFilter.blank;
        _rebuildVisible();
      });
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pending > 0
              ? '导入完成：新增 $added 条（其中 $pending 条待补译文），更新 $updated 条'
              : '导入完成：新增 $added 条，更新 $updated 条',
        ),
      ),
    );
  }

  /// 自动服务：体检当前词表，并把引擎在真实翻译里积累的未覆盖片段转成待补词条
  ///
  /// 不需要导入导出、也不需要另外粘一段日文来扫描：缺口池来自用户自己在应用里
  /// 翻译过的正文，词性按词形自动预填，用户只剩填中文这一件事。
  Future<void> _autoService() async {
    final OfflineDictionaryService engine = OfflineDictionaryService.instance;
    final String text = _sourceMode ? _codeController.text : _composeText();
    final Map<String, Object> report = engine.autoDiagnose(text);
    final List<List<String>> gaps = engine.autoSuggestFromGaps(limit: 300);
    final int entries = report['entries'] as int? ?? 0;
    final int emptyTarget = report['emptyTarget'] as int? ?? 0;
    final int kanaTarget = report['kanaTarget'] as int? ?? 0;
    final int dupSource = report['dupSource'] as int? ?? 0;
    final int missingPos = report['missingPos'] as int? ?? 0;
    final String summary = '词条 $entries · 空译文 $emptyTarget · 译文仍是假名 $kanaTarget'
        ' · 重复 $dupSource · 缺词性 $missingPos · 待补缺口 ${gaps.length}';
    if (!mounted) {
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('自动体检与补词'),
        content: Text(
          '$summary\n\n'
          '确认后会：\n'
          '1. 清掉空译文与译文仍为假名的坏条目；\n'
          '2. 去掉重复词条；\n'
          '3. 把待补缺口加入清单（词性已预填）并切到「待补译文」筛选。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('执行'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    final String repaired = engine.autoRepairDictionary(text);
    final List<_DictRow> next = <_DictRow>[];
    for (final String rawLine in repaired.split('\n')) {
      final String line = rawLine.replaceAll('\r', '').trimRight();
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) {
        continue;
      }
      final List<String> cells = line.split('\t');
      if (cells.length < 2) {
        continue;
      }
      String source = cells[0].trim();
      bool predicate = false;
      if (source.startsWith('-')) {
        predicate = true;
        source = source.substring(1).trim();
      }
      if (source.isEmpty) {
        continue;
      }
      next.add(_DictRow(
        source: source,
        target: cells[1].trim(),
        predicate: predicate,
        pos: cells.length > 2 ? cells[2].trim() : '',
      ));
    }
    final int repairedCount = _rows.length - next.length;
    final Set<String> known = <String>{
      for (final _DictRow row in next) row.source,
    };
    int added = 0;
    for (final List<String> gap in gaps) {
      if (gap.length < 3) {
        continue;
      }
      final String source = gap[0];
      if (source.isEmpty || known.contains(source)) {
        continue;
      }
      known.add(source);
      next.add(_DictRow(
        source: source,
        target: '',
        predicate: false,
        pos: gap[2],
      ));
      added++;
    }
    _rows
      ..clear()
      ..addAll(next);
    _refresh();
    if (!mounted) {
      return;
    }
    setState(() {
      _filter = _RowFilter.blank;
      _rebuildVisible();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('体检完成：清理 $repairedCount 条，新增待补 $added 条'),
      ),
    );
  }

  Future<void> _exportToClipboard() async {
    final String text = _sourceMode ? _codeController.text : _composeText();
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('词表已复制到剪贴板')));
  }

  /// 原文重复的条目只保留最后一条，与解析时的覆盖规则一致
  /// 词表质量体检与清洗：删掉会污染译文的坏条目，把没翻出来的条目打回待补。
  ///
  /// 坏条目有三类，都是实测会直接拉低译文质量的：
  /// 1. 原文是纯假名却标成名词/形容词的语法碎片（んだ→的、のに→虽然），
  ///    命中后会把助动词链拆碎，译文出现「说的什么的老爸」这种断句；
  /// 2. 原文为空或无效行；
  /// 3. 译文仍是日文假名（涌い→涌い），等于没翻译，留着只会拉低可读性。
  Future<void> _healthClean() async {
    final RegExp kanaOnly =
        RegExp(r'^[\u3041-\u309f\u30a1-\u30ff\u30fc]+$');
    final RegExp kanaAny = RegExp(r'[\u3041-\u309f]');
    final List<_DictRow> next = <_DictRow>[];
    final Set<String> seen = <String>{};
    int junk = 0;
    int blankCleared = 0;
    int kanaCleared = 0;
    int dup = 0;
    for (final _DictRow row in _rows) {
      final String src = row.source.trim();
      if (!row.valid || src.isEmpty) {
        junk++;
        continue;
      }
      final bool solidPos = row.pos == 'n' || row.pos == 'a' || row.pos == 'na';
      if (kanaOnly.hasMatch(src) && solidPos) {
        junk++;
        continue;
      }
      final String key = '${row.predicate ? '-' : ''}$src';
      if (!seen.add(key)) {
        dup++;
        continue;
      }
      final String tgt = row.target.trim();
      if (tgt.isEmpty || tgt == '~') {
        if (tgt.isEmpty && !row.predicate && row.pos.isEmpty) {
          blankCleared++;
          continue;
        }
        next.add(row);
        continue;
      }
      if (kanaAny.hasMatch(tgt.replaceAll(RegExp(r'[\u30a1-\u30ff]'), ''))) {
        // 译文残留平假名说明没翻出来，清空打回「待补译文」筛选项
        kanaCleared++;
        next.add(_DictRow(
          source: row.source,
          target: '',
          predicate: row.predicate,
          pos: row.pos,
        ));
        continue;
      }
      next.add(row);
    }
    if (junk + blankCleared + kanaCleared + dup == 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('词表状态良好，没有可清理条目')));
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('词表质量体检'),
          content: Text('语法碎片/无效行 $junk 条\n'
              '空占位 $blankCleared 条\n'
              '译文仍是假名 $kanaCleared 条（清空后转入待补）\n'
              '重复 $dup 条\n\n'
              '确认后一起清理，词条数将从 ${_rows.length} 变成 ${next.length}。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('清理'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }
    _rows
      ..clear()
      ..addAll(next);
    if (kanaCleared > 0) {
      _filter = _RowFilter.blank;
    }
    _refresh();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('已清理 ${junk + blankCleared + kanaCleared + dup} 条，'
          '$kanaCleared 条转入待补译文'),
    ));
  }

  /// 把引擎累积的未收录缺口导出成待补模板（日文 + 空译文 + 预填词性），
  /// 直接粘回导入框就能继续补词。
  Future<void> _exportGaps() async {
    final OfflineDictionaryService engine = OfflineDictionaryService.instance;
    final List<List<String>> gaps = engine.autoSuggestFromGaps(limit: 500);
    if (gaps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('缺口池是空的，先在下面用译文测试跑几句日文')));
      return;
    }
    final Set<String> known = <String>{
      for (final _DictRow row in _rows) row.source,
    };
    final StringBuffer sb = StringBuffer();
    int count = 0;
    for (final List<String> gap in gaps) {
      if (gap.length < 3) {
        continue;
      }
      final String src = gap[0];
      if (src.isEmpty || known.contains(src)) {
        continue;
      }
      known.add(src);
      sb.writeln('$src\t\t${gap[2]}');
      count++;
    }
    if (count == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('缺口都已在词表里，没有新增')));
      return;
    }
    await Clipboard.setData(ClipboardData(text: sb.toString()));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已复制 $count 条待补缺口到剪贴板（词性已预填）')));
  }

  Future<void> _dedupe() async {
    final Map<String, int> lastIndex = <String, int>{};
    for (int i = 0; i < _rows.length; i++) {
      final _DictRow row = _rows[i];
      if (!row.valid) {
        continue;
      }
      lastIndex['${row.predicate ? '-' : ''}${row.source}'] = i;
    }
    int removeCount = 0;
    for (int i = 0; i < _rows.length; i++) {
      final _DictRow row = _rows[i];
      if (!row.valid) {
        continue;
      }
      final String key = '${row.predicate ? '-' : ''}${row.source}';
      if (lastIndex[key] != i) {
        removeCount++;
      }
    }
    if (removeCount == 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有重复条目')));
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('去重整理？'),
          content: Text('将删除 $removeCount 条重复原文，保留后出现的那条。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('整理'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }
    final List<_DictRow> kept = <_DictRow>[];
    for (int i = 0; i < _rows.length; i++) {
      final _DictRow row = _rows[i];
      if (!row.valid) {
        kept.add(row);
        continue;
      }
      final String key = '${row.predicate ? '-' : ''}${row.source}';
      if (lastIndex[key] == i) {
        kept.add(row);
      }
    }
    _rows
      ..clear()
      ..addAll(kept);
    _refresh();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已删除 $removeCount 条重复条目')));
  }

  /// 一次性清掉无法解析的行
  Future<void> _removeInvalid() async {
    int count = 0;
    for (final _DictRow row in _rows) {
      if (!row.valid) {
        count++;
      }
    }
    if (count == 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有格式异常的行')));
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('删除异常行？'),
          content: Text('将删除 $count 行无法解析的内容（缺少分隔符）。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }
    _rows.removeWhere((_DictRow row) => !row.valid);
    _refresh();
  }

  /// 按原文排序，方便人工核对
  void _sortBySource() {
    final List<_DictRow> validRows = _rows
        .where((_DictRow row) => row.valid)
        .toList();
    final List<_DictRow> invalidRows = _rows
        .where((_DictRow row) => !row.valid)
        .toList();
    validRows.sort((_DictRow a, _DictRow b) {
      final int bySource = a.source.compareTo(b.source);
      if (bySource != 0) {
        return bySource;
      }
      if (a.predicate == b.predicate) {
        return 0;
      }
      return a.predicate ? 1 : -1;
    });
    _rows
      ..clear()
      ..addAll(validRows)
      ..addAll(invalidRows);
    _refresh();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已按原文排序')));
  }

  Future<void> _restoreSeed() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('恢复内置词表？'),
          content: const Text('当前词表会被内置词表覆盖，自定义条目无法找回。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('覆盖'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }
    final DictionaryParseResult result = await OfflineDictionaryService.instance
        .restoreSeed();
    if (!mounted) {
      return;
    }
    final String text = OfflineDictionaryService.instance.rawText;
    _loadFromText(text);
    setState(() {
      _syncSourceEditor(text);
      _sourceMode = false;
      _rebuildVisible();
      _dirty = false;
      _sourceStats = null;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已恢复内置词表，共 ${result.entryCount} 条')));
  }

  // ── 构建 ──────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) {
          return;
        }
        _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: colorScheme.surface,
        floatingActionButton: _sourceMode
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _showEditDialog(),
                icon: const Icon(Icons.add_rounded),
                label: const Text('新增词条'),
              ),
        body: SafeArea(
          child: Column(
            children: <Widget>[
              _buildHeader(context, colorScheme),
              _buildToolbar(context, colorScheme),
              Expanded(
                child: _sourceMode
                    ? _buildSourceEditor()
                    : _buildEntryList(context, colorScheme),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 12, 4),
      child: Row(
        children: <Widget>[
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: '返回',
            onPressed: () {
              if (_dirty) {
                _confirmLeave();
              } else {
                Navigator.of(context).pop(false);
              }
            },
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '编辑词典',
                  style: context.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '每行「日文 分隔符 中文 [分隔符 词性]」，- 前缀为谓词，~ 表示删掉该词',
                  style: context.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (String value) {
              if (value == 'import') {
                _importFromText();
              } else if (value == 'export') {
                _exportToClipboard();
              } else if (value == 'auto') {
                _autoService();
              } else if (value == 'scan') {
                _scanMissing();
              } else if (value == 'test') {
                _openTranslateTest();
              } else if (value == 'health') {
                _healthClean();
              } else if (value == 'gaps') {
                _exportGaps();
              } else if (value == 'dedupe') {
                _dedupe();
              } else if (value == 'invalid') {
                _removeInvalid();
              } else if (value == 'sort') {
                _sortBySource();
              } else if (value == 'restore') {
                _restoreSeed();
              } else if (value == 'maint') {
                _openMaintenanceMenu();
              }
            },
            itemBuilder: (BuildContext context) =>
                const <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'auto',
                    child: Text('一键体检与自动补词'),
                  ),
                  PopupMenuItem<String>(
                    value: 'scan',
                    child: Text('扫描未收录词…'),
                  ),
                  PopupMenuItem<String>(
                    value: 'test',
                    child: Text('译文测试…'),
                  ),
                  PopupMenuItem<String>(value: 'import', child: Text('导入词表…')),
                  PopupMenuItem<String>(
                    value: 'gaps',
                    child: Text('导出待补缺口…'),
                  ),
                  PopupMenuDivider(),
                  PopupMenuItem<String>(
                    value: 'maint',
                    child: Text('维护工具…'),
                  ),
                ],
          ),
          FilledButton.tonalIcon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_rounded, size: 18),
            label: const Text('保存'),
          ),
        ],
      ),
    );
  }

  /// 视图切换 + 统计 + 搜索 + 筛选
  Widget _buildToolbar(BuildContext context, ColorScheme colorScheme) {
    final Map<String, int> stats = _sourceMode
        ? (_sourceStats ?? _statsFromText(_codeController.text))
        : _stats();
    final bool hasProblem = (stats['invalid'] ?? 0) > 0;
    final bool hasDuplicate = (stats['duplicate'] ?? 0) > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Row(
            children: <Widget>[
              _modeChip('条目', Icons.list_alt_rounded, false),
              const SizedBox(width: 8),
              _modeChip('源码', Icons.code_rounded, true),
              const Spacer(),
              Text(
                '${stats['valid'] ?? 0} 条',
                style: context.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            children: <Widget>[
              _statChip(
                context,
                '谓词',
                stats['predicate'] ?? 0,
                colorScheme.onSurfaceVariant,
              ),
              _statChip(
                context,
                '删除标记',
                stats['drop'] ?? 0,
                colorScheme.onSurfaceVariant,
              ),
              _statChip(
                context,
                '待补译文',
                stats['blank'] ?? 0,
                (stats['blank'] ?? 0) > 0
                    ? colorScheme.error
                    : colorScheme.onSurfaceVariant,
              ),
              _statChip(
                context,
                '重复',
                stats['duplicate'] ?? 0,
                hasDuplicate
                    ? colorScheme.tertiary
                    : colorScheme.onSurfaceVariant,
              ),
              _statChip(
                context,
                '异常行',
                stats['invalid'] ?? 0,
                hasProblem ? colorScheme.error : colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
        if (!_sourceMode) ...<Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: TextField(
              controller: _searchController,
              onChanged: (String value) {
                setState(() {
                  _query = value;
                  _rebuildVisible();
                });
              },
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _query = '';
                            _rebuildVisible();
                          });
                        },
                      ),
                hintText: '搜索原文或译文',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  _filterChip('全部', _RowFilter.all),
                  const SizedBox(width: 8),
                  _filterChip('谓词', _RowFilter.predicate),
                  const SizedBox(width: 8),
                  _filterChip('删除标记', _RowFilter.drop),
                  const SizedBox(width: 8),
                  _filterChip('待补译文', _RowFilter.blank),
                  const SizedBox(width: 8),
                  _filterChip('异常行', _RowFilter.invalid),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  _posChip('词性：全部', _PosFilter.all),
                  const SizedBox(width: 8),
                  _posChip(_posLabel('名词', _PosFilter.noun), _PosFilter.noun),
                  const SizedBox(width: 8),
                  _posChip(_posLabel('动词', _PosFilter.verb), _PosFilter.verb),
                  const SizedBox(width: 8),
                  _posChip(_posLabel('形容词', _PosFilter.adj), _PosFilter.adj),
                  const SizedBox(width: 8),
                  _posChip(_posLabel('形容动词', _PosFilter.na), _PosFilter.na),
                  const SizedBox(width: 8),
                  _posChip(_posLabel('副词', _PosFilter.adv), _PosFilter.adv),
                  const SizedBox(width: 8),
                  _posChip(_posLabel('其他', _PosFilter.other), _PosFilter.other),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _statChip(BuildContext context, String label, int count, Color color) {
    return Text(
      '$label $count',
      style: context.bodySmall?.copyWith(color: color, height: 1.4),
    );
  }

  /// 条目视图 / 源码视图切换
  Widget _modeChip(String label, IconData icon, bool sourceMode) {
    return FilterChip(
      avatar: Icon(icon, size: 18),
      showCheckmark: false,
      label: Text(label),
      selected: _sourceMode == sourceMode,
      onSelected: (bool selected) {
        if (!selected) {
          return;
        }
        _switchMode(sourceMode);
      },
    );
  }

  Widget _filterChip(String label, _RowFilter filter) {
    return FilterChip(
      label: Text(label),
      selected: _filter == filter,
      onSelected: (bool selected) {
        setState(() {
          _filter = selected ? filter : _RowFilter.all;
          _rebuildVisible();
        });
      },
    );
  }

  /// 词性分类 chip，标签带该分类条数
  Widget _posChip(String label, _PosFilter filter) {
    return FilterChip(
      label: Text(label),
      selected: _posFilter == filter,
      onSelected: (bool selected) {
        setState(() {
          _posFilter = selected ? filter : _PosFilter.all;
          _rebuildVisible();
        });
      },
    );
  }

  /// 分类标签：条数为 0 时只显示名称
  String _posLabel(String name, _PosFilter filter) {
    final int count = _posCounts()[filter] ?? 0;
    return count > 0 ? '$name $count' : name;
  }

  /// 各词性分类条数，列表变化后重算一次
  Map<_PosFilter, int> _posCounts() {
    final Map<_PosFilter, int>? cached = _posStats;
    if (cached != null) {
      return cached;
    }
    final Map<_PosFilter, int> counts = <_PosFilter, int>{};
    for (final _PosFilter filter in _PosFilter.values) {
      counts[filter] = 0;
    }
    for (final _DictRow row in _rows) {
      for (final _PosFilter filter in _PosFilter.values) {
        if (_matchPos(row, filter)) {
          counts[filter] = (counts[filter] ?? 0) + 1;
        }
      }
    }
    _posStats = counts;
    return counts;
  }

  /// 判断条目是否命中词性分类
  bool _matchPos(_DictRow row, _PosFilter filter) {
    if (filter == _PosFilter.all) {
      return true;
    }
    if (!row.valid) {
      return false;
    }
    final String pos = row.pos;
    if (filter == _PosFilter.noun) {
      return pos == 'n' || pos == 'pn' || pos == 'nl' || pos == 'num';
    }
    if (filter == _PosFilter.verb) {
      return pos == 'v5' ||
          pos == 'v1' ||
          pos == 'vk' ||
          pos == 'vs' ||
          pos == 'aux';
    }
    if (filter == _PosFilter.adj) {
      return pos == 'a' || pos == 'adj';
    }
    if (filter == _PosFilter.na) {
      return pos == 'na';
    }
    if (filter == _PosFilter.adv) {
      return pos == 'adv' || pos == 'prt' || pos == 'intj' || pos == 'conj';
    }
    return !_knownPos.contains(pos);
  }

  /// 只整理词表格式、与自动翻译无关的动作收进二级入口
  Future<void> _openMaintenanceMenu() async {
    final String? action = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => SimpleDialog(
        title: const Text('维护工具'),
        children: <Widget>[
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('health'),
            child: const Text('词表质量体检…'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('dedupe'),
            child: const Text('去重整理'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('sort'),
            child: const Text('按原文排序'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('invalid'),
            child: const Text('删除异常行'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('export'),
            child: const Text('复制全部到剪贴板'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('restore'),
            child: const Text('恢复内置词表'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) {
      return;
    }
    if (action == 'health') {
      _healthClean();
    } else if (action == 'dedupe') {
      _dedupe();
    } else if (action == 'sort') {
      _sortBySource();
    } else if (action == 'invalid') {
      _removeInvalid();
    } else if (action == 'export') {
      _exportToClipboard();
    } else if (action == 'restore') {
      _restoreSeed();
    }
  }

  Widget _buildSourceEditor() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: CodeEditor(
        key: ValueKey<int>(_codeKey),
        controller: _codeController,
        wordWrap: true,
        onChanged: _handleSourceChanged,
      ),
    );
  }

  Widget _buildEntryList(BuildContext context, ColorScheme colorScheme) {
    if (_visible.isEmpty) {
      return Center(
        child: Text(
          _rows.isEmpty ? '词表为空，点右下角新增词条' : '没有匹配的条目',
          style: context.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
      itemCount: _visible.length,
      separatorBuilder: (BuildContext context, int index) => Divider(
        height: 1,
        color: colorScheme.outlineVariant.withValues(alpha: 0.4),
      ),
      itemBuilder: (BuildContext context, int position) {
        final int index = _visible[position];
        if (index >= _rows.length) {
          return const SizedBox.shrink();
        }
        return _buildEntryTile(context, colorScheme, index, _rows[index]);
      },
    );
  }

  Widget _buildEntryTile(
    BuildContext context,
    ColorScheme colorScheme,
    int index,
    _DictRow row,
  ) {
    if (!row.valid) {
      return ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        leading: Icon(
          Icons.error_outline_rounded,
          size: 18,
          color: colorScheme.error,
        ),
        title: Text(
          row.raw,
          style: context.bodyMedium?.copyWith(color: colorScheme.error),
        ),
        subtitle: Text(
          '缺少分隔符，这一行不会参与翻译',
          style: context.bodySmall?.copyWith(color: colorScheme.error),
        ),
        trailing: IconButton(
          tooltip: '删除',
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
          onPressed: () => _deleteRow(index),
        ),
      );
    }
    final List<Widget> badges = <Widget>[];
    if (row.predicate) {
      badges.add(
        _badge(
          context,
          '谓词',
          colorScheme.secondaryContainer,
          colorScheme.onSecondaryContainer,
        ),
      );
    }
    if (row.isDrop) {
      badges.add(
        _badge(
          context,
          '删除',
          colorScheme.tertiaryContainer,
          colorScheme.onTertiaryContainer,
        ),
      );
    }
    if (row.isBlank) {
      badges.add(
        _badge(
          context,
          '待补译文',
          colorScheme.errorContainer,
          colorScheme.onErrorContainer,
        ),
      );
    }
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      title: Row(
        children: <Widget>[
          Flexible(
            child: Text(
              row.source,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Icon(
              Icons.arrow_right_alt_rounded,
              size: 16,
              color: colorScheme.outline,
            ),
          ),
          Flexible(
            child: Text(
              row.isDrop
                  ? '（删掉）'
                  : (row.isBlank ? '（点击补译文）' : row.target),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.bodyMedium?.copyWith(
                color: row.isDrop
                    ? colorScheme.tertiary
                    : (row.isBlank
                        ? colorScheme.error
                        : colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        ],
      ),
      subtitle: badges.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 6, children: badges),
            ),
      onTap: () => _showEditDialog(index: index),
      trailing: IconButton(
        tooltip: '删除',
        icon: const Icon(Icons.delete_outline_rounded, size: 20),
        onPressed: () => _deleteRow(index),
      ),
    );
  }

  Widget _badge(
    BuildContext context,
    String label,
    Color background,
    Color foreground,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: context.bodySmall?.copyWith(color: foreground, height: 1.2),
      ),
    );
  }
}
