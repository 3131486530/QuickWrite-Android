import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一条词典条目：日文原文 → 中文译文
class DictionaryEntry {
  const DictionaryEntry(this.source, this.target);

  /// 待匹配的日文原文
  final String source;

  /// 替换后的中文译文
  final String target;
}

/// 词典文本的解析结果
///
/// 编辑区里保存的是纯文本，每行一条「原文 分隔符 译文」，
/// 解析结果同时带出条目与无法识别的行号，便于在编辑页提示用户。
class DictionaryParseResult {
  const DictionaryParseResult({
    required this.entries,
    required this.invalidLines,
    required this.duplicateCount,
  });

  /// 空词典的解析结果
  static const DictionaryParseResult empty = DictionaryParseResult(
    entries: <DictionaryEntry>[],
    invalidLines: <int>[],
    duplicateCount: 0,
  );

  /// 解析出的条目，按出现顺序排列
  final List<DictionaryEntry> entries;

  /// 无法识别的行号（从 1 开始）
  final List<int> invalidLines;

  /// 被后出现的同原文条目覆盖掉的条数
  final int duplicateCount;

  /// 有效条目数
  int get entryCount => entries.length;
}

/// 编译后用于匹配的条目
///
/// 原文预先拆成码位数组，匹配时只比较整数，避免逐条做子串查找。
class _CompiledEntry {
  _CompiledEntry(this.runes, this.target);

  final List<int> runes;
  final String target;

  int get length => runes.length;
}

/// 离线词典服务
///
/// 词典以纯文本保存在本地（shared_preferences），不参与云同步、不联网，
/// 打开开关后即可把 カクヨム 的日文正文按条目替换为中文。
///
/// 匹配方式为「最长优先」逐字扫描：从当前字符开始尝试该字符打头的所有条目，
/// 命中后整段替换并跳过原文长度，因此同一位置只会命中一条，不会重复替换。
class OfflineDictionaryService extends ChangeNotifier {
  OfflineDictionaryService._();

  /// 全局单例
  static final OfflineDictionaryService instance = OfflineDictionaryService._();

  /// 词典原文的存储键
  static const String _textKey = 'dictionary.text';

  /// 是否启用译文的存储键
  static const String _enabledKey = 'dictionary.enabled';

  /// 每行允许的分隔符，按优先级依次尝试
  static const List<String> _separators = <String>['\t', '=>', '→', '='];

  bool _loaded = false;
  bool _loading = false;
  bool _enabled = false;
  String _rawText = '';
  DictionaryParseResult _parsed = DictionaryParseResult.empty;

  /// 首字符码位 → 该字符打头的条目（按原文长度降序，保证最长优先）
  Map<int, List<_CompiledEntry>> _index = <int, List<_CompiledEntry>>{};

  /// 是否已启用译文
  bool get enabled => _enabled;

  /// 是否已完成首次加载
  bool get isLoaded => _loaded;

  /// 词典编辑区里的原始文本
  String get rawText => _rawText;

  /// 有效条目数
  int get entryCount => _parsed.entryCount;

  /// 无法识别的行数
  int get invalidLineCount => _parsed.invalidLines.length;

  /// 被重复原文覆盖的条数
  int get duplicateCount => _parsed.duplicateCount;

  /// 无法识别的行号（从 1 开始）
  List<int> get invalidLines => _parsed.invalidLines;

  /// 是否还没有任何可用条目
  bool get isEmpty => _parsed.entryCount == 0;

  /// 首次使用时的示例词典
  ///
  /// 只放少量高频词，让词典开关打开后立刻能看到效果；
  /// 用户可以在此基础上增删，也可以整体清空换成自己的词表。
  static const String seedText = '''# 离线词典：每行一条，格式为「日文<Tab>中文」
# 以 # 开头的行是注释，不会参与翻译
# 匹配为最长优先，同一个位置只会命中一条
私\t我
僕\t我
俺\t我
あなた\t你
彼女\t她
彼\t他
私たち\t我们
みんな\t大家
でも\t但是
しかし\t然而
そして\t然后
だから\t所以
なぜ\t为什么
本当\t真的
とても\t非常
少し\t一点
もう\t已经
まだ\t还
すぐ\t马上
ありがとう\t谢谢
ごめん\t对不起
大丈夫\t没关系
お願い\t拜托
先生\t老师
友達\t朋友
家族\t家人
学校\t学校
世界\t世界
魔法\t魔法
勇者\t勇者
少女\t少女
少年\t少年
笑顔\t笑容
涙\t眼泪
心\t心
声\t声音''';

  /// 首次加载词典与开关状态
  ///
  /// 页面 initState 调用；重复调用只会读取一次。
  Future<void> ensureLoaded() async {
    if (_loaded || _loading) return;
    _loading = true;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_enabledKey) ?? false;
      final String? stored = prefs.getString(_textKey);
      _rawText = stored ?? seedText;
      _parsed = parse(_rawText);
      _index = _buildIndex(_parsed.entries);
      _loaded = true;
      // 首次使用时把示例词典落盘，之后用户改动的就是自己的词表
      if (stored == null) {
        await prefs.setString(_textKey, seedText);
      }
    } finally {
      _loading = false;
    }
    notifyListeners();
  }

  /// 启用或停用译文
  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
  }

  /// 保存编辑后的词典文本
  ///
  /// 返回解析结果，供编辑页提示无效行；保存后立即重建匹配索引。
  Future<DictionaryParseResult> saveText(String text) async {
    final DictionaryParseResult parsed = parse(text);
    _rawText = text;
    _parsed = parsed;
    _index = _buildIndex(parsed.entries);
    _loaded = true;
    notifyListeners();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_textKey, text);
    return parsed;
  }

  /// 恢复为示例词典
  Future<DictionaryParseResult> restoreSeed() => saveText(seedText);

  /// 清空全部条目（保留开关状态）
  Future<DictionaryParseResult> clearEntries() => saveText('');

  /// 把文本中的日文按词典替换为中文
  ///
  /// 开关关闭或词典为空时原样返回，调用方无需自行判断。
  String translate(String text) {
    if (!_enabled || text.isEmpty || _index.isEmpty) return text;
    return applyDictionary(text);
  }

  /// 无视开关直接按当前词典替换
  ///
  /// 供词典页的预览测试使用，开关关闭时也能看到词表效果。
  String applyDictionary(String text) {
    if (text.isEmpty || _index.isEmpty) return text;
    final List<int> runes = text.runes.toList(growable: false);
    final StringBuffer buffer = StringBuffer();
    int i = 0;
    while (i < runes.length) {
      final List<_CompiledEntry>? bucket = _index[runes[i]];
      bool matched = false;
      if (bucket != null) {
        for (final _CompiledEntry entry in bucket) {
          if (i + entry.length > runes.length) continue;
          bool same = true;
          for (int k = 1; k < entry.length; k++) {
            if (runes[i + k] != entry.runes[k]) {
              same = false;
              break;
            }
          }
          if (same) {
            buffer.write(entry.target);
            i += entry.length;
            matched = true;
            break;
          }
        }
      }
      if (!matched) {
        buffer.writeCharCode(runes[i]);
        i++;
      }
    }
    return buffer.toString();
  }

  /// 解析词典文本
  ///
  /// 空行与 # 开头的注释行跳过；分隔符依次尝试制表符、=>、→、=，
  /// 缺少分隔符或任一侧为空的行记为无效行。
  static DictionaryParseResult parse(String text) {
    if (text.trim().isEmpty) return DictionaryParseResult.empty;
    final List<String> lines = text.split('\n');
    final Map<String, String> merged = <String, String>{};
    final List<String> order = <String>[];
    final List<int> invalid = <int>[];
    int duplicates = 0;
    for (int i = 0; i < lines.length; i++) {
      final String line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      String? source;
      String? target;
      for (final String sep in _separators) {
        final int at = line.indexOf(sep);
        if (at <= 0) continue;
        final String left = line.substring(0, at).trim();
        final String right = line.substring(at + sep.length).trim();
        if (left.isEmpty || right.isEmpty) continue;
        source = left;
        target = right;
        break;
      }
      if (source == null || target == null) {
        invalid.add(i + 1);
        continue;
      }
      if (merged.containsKey(source)) {
        duplicates++;
      } else {
        order.add(source);
      }
      merged[source] = target;
    }
    final List<DictionaryEntry> entries = <DictionaryEntry>[
      for (final String source in order)
        DictionaryEntry(source, merged[source]!),
    ];
    return DictionaryParseResult(
      entries: entries,
      invalidLines: invalid,
      duplicateCount: duplicates,
    );
  }

  /// 按首字符分组并做长度降序，匹配时优先命中更长的条目
  static Map<int, List<_CompiledEntry>> _buildIndex(
    List<DictionaryEntry> entries,
  ) {
    final Map<int, List<_CompiledEntry>> index = <int, List<_CompiledEntry>>{};
    for (final DictionaryEntry entry in entries) {
      final List<int> runes = entry.source.runes.toList(growable: false);
      if (runes.isEmpty) continue;
      index
          .putIfAbsent(runes.first, () => <_CompiledEntry>[])
          .add(_CompiledEntry(runes, entry.target));
    }
    for (final List<_CompiledEntry> bucket in index.values) {
      bucket.sort((_CompiledEntry a, _CompiledEntry b) => b.length - a.length);
    }
    return index;
  }
}
