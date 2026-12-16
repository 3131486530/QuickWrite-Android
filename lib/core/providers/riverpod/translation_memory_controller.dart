import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 本地检索翻译库里的一条句对：日文原句 → 中文译文
class TmEntry {
  const TmEntry(this.ja, this.zh);

  /// 日文原句（入库时的原文，仅用于展示）
  final String ja;

  /// 人工校对过的中文译文
  final String zh;
}

/// 库里的一本作品
class TmBook {
  const TmBook({
    required this.id,
    required this.title,
    required this.author,
    required this.url,
    required this.entryCount,
    required this.bytes,
    required this.external,
  });

  /// 作品标识，同时作为库文件名
  final String id;

  /// 作品标题
  final String title;

  /// 作者
  final String author;

  /// 作品地址
  final String url;

  /// 句对数
  final int entryCount;

  /// 库文件字节数
  final int bytes;

  /// 是否为用户导入的库（导入的可以删除，内置的不能删）
  final bool external;
}

/// 一次检索结果
class TmHit {
  const TmHit({required this.zh, required this.score, required this.exact});

  /// 命中的中文译文
  final String zh;

  /// 相似度，精确命中为 1.0
  final double score;

  /// 是否为归一化后完全一致的精确命中
  final bool exact;
}

/// 本地检索翻译库
///
/// 每读完一本 カクヨム 作品，就把整本的日文原句与校对过的中文译文存进句对库。
/// 翻译时先在这个库里检索最相似的日文句：命中就直接给出已经译好的中文，
/// 未命中才退回离线词典逐词替换。库只存文本，不需要算力、不需要训练，
/// 加一本作品立刻生效，每本约 1~3MB。
class TranslationMemoryController extends Notifier<TranslationMemoryState> {
  /// 状态修订号
  int _revision = 0;

  @override
  TranslationMemoryState build() => const TranslationMemoryState();

  /// 把内存状态发布为不可变快照
  void _publish() {
    state = TranslationMemoryState(
      enabled: _enabled,
      isLoaded: _loaded,
      isLoading: _loading,
      isEmpty: _entries.isEmpty,
      books: List<TmBook>.unmodifiable(_books),
      entryCount: _entries.length,
      totalBytes: _bytes,
      requestCount: _requestCount,
      hitCount: _hitCount,
      revision: ++_revision,
    );
  }

  /// 是否启用检索库（供取不到 ref 的顶层翻译函数判断）
  bool get isEnabled => _enabled;

  /// 是否启用检索库的存储键
  static const String _enabledKey = 'tm.enabled';

  /// 检索次数与命中次数的存储键
  static const String _requestsKey = 'tm.requests';
  static const String _hitsKey = 'tm.hits';

  /// 内置库的清单文件
  static const String _assetManifestPath = 'assets/tm/manifest.json';

  /// 用户导入的库放在应用根目录下的这个子目录
  static const String _dirName = 'translation_memory';

  /// 旧版库文件首行的格式标记（gzip 压缩文本，每行以单个 Tab 分隔日文与中文）
  static const String _headerMark = '#QWTM1';

  /// Markdown 库文件的标题标记（纯文本，句对放在表格里，可直接用文本编辑器改）
  static const String _markdownMark = '# QWTM1';

  /// 旧版库文件后缀
  static const String _suffix = '.qwtm';

  /// Markdown 库文件后缀
  static const String _markdownSuffix = '.md';

  /// 纯文本库后缀：每行 `日文=中文`，没有页头也没有元数据，体积最小
  static const String _textSuffix = '.txt';

  /// 认得出的一律当库文件处理
  static const List<String> _librarySuffixes = <String>[
    _textSuffix,
    _markdownSuffix,
    _suffix,
  ];

  /// 模糊命中的相似度下限
  ///
  /// 低于这个分数说明句子结构已经不同，宁可退回离线词典也不要给错译文。
  static const double _fuzzyThreshold = 0.62;

  /// 单一二元组最多允许挂多少条句对参与打分
  ///
  /// 高频二元组（「の」「て」这类）挂的句子太多，扫全量既慢又没有区分度，直接跳过。
  static const int _maxPostingScan = 4000;

  /// 模糊检索要求的最小句长（归一化后的字符数）
  ///
  /// 太短的句子二元组太少，相似度容易虚高，只接受精确命中。
  static const int _minFuzzyLength = 6;

  bool _enabled = true;
  bool _loaded = false;
  bool _loading = false;
  Future<void>? _loadingFuture;

  final List<TmBook> _books = <TmBook>[];
  final List<TmEntry> _entries = <TmEntry>[];

  /// 归一化日文句 → 句对下标
  final Map<String, int> _exact = <String, int>{};

  /// 二元组 → 句对下标列表
  final Map<String, List<int>> _posting = <String, List<int>>{};

  final Set<String> _loadedIds = <String>{};

  /// 已经入过库的归一化日文句，用来跨库去重
  final Set<String> _seenKeys = <String>{};

  /// 上一次加载时因为重复被丢掉的句对数
  int _droppedDuplicates = 0;

  int _bytes = 0;
  int _requestCount = 0;
  int _hitCount = 0;


  /// 是否启用检索库
  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    _publish();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
  }

  /// 重置命中统计
  Future<void> resetStats() async {
    _requestCount = 0;
    _hitCount = 0;
    _publish();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(_requestsKey);
    await prefs.remove(_hitsKey);
  }

  /// 加载检索库
  ///
  /// 只加载一次；并发调用共用同一个 Future，避免重复读取。
  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    final Future<void>? running = _loadingFuture;
    if (running != null) return running;
    final Future<void> future = _load();
    _loadingFuture = future;
    return future;
  }

  Future<void> _load() async {
    _loading = true;
    _publish();
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_enabledKey) ?? true;
      _requestCount = prefs.getInt(_requestsKey) ?? 0;
      _hitCount = prefs.getInt(_hitsKey) ?? 0;
      await _loadAssets();
      await _loadExternal();
      _rebuildIndex();
      _loaded = true;
    } catch (error, stack) {
      debugPrint('本地检索翻译库加载失败: $error\n$stack');
    } finally {
      _loading = false;
      _loadingFuture = null;
      _publish();
    }
  }

  /// 重新加载（导入或删除库之后调用）
  Future<void> reload() async {
    _loaded = false;
    _loadingFuture = null;
    _books.clear();
    _entries.clear();
    _exact.clear();
    _posting.clear();
    _loadedIds.clear();
    _seenKeys.clear();
    _droppedDuplicates = 0;
    _bytes = 0;
    await ensureLoaded();
  }

  /// 读取内置库
  Future<void> _loadAssets() async {
    String manifest = '';
    try {
      manifest = await rootBundle.loadString(_assetManifestPath);
    } catch (_) {
      return;
    }
    final dynamic decoded = jsonDecode(manifest);
    if (decoded is! Map) return;
    final dynamic files = decoded['files'];
    if (files is! List) return;
    for (final dynamic item in files) {
      if (item is! String || item.isEmpty) continue;
      try {
        final ByteData data = await rootBundle.load('assets/tm/$item');
        _addBytes(data.buffer.asUint8List(), external: false);
      } catch (error) {
        debugPrint('内置检索库 $item 读取失败: $error');
      }
    }
  }

  /// 读取用户导入的库
  Future<void> _loadExternal() async {
    final Directory dir = _externalDir();
    if (!dir.existsSync()) return;
    final List<FileSystemEntity> items = dir.listSync();
    for (final FileSystemEntity entity in items) {
      if (entity is! File) continue;
      if (!_isLibraryName(entity.path)) continue;
      try {
        _addBytes(await entity.readAsBytes(), external: true, path: entity.path);
      } catch (error) {
        debugPrint('导入检索库 ${entity.path} 读取失败: $error');
      }
    }
  }

  /// 解码库文件字节为文本
  ///
  /// 旧版库是 gzip 压缩文本，Markdown 库是纯文本，这里两种都接受。
  String? _decodeLibraryText(Uint8List bytes) {
    try {
      return utf8.decode(gzip.decode(bytes));
    } catch (_) {
      // 不是 gzip，按纯文本再试一次
    }
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return null;
    }
  }

  /// 解析库文件
  ///
  /// 返回 null 表示格式不认识。三种格式：
  /// 1. 纯文本 `.txt`：每行 `日文=中文`，没有页头和元数据，体积最小；
  /// 2. Markdown `.md`：页头 `# QWTM1` + 一行 JSON 元数据，句对放在两列表格；
  /// 3. 旧版 `.qwtm`：页头 `#QWTM1` + 一行 JSON 元数据，句对每行一个 Tab 分隔。
  _LibraryDoc? _parseLibrary(Uint8List bytes) {
    final String? text = _decodeLibraryText(bytes);
    if (text == null) return null;
    final List<String> lines = const LineSplitter().convert(text);

    // 格式标记不要求在第 1 行：导出的 .md 常被加上 AIGC 元数据头、
    // 末尾再追加一行说明，这里在前 64 行里找标记行，找到即认定格式。
    int cursor = -1;
    String format = _textSuffix;
    final int scanEnd = lines.length < 64 ? lines.length : 64;
    for (int i = 0; i < scanEnd; i++) {
      final String candidate = lines[i].trim();
      if (candidate == _markdownMark) {
        cursor = i + 1;
        format = _markdownSuffix;
        break;
      }
      if (candidate == _headerMark) {
        cursor = i + 1;
        format = _suffix;
        break;
      }
    }
    // 没有页头就按纯文本库解析：整篇都是 `日文=中文` 的行
    if (cursor < 0) {
      final List<List<String>>? plain = _parsePlainTextPairs(lines);
      if (plain == null) return null;
      return _LibraryDoc(
        header: <String, dynamic>{},
        pairs: plain,
        format: _textSuffix,
      );
    }

    Map<String, dynamic> header = <String, dynamic>{};
    int start = cursor;
    for (int i = cursor; i < lines.length && i < cursor + 12; i++) {
      final String line = lines[i].trim();
      if (!line.startsWith('{')) continue;
      try {
        final dynamic decoded = jsonDecode(line);
        if (decoded is Map<String, dynamic>) header = decoded;
      } catch (_) {
        return null;
      }
      start = i + 1;
      break;
    }

    final List<List<String>> pairs = <List<String>>[];
    for (int i = start; i < lines.length; i++) {
      final String line = lines[i];
      final String trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('```')) continue;
      if (trimmed.startsWith('#')) continue;
      if (trimmed.startsWith('|')) {
        final List<String> cells = _splitMarkdownRow(trimmed);
        if (cells.length < 2) continue;
        final String ja = cells[0].trim();
        final String zh = cells[1].trim();
        if (ja.isEmpty || zh.isEmpty) continue;
        if (_isTableDivider(ja)) continue;
        if (ja == '日文' && zh == '中文') continue;
        pairs.add(<String>[ja, zh]);
        continue;
      }
      final int tab = line.indexOf('\t');
      if (tab <= 0 || tab >= line.length - 1) continue;
      final String ja = line.substring(0, tab).trim();
      final String zh = line.substring(tab + 1).trim();
      if (ja.isEmpty || zh.isEmpty) continue;
      pairs.add(<String>[ja, zh]);
    }

    return _LibraryDoc(header: header, pairs: pairs, format: format);
  }

  /// 解析纯文本库：每行 `日文=中文`，没有页头也没有元数据
  ///
  /// 用「带等号的行占非空行的比例」判断是不是库：普通文章几乎不会整篇每行都带等号，
  /// 比例太低说明选错了文件，宁可拒绝也不要把一整篇文章塞进检索库。
  List<List<String>>? _parsePlainTextPairs(List<String> lines) {
    final List<List<String>> pairs = <List<String>>[];
    int filled = 0;
    for (final String raw in lines) {
      if (raw.trim().isEmpty) continue;
      filled++;
      // 只按第一个等号切分：日文原句里可能出现等号，中文译文里也可能有
      final int eq = raw.indexOf('=');
      if (eq <= 0) continue;
      final String ja = raw.substring(0, eq).trim();
      final String zh = raw.substring(eq + 1).trim();
      if (ja.isEmpty || zh.isEmpty) continue;
      pairs.add(<String>[ja, zh]);
    }
    if (pairs.isEmpty) return null;
    if (filled > 0 && pairs.length * 5 < filled * 3) return null;
    return pairs;
  }

  /// 判断一个文件名是不是库文件
  bool _isLibraryName(String path) {
    for (final String suffix in _librarySuffixes) {
      if (path.toLowerCase().endsWith(suffix)) return true;
    }
    return false;
  }

  /// 从文件路径推作品标识
  ///
  /// 纯文本库没有元数据，只能用文件名当标识；文件名里不能出现的字符一律换掉，
  /// 避免写回应用目录时踩到非法路径。
  String _idFromPath(String? path) {
    if (path == null || path.isEmpty) return '';
    final String name = path.split(Platform.pathSeparator).last;
    final String base = name.replaceAll(RegExp(r'\.[^.]+$'), '').trim();
    return base.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  }

  /// 按未转义的竖线切开 Markdown 表格行
  List<String> _splitMarkdownRow(String row) {
    String body = row;
    if (body.startsWith('|')) body = body.substring(1);
    if (body.endsWith('|')) body = body.substring(0, body.length - 1);
    final List<String> cells = <String>[];
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < body.length; i++) {
      final String char = body[i];
      if (char == '\\' && i + 1 < body.length && body[i + 1] == '|') {
        buffer.write('|');
        i++;
        continue;
      }
      if (char == '|') {
        cells.add(buffer.toString());
        buffer.clear();
        continue;
      }
      buffer.write(char);
    }
    cells.add(buffer.toString());
    return cells;
  }

  /// 判断表格分隔行（|---|:--:|）
  bool _isTableDivider(String text) {
    if (text.isEmpty || !text.contains('-')) return false;
    for (final int rune in text.runes) {
      if (rune != 0x2D && rune != 0x3A && rune != 0x20) return false;
    }
    return true;
  }

  /// 解析一个库文件并并入内存索引
  bool _addBytes(Uint8List bytes, {required bool external, String? path}) {
    final _LibraryDoc? doc = _parseLibrary(bytes);
    if (doc == null) return false;

    final Map<String, dynamic> header = doc.header;
    String id = (header['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) id = _idFromPath(path);
    if (id.isEmpty) id = 'unknown';
    if (!_loadedIds.add(id)) return false;

    // 同一句日文只在库里留一条：跨库重复的句子直接丢掉，
    // 既省内存也不让倒排索引里挂一堆权重相同的副本
    int count = 0;
    for (final List<String> pair in doc.pairs) {
      final String key = _normalize(pair[0]);
      if (key.isEmpty) continue;
      if (!_seenKeys.add(key)) {
        _droppedDuplicates++;
        continue;
      }
      _entries.add(TmEntry(pair[0], pair[1]));
      count++;
    }
    if (count == 0) {
      _loadedIds.remove(id);
      return false;
    }

    String title = (header['title'] as String?)?.trim() ?? '';
    if (title.isEmpty) title = id;
    _books.add(TmBook(
      id: id,
      title: title,
      author: (header['author'] as String?)?.trim() ?? '',
      url: (header['url'] as String?)?.trim() ?? '',
      entryCount: count,
      bytes: bytes.length,
      external: external,
    ));
    _bytes += bytes.length;
    return true;
  }

  /// 重建精确表与二元组倒排
  void _rebuildIndex() {
    _exact.clear();
    _posting.clear();
    for (int i = 0; i < _entries.length; i++) {
      final String key = _normalize(_entries[i].ja);
      if (key.isEmpty) continue;
      _exact[key] = i;
      for (final String gram in _bigrams(key)) {
        _posting.putIfAbsent(gram, () => <int>[]).add(i);
      }
    }
  }

  /// 检索一个句子
  ///
  /// 先做归一化精确匹配，再退回二元组相似度。都不命中返回 null，
  /// 由调用方决定退回离线词典。
  TmHit? lookupSentence(String text) {
    if (!_enabled || _entries.isEmpty) return null;
    final String key = _normalize(text);
    if (key.isEmpty) return null;

    final int? exactIndex = _exact[key];
    if (exactIndex != null) {
      return TmHit(zh: _entries[exactIndex].zh, score: 1, exact: true);
    }
    if (key.runes.length < _minFuzzyLength) return null;

    final List<String> grams = _bigrams(key);
    if (grams.isEmpty) return null;

    final Map<int, int> common = <int, int>{};
    for (final String gram in grams) {
      final List<int>? posted = _posting[gram];
      if (posted == null || posted.length > _maxPostingScan) continue;
      for (final int index in posted) {
        common[index] = (common[index] ?? 0) + 1;
      }
    }
    if (common.isEmpty) return null;

    int bestIndex = -1;
    double best = 0;
    common.forEach((int index, int shared) {
      final String candidate = _normalize(_entries[index].ja);
      if (candidate.isEmpty) return;
      final int candidateGrams = _bigrams(candidate).length;
      if (candidateGrams == 0) return;
      final double dice = 2 * shared / (grams.length + candidateGrams);
      if (dice > best) {
        best = dice;
        bestIndex = index;
      }
    });
    if (bestIndex < 0 || best < _fuzzyThreshold) return null;
    return TmHit(zh: _entries[bestIndex].zh, score: best, exact: false);
  }

  /// 翻译一段日文
  ///
  /// 先拿整段去库里查：整本入库的段落就是按原段落存的，整段命中时直接给出
  /// 那一整段译文，语境和断句都是最完整的。
  /// 整段没命中再按句切开逐句检索，全部句子都命中才拼成一整段；
  /// 只要有一句没命中就返回 null，交回离线词典，避免半段译文拼出读不懂的句子。
  String? translateParagraph(String text) {
    if (!_enabled || _entries.isEmpty) return null;
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return null;

    final TmHit? whole = lookupSentence(trimmed);
    if (whole != null && whole.exact) {
      _countRequest(true);
      return whole.zh;
    }

    final List<String> sentences = _splitSentences(trimmed);
    if (sentences.isEmpty) {
      _countRequest(false);
      return null;
    }

    final StringBuffer buffer = StringBuffer();
    for (final String sentence in sentences) {
      final TmHit? hit = lookupSentence(sentence);
      if (hit == null) {
        // 逐句拼不出来时，整段高度相似也可以直接用
        if (whole != null && whole.score >= 0.9) {
          _countRequest(true);
          return whole.zh;
        }
        _countRequest(false);
        return null;
      }
      buffer.write(hit.zh);
    }
    _countRequest(true);
    return buffer.toString();
  }

  /// 记一次检索
  ///
  /// 翻译在 build 过程中被调用，这里不能 notifyListeners，
  /// 否则会在构建期触发重建报错；统计数据由页面读取时刷新。
  void _countRequest(bool hit) {
    _requestCount++;
    if (hit) _hitCount++;
  }

  /// 把统计写回本地
  Future<void> persistStats() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_requestsKey, _requestCount);
    await prefs.setInt(_hitsKey, _hitCount);
  }

  /// 导入一个库文件
  ///
  /// 支持纯文本 `.txt`（每行 `日文=中文`）、Markdown `.md` 与旧版 `.qwtm`。
  /// 校验通过后连同原格式复制到应用目录并重新加载。返回错误说明，成功时返回 null。
  Future<String?> importFile(String path) async {
    final TmImportOutcome outcome = await importFiles(<String>[path]);
    if (outcome.imported.isNotEmpty) return null;
    if (outcome.duplicates.isNotEmpty) return outcome.duplicates.first;
    if (outcome.failed.isNotEmpty) return outcome.failed.first;
    return '没有可导入的库文件';
  }

  /// 批量导入库文件
  ///
  /// 一次可以选多本，逐本解析：已经导入过的库直接跳过，不会覆盖；
  /// 库内重复的句子在重建索引时按归一化日文自动去重。返回逐类汇总。
  Future<TmImportOutcome> importFiles(List<String> paths) async {
    final List<String> imported = <String>[];
    final List<String> duplicates = <String>[];
    final List<String> failed = <String>[];

    final Directory dir = _externalDir();
    if (!dir.existsSync()) dir.createSync(recursive: true);

    for (final String path in paths) {
      final String name = path.split(Platform.pathSeparator).last;
      final File source = File(path);
      if (!await source.exists()) {
        failed.add('$name：文件不存在');
        continue;
      }
      final Uint8List bytes;
      try {
        bytes = await source.readAsBytes();
      } catch (error) {
        failed.add('$name：读取失败');
        continue;
      }

      final _LibraryDoc? doc = _parseLibrary(bytes);
      if (doc == null) {
        failed.add('$name：不是检索库文件');
        continue;
      }
      if (doc.pairs.isEmpty) {
        failed.add('$name：文件里没有可用的句对');
        continue;
      }

      String id = (doc.header['id'] as String?)?.trim() ?? '';
      if (id.isEmpty) id = _idFromPath(path);
      if (id.isEmpty) {
        failed.add('$name：库文件缺少作品标识');
        continue;
      }

      // 同一本库只要已经存在就跳过，不再覆盖也不重复入桶
      bool exists = false;
      for (final String suffix in _librarySuffixes) {
        if (await File('${dir.path}/$id$suffix').exists()) {
          exists = true;
          break;
        }
      }
      if (exists) {
        final String title = (doc.header['title'] as String?)?.trim() ?? '';
        duplicates.add('《${title.isEmpty ? id : title}》已经导入过');
        continue;
      }

      final File target = File('${dir.path}/$id${doc.format}');
      try {
        await target.writeAsBytes(bytes, flush: true);
      } catch (error) {
        failed.add('$name：写入失败');
        continue;
      }
      imported.add(id);
    }

    int dropped = 0;
    if (imported.isNotEmpty) {
      await reload();
      dropped = _droppedDuplicates;
    }
    return TmImportOutcome(
      imported: imported,
      duplicates: duplicates,
      failed: failed,
      duplicateEntries: dropped,
    );
  }

  /// 删除一本导入的库
  Future<void> removeBook(String id) async {
    for (final String suffix in _librarySuffixes) {
      final File file = File('${_externalDir().path}/$id$suffix');
      if (await file.exists()) await file.delete();
    }
    await reload();
  }


  Directory _externalDir() {
    final String root = AppPaths.instance.appRootPath;
    return Directory('$root${Platform.pathSeparator}$_dirName');
  }

  /// 归一化：全角转半角、去空白、去标点，只留下比对用的字
  String _normalize(String text) {
    final StringBuffer buffer = StringBuffer();
    for (final int rune in text.runes) {
      int code = rune;
      if (code >= 0xFF01 && code <= 0xFF5E) code -= 0xFEE0;
      if (code == 0x3000) code = 0x20;
      buffer.writeCharCode(code);
    }
    String normalized = buffer.toString().toLowerCase();
    normalized = normalized.replaceAll(
      RegExp(r'[\s、。，,．.！!？?「」『』（）()【】…‥・：:；;〜~—―\-]'),
      '',
    );
    return normalized;
  }

  /// 归一化字符串的相邻二元组
  List<String> _bigrams(String key) {
    final List<int> runes = key.runes.toList();
    if (runes.length < 2) return const <String>[];
    final List<String> grams = <String>[];
    for (int i = 0; i < runes.length - 1; i++) {
      grams.add(String.fromCharCodes(<int>[runes[i], runes[i + 1]]));
    }
    return grams;
  }

  /// 按标点切句——必须与库文件的断句规则保持一致
  ///
  /// 库文件是按句入库的（断点 。！？!?、；;，括号内不断，对话引号内整段不切），
  /// 这里如果继续按"句末标点 + 短片段并回前一句"切，切出来的串和库里存的句对
  /// 对不上，逐句检索会全部落空。所以两边共用同一套规则，不做事后合并。
  List<String> _splitSentences(String text) {
    final List<String> result = <String>[];
    final StringBuffer current = StringBuffer();
    int paren = 0;
    int quote = 0;
    bool isEnd(int code) =>
        code == 0x3002 || // 。
        code == 0xFF01 || // ！
        code == 0xFF1F || // ？
        code == 0x0021 || // !
        code == 0x003F; // ?
    bool isComma(int code) =>
        code == 0x3001 || // 、
        code == 0xFF1B || // ；
        code == 0x003B; // ;
    bool isParenOpen(int code) =>
        code == 0xFF08 || // （
        code == 0x0028 || // (
        code == 0x3010 || // 【
        code == 0xFF3B || // ［
        code == 0x005B; // [
    bool isParenClose(int code) =>
        code == 0xFF09 || // ）
        code == 0x0029 || // )
        code == 0x3011 || // 】
        code == 0xFF3D || // ］
        code == 0x005D; // ]
    bool isQuoteOpen(int code) => code == 0x300C || code == 0x300E; // 「 『
    bool isQuoteClose(int code) => code == 0x300D || code == 0x300F; // 」 』

    void flush() {
      final String piece = current.toString().trim();
      if (piece.isNotEmpty) result.add(piece);
      current.clear();
    }

    for (final int rune in text.runes) {
      current.writeCharCode(rune);
      if (isParenOpen(rune)) {
        paren++;
        continue;
      }
      if (isParenClose(rune)) {
        if (paren > 0) paren--;
        continue;
      }
      if (paren > 0) continue;
      if (isQuoteOpen(rune)) {
        quote++;
        continue;
      }
      if (isQuoteClose(rune)) {
        if (quote > 0) quote--;
        continue;
      }
      // 对话整段作为一个语义单元，不在引号内部切
      if (quote > 0) continue;
      if (isEnd(rune) || isComma(rune)) flush();
    }
    flush();
    return result;
  }
}


/// 一次解析出来的库内容
class _LibraryDoc {
  _LibraryDoc({
    required this.header,
    required this.pairs,
    required this.format,
  });

  /// 元数据（id/title/author/url/episodes/pairs 及中文标题等）
  final Map<String, dynamic> header;

  /// 句对，每项为 [日文, 中文]
  final List<List<String>> pairs;

  /// 文件后缀，决定写回应用目录时用什么扩展名
  final String format;
}

/// 一次批量导入的汇总
class TmImportOutcome {
  const TmImportOutcome({
    required this.imported,
    required this.duplicates,
    required this.failed,
    required this.duplicateEntries,
  });

  /// 成功导入的库标识
  final List<String> imported;

  /// 因为已经导入过而跳过的说明
  final List<String> duplicates;

  /// 解析或写入失败的说明
  final List<String> failed;

  /// 入库时因为日文重复被丢掉的句对数
  final int duplicateEntries;

  /// 是否有任何一本被处理
  bool get isEmpty => imported.isEmpty && duplicates.isEmpty && failed.isEmpty;

  /// 给用户看的一句话汇总
  String get summary {
    final List<String> parts = <String>[];
    if (imported.isNotEmpty) {
      final String extra =
          duplicateEntries > 0 ? '（去重跳过 $duplicateEntries 句）' : '';
      parts.add('已导入 ${imported.length} 本$extra');
    }
    if (duplicates.isNotEmpty) parts.add('跳过 ${duplicates.length} 本重复');
    if (failed.isNotEmpty) {
      parts.add('失败 ${failed.length} 本：${failed.first}');
    }
    if (parts.isEmpty) return '没有可导入的库文件';
    return parts.join('；');
  }
}

/// 本地检索翻译库的不可变状态快照
@immutable
class TranslationMemoryState {
  const TranslationMemoryState({
    this.enabled = true,
    this.isLoaded = false,
    this.isLoading = false,
    this.isEmpty = true,
    this.books = const <TmBook>[],
    this.entryCount = 0,
    this.totalBytes = 0,
    this.requestCount = 0,
    this.hitCount = 0,
    this.revision = 0,
  });

  /// 是否启用检索库
  final bool enabled;

  /// 是否已完成首次加载
  final bool isLoaded;

  /// 是否正在加载
  final bool isLoading;

  /// 库里是否还没有任何句对
  final bool isEmpty;

  /// 作品列表
  final List<TmBook> books;

  /// 句对总数
  final int entryCount;

  /// 库占用的字节数
  final int totalBytes;

  /// 累计检索次数
  final int requestCount;

  /// 累计命中次数
  final int hitCount;

  /// 状态修订号
  final int revision;

  /// 累计命中率
  double get hitRate => requestCount == 0 ? 0 : hitCount / requestCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TranslationMemoryState && other.revision == revision);

  @override
  int get hashCode => revision.hashCode;
}

/// 本地检索翻译库
final NotifierProvider<TranslationMemoryController, TranslationMemoryState>
    translationMemoryProvider =
    NotifierProvider<TranslationMemoryController, TranslationMemoryState>(
        TranslationMemoryController.new);
