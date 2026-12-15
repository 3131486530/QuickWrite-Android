import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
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
class TranslationMemoryService extends ChangeNotifier {
  TranslationMemoryService._();

  /// 全局单例
  static final TranslationMemoryService instance =
      TranslationMemoryService._();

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

  int _bytes = 0;
  int _requestCount = 0;
  int _hitCount = 0;

  /// 是否启用检索库
  bool get enabled => _enabled;

  /// 是否已完成首次加载
  bool get isLoaded => _loaded;

  /// 是否正在加载
  bool get isLoading => _loading;

  /// 库里是否还没有任何句对
  bool get isEmpty => _entries.isEmpty;

  /// 作品列表，可删除的排在前面
  List<TmBook> get books => List<TmBook>.unmodifiable(_books);

  /// 句对总数
  int get entryCount => _entries.length;

  /// 库占用的字节数
  int get totalBytes => _bytes;

  /// 累计检索次数
  int get requestCount => _requestCount;

  /// 累计命中次数
  int get hitCount => _hitCount;

  /// 累计命中率
  double get hitRate => _requestCount == 0 ? 0 : _hitCount / _requestCount;

  /// 是否启用检索库
  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
  }

  /// 重置命中统计
  Future<void> resetStats() async {
    _requestCount = 0;
    _hitCount = 0;
    notifyListeners();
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
    notifyListeners();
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
      notifyListeners();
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
      if (!entity.path.endsWith(_suffix) &&
          !entity.path.endsWith(_markdownSuffix)) {
        continue;
      }
      try {
        _addBytes(await entity.readAsBytes(), external: true);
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
  /// 返回 null 表示格式不认识。两种格式共用同一个页头（格式标记 + 一行 JSON 元数据），
  /// 句对可以是每行一个 Tab 分隔，也可以是 Markdown 表格的两列。
  _LibraryDoc? _parseLibrary(Uint8List bytes) {
    final String? text = _decodeLibraryText(bytes);
    if (text == null) return null;
    final List<String> lines = const LineSplitter().convert(text);

    // 格式标记不要求在第 1 行：导出的 .md 常被加上 AIGC 元数据头、
    // 末尾再追加一行说明，这里在前 64 行里找标记行，找到即认定格式。
    int cursor = -1;
    bool markdown = false;
    final int scanEnd = lines.length < 64 ? lines.length : 64;
    for (int i = 0; i < scanEnd; i++) {
      final String candidate = lines[i].trim();
      if (candidate == _markdownMark) {
        cursor = i + 1;
        markdown = true;
        break;
      }
      if (candidate == _headerMark) {
        cursor = i + 1;
        markdown = false;
        break;
      }
    }
    if (cursor < 0) return null;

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

    return _LibraryDoc(header: header, pairs: pairs, markdown: markdown);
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
  bool _addBytes(Uint8List bytes, {required bool external}) {
    final _LibraryDoc? doc = _parseLibrary(bytes);
    if (doc == null) return false;

    final Map<String, dynamic> header = doc.header;
    final String id = (header['id'] as String?)?.trim().isNotEmpty == true
        ? (header['id'] as String).trim()
        : 'unknown';
    if (!_loadedIds.add(id)) return false;

    int count = 0;
    for (final List<String> pair in doc.pairs) {
      _entries.add(TmEntry(pair[0], pair[1]));
      count++;
    }

    _books.add(TmBook(
      id: id,
      title: (header['title'] as String?)?.trim() ?? id,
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
  /// 支持旧版 `.qwtm`（gzip 压缩文本）与 Markdown `.md`（表格承载句对）两种格式。
  /// 校验通过后连同原格式复制到应用目录并重新加载。返回错误说明，成功时返回 null。
  Future<String?> importFile(String path) async {
    final File source = File(path);
    if (!await source.exists()) return '文件不存在';
    final Uint8List bytes;
    try {
      bytes = await source.readAsBytes();
    } catch (error) {
      return '读取失败：$error';
    }

    final _LibraryDoc? doc = _parseLibrary(bytes);
    if (doc == null) return '不是检索库文件（缺格式标记）';
    final String id = (doc.header['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) return '库文件缺少作品标识';
    if (doc.pairs.isEmpty) return '库文件里没有可用的句对';

    final Directory dir = _externalDir();
    if (!dir.existsSync()) dir.createSync(recursive: true);

    // 同一本库可能以另一种后缀存在，先清掉，避免 id 重复被静默跳过
    for (final String suffix in <String>[_suffix, _markdownSuffix]) {
      final File stale = File('${dir.path}/$id$suffix');
      if (await stale.exists()) await stale.delete();
    }

    final String suffix = doc.markdown ? _markdownSuffix : _suffix;
    final File target = File('${dir.path}/$id$suffix');
    try {
      await target.writeAsBytes(bytes, flush: true);
    } catch (error) {
      return '写入失败：$error';
    }
    await reload();
    return null;
  }

  /// 删除一本导入的库
  Future<void> removeBook(String id) async {
    for (final String suffix in <String>[_suffix, _markdownSuffix]) {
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
    required this.markdown,
  });

  /// 元数据（id/title/author/url/episodes/pairs 及中文标题等）
  final Map<String, dynamic> header;

  /// 句对，每项为 [日文, 中文]
  final List<List<String>> pairs;

  /// 是否来自 Markdown 格式
  final bool markdown;
}
