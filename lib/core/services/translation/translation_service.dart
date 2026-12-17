import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/translation/agnes_config_store.dart';
import 'package:quick_write/core/services/translation/agnes_translator.dart';
import 'package:quick_write/core/services/translation/translation_cache.dart';
import 'package:quick_write/core/services/translation/translation_exception.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 轻小说正文翻译：Agnes 在线大模型为唯一通道。
///
/// 免费额度每分钟约 10 次请求，所以这里是"整块批量 + 队列串行"：
/// 未命中的段落进待译队列，一次请求译一批，译文写缓存后刷新 [revision]。
class TranslationService {
  TranslationService._();

  static final TranslationService instance = TranslationService._();

  /// 译文变化计数，界面监听它重绘
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static const String _enabledKey = 'translation.agnes.enabled';
  /// 一次请求最多送多少段（防御上限，真正的闸门是 [_maxBatchChars]）
  ///
  /// 轻小说正文对话行很短，按段数卡会浪费额度：40 行 10 字的对话只凑到
  /// 400 字，离单次 2400 字的上限还差很远，白白多花一次请求。
  static const int _maxBatchSegments = 80;
  /// 一次请求的原文字数预算，与 [AgnesTranslator.chunkLimit] 对齐
  static const int _maxBatchChars = AgnesTranslator.chunkLimit;
  static const int _maxAttemptsPerSegment = 3;
  static const int _maxConsecutiveFailures = 3;
  /// 队列里排在前面的段数不超过它时不做优先提升，避免同一页反复重排队列
  static const int _promoteThreshold = 12;
  /// 入队后等一小会儿再开跑，让整页段落先攒齐再发
  static const Duration _drainDelay = Duration(milliseconds: 180);
  /// 失败后下一次尝试的间隔：不得小于两次请求的最小间隔，否则等于空转
  static const Duration _retryDelay = AgnesTranslator.minRequestGap;
  static const Duration _failureCooldown = Duration(seconds: 60);

  final AgnesTranslator _translator = AgnesTranslator();
  final TranslationCache _cache = TranslationCache();
  final AgnesConfigStore _store = AgnesConfigStore();

  final Map<String, String> _pending = <String, String>{};
  final Map<String, int> _attempts = <String, int>{};
  /// 试满次数被放弃的段落（键 → 原文）
  ///
  /// 界面每次刷新都会重新调 [translateSync]，如果放弃的段落还能再次入队，
  /// 「入队 → 失败 → 放弃 → 下次刷新再入队」会一直循环，把额度全烧在
  /// 译不出来的句子上。这里连原文一起记下来，用户点「立刻重试」时可以
  /// 原样放回队列，不用等界面刷新重新喂一遍。
  final Map<String, String> _abandoned = <String, String>{};

  /// 界面骨架文本的优先键（书名、简介、标签、目录标题这类短文本）
  ///
  /// 每分钟只有 9 次请求，整页几十段一起排队要等好几分钟；这些短文本决定
  /// 页面一眼看上去是不是中文，所以排在正文前面先翻。
  final Set<String> _priority = <String>{};

  bool _enabled = true;
  bool _ready = false;
  bool _running = false;
  DateTime? _pausedUntil;
  Timer? _timer;
  Timer? _drainTimer;

  String? _fpRaw;
  String? _fpCache;

  int _requestCount = 0;
  int _failureCount = 0;
  int _consecutiveFailures = 0;
  String? _lastError;

  bool get enabled => _enabled;
  int get cacheSize => _cache.length;
  int get requestCount => _requestCount;
  /// 真正发出去的请求次数（降级重发也算一次），额度按它计算
  int get httpRequestCount => _translator.requestCount;
  /// 本分钟窗口内已用掉的额度
  int get quotaUsed => _translator.usedInWindow;
  /// 距离下一次可发请求还有几秒，0 表示现在就能发
  int get quotaWaitSeconds => _translator.nextSlotSeconds;
  /// 本分钟窗口内的请求上限
  int get quotaLimit => AgnesTranslator.localRequestsPerWindow;
  int get failureCount => _failureCount;
  int get pendingCount => _pending.length;
  /// 试满次数后放弃、不再自动重排的段落数
  int get abandonedCount => _abandoned.length;
  String get channelName => _translator.statusText;
  String get apiKey => AgnesTranslator.apiKey;
  String get modelName => AgnesTranslator.model;
  String get baseUrl => AgnesTranslator.baseUrl;
  String? get lastError => _lastError;
  bool get available => _translator.available;

  bool get paused {
    final DateTime? until = _pausedUntil;
    if (until == null) return false;
    return DateTime.now().isBefore(until);
  }

  /// 距离解除暂停还有多少秒，0 表示没在暂停
  int get pausedSeconds {
    final DateTime? until = _pausedUntil;
    if (until == null) return 0;
    final int ms = until.difference(DateTime.now()).inMilliseconds;
    return ms > 0 ? (ms / 1000).ceil() : 0;
  }

  /// 一句话运行状态，给设置页直接展示
  ///
  /// 按“关闭 → 未配置 → 暂停中 → 正在翻 → 排队 → 空闲”的优先级降级，
  /// 每种状态都能看出下一步会自己发生什么，不用猜为什么不动。
  String get statusSummary {
    if (!_enabled) return '已关闭，正文显示日文原文';
    if (!available) return '未填访问串，正文显示日文原文';
    final int wait = pausedSeconds;
    if (wait > 0) return '暂停 $wait 秒后自动重试';
    if (_running) return '正在翻译，队列还剩 ${_pending.length} 段';
    if (_pending.isNotEmpty) return '排队 ${_pending.length} 段，等待发送';
    if (_abandoned.isNotEmpty) {
      return '空闲，${_abandoned.length} 段连试多次仍译不出来，已停止自动重试';
    }
    return '空闲，可正常翻译';
  }

  Future<void> warmUp() async {
    if (_ready) return;
    _ready = true;
    await _cache.load();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_enabledKey) ?? true;
    final String key = await _store.readKey();
    final String model = await _store.readModel();
    final String base = await _store.readBase();
    AgnesTranslator.applyConfig(key: key, model: model, base: base);
  }

  /// 保存配置：写入安全存储并立即生效
  Future<void> saveConfig({
    required String key,
    required String model,
    required String base,
  }) async {
    await _store.writeKey(key);
    await _store.writeModel(model);
    await _store.writeBase(base);
    AgnesTranslator.applyConfig(key: key, model: model, base: base);
    _cancelDrain();
    _pending.clear();
    _attempts.clear();
    _priority.clear();
    // 换配置等于换了一条路：之前放弃的段落允许重新试一次
    _abandoned.clear();
    _consecutiveFailures = 0;
    _lastError = null;
    _pausedUntil = null;
    // 配置换了等于换了一条通道：把翻译器的窗口计数一起清掉，
    // 否则旧配置吃掉的额度会继续压着新配置的前几次请求
    _translator.resetStats();
    revision.value++;
  }

  /// 连通性自检：用当前配置发一次最小请求
  ///
  /// 成功返回一句可读结果，失败直接把异常抛给调用方展示。
  Future<String> testConnection() async {
    await warmUp();
    final Stopwatch watch = Stopwatch()..start();
    try {
      final String reply = await _translator.testConnection();
      watch.stop();
      _lastError = null;
      _consecutiveFailures = 0;
      _pausedUntil = null;
      _requestCount++;
      revision.value++;
      return '连接成功，耗时 ${watch.elapsedMilliseconds} 毫秒，回显：$reply';
    } catch (error) {
      watch.stop();
      _failureCount++;
      _lastError = error is TranslationException
          ? error.message
          : error.toString();
      revision.value++;
      rethrow;
    }
  }

  /// 立刻重试：清冷却再跑队列
  Future<void> retryNow() async {
    _pausedUntil = null;
    _consecutiveFailures = 0;
    _lastError = null;
    _translator.resetStats();
    // 用户主动点「立刻重试」：之前放弃的段落原样放回队列，尝试次数也清零
    _pending.addAll(_abandoned);
    _abandoned.clear();
    _attempts.clear();
    revision.value++;
    if (_enabled && _pending.isNotEmpty) unawaited(_drain());
  }

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
    if (!value) {
      _cancelDrain();
      _pending.clear();
      _attempts.clear();
      _priority.clear();
      revision.value++;
      return;
    }
    _pausedUntil = null;
    revision.value++;
    unawaited(_drain());
  }

  /// 同步取译文：命中缓存返回译文，否则返回原文并把段落排进队列
  ///
  /// [priority] 用于书名、简介、标签、目录标题这类决定页面骨架的短文本，
  /// 它们会插到正文段落前面先翻。
  String translateSync(String text, {bool priority = false}) {
    final String source = text.trim();
    if (source.isEmpty) return text;
    if (!_enabled) return text;
    final String key = _keyOf(source);
    final String? cached = _cache.get(key);
    // 旧版本可能把“原样退回”的结果当成译文存了下来，这种命中等于没译，
    // 判出来当未译重新排队，否则那一段会永久停在日文
    if (cached != null && !_looksUntranslated(source, cached)) return cached;
    // 已经试满次数被放弃的段落直接给原文，避免刷新一次就重新排队一次
    if (_abandoned.containsKey(key)) return text;
    _enqueue(key, source, priority: priority);
    return text;
  }

  Future<void> flush() => _cache.flush();

  Future<void> clearCache() async {
    await _cache.clear();
    _abandoned.clear();
    _priority.clear();
    revision.value++;
  }

  /// 缓存键 = 配置指纹 + 原文摘要
  ///
  /// 指纹含接口地址、模型与提示词版本，换配置后旧译文不再命中，
  /// 避免继续用别的模型产出的译文。
  String _keyOf(String text) {
    return '$_fingerprint:${sha256.convert(utf8.encode(text))}';
  }

  /// 当前配置指纹，取前 12 位十六进制
  String get _fingerprint {
    final String raw = '${AgnesTranslator.baseUrl}|'
        '${AgnesTranslator.model}|${AgnesTranslator.promptRevision}';
    final String? cached = _fpCache;
    if (cached != null && _fpRaw == raw) return cached;
    _fpRaw = raw;
    final String value =
        sha256.convert(utf8.encode(raw)).toString().substring(0, 12);
    _fpCache = value;
    return value;
  }

  void _enqueue(String key, String source, {bool priority = false}) {
    if (priority) _priority.add(key);
    if (_pending.containsKey(key)) {
      // 这段已在队列里，但用户此刻正看着它：提到队首，先翻正在读的这一页
      _promote(key);
      if (paused) {
        _scheduleResume();
      } else {
        _scheduleDrain();
      }
      return;
    }
    _pending[key] = source;
    if (paused) {
      _scheduleResume();
      return;
    }
    _scheduleDrain();
  }

  /// 把已在队列里的段落提到队首
  ///
  /// 每分钟只有 9 次机会，整章入队后默认按顺序翻，用户当前页要排到最后。
  /// 阅读页在译文变化时会重新加工当前页，命中的段落会再次走 [_enqueue]，
  /// 于是正在看的那一页自然被顶到队首，等的人不用等整章译完。
  /// 排在前面不足 [_promoteThreshold] 段时不动，避免同一页反复重排队列。
  void _promote(String key) {
    final List<String> keys = _pending.keys.toList(growable: false);
    final int index = keys.indexOf(key);
    if (index <= 0 || index < _promoteThreshold) return;
    final Map<String, String> rebuilt = <String, String>{
      key: _pending[key]!,
    };
    for (final MapEntry<String, String> entry in _pending.entries) {
      if (entry.key == key) continue;
      rebuilt[entry.key] = entry.value;
    }
    _pending
      ..clear()
      ..addAll(rebuilt);
  }

  /// 攒一小会儿再开跑
  ///
  /// 同步渲染会一次塞进整页段落，立刻 drain 只能取到第一段，
  /// 等于把一次请求额度浪费在单段上。
  void _scheduleDrain() {
    if (_drainTimer != null || _running) return;
    _drainTimer = Timer(_drainDelay, () {
      _drainTimer = null;
      unawaited(_drain());
    });
  }

  void _cancelDrain() {
    _drainTimer?.cancel();
    _drainTimer = null;
  }

  Future<void> _drain() async {
    if (_running || !_enabled) return;
    if (paused) {
      _scheduleResume();
      return;
    }
    if (!_translator.available) {
      _lastError = '未配置访问串';
      revision.value++;
      return;
    }
    _running = true;
    try {
      while (_pending.isNotEmpty && _enabled && !paused) {
        final int before = _pending.length;
        // 先丢掉已经不在队列里的优先键，再按“优先键 → 其余”的顺序装批次
        _priority.removeWhere((String key) => !_pending.containsKey(key));
        final List<String> ordered = <String>[
          ..._priority,
          ..._pending.keys.where((String key) => !_priority.contains(key)),
        ];
        final List<String> keys = <String>[];
        final List<String> sources = <String>[];
        int chars = 0;
        for (final String orderedKey in ordered) {
          final String? orderedValue = _pending[orderedKey];
          if (orderedValue == null) continue;
          keys.add(orderedKey);
          sources.add(orderedValue);
          chars += orderedValue.length;
          // 先装进这一段再判：单段超过预算也要独占一次请求发出去，
          // 不能因为超长就永远留在队列里
          if (chars >= _maxBatchChars) break;
          if (keys.length >= _maxBatchSegments) break;
        }
        _requestCount++;
        try {
          final List<String> outputs = await _translator.translate(sources);
          _consecutiveFailures = 0;
          _lastError = null;
          _applyResult(keys, outputs);
        } on TranslationQuotaException catch (error) {
          _lastError = error.message;
          _pausedUntil = DateTime.now().add(error.retryAfter ?? _failureCooldown);
        } on TranslationException catch (error) {
          _lastError = error.message;
          _consecutiveFailures++;
          _countAttempts(keys);
          _dropExhausted(keys);
          // 这一批没译成：剩下没被丢弃的先挪到队尾，让别的段落接着试。
          // 否则队首那几段会连续重试、把每分钟 9 次的额度全吃掉，
          // 后面正常段落一段都译不出来。
          _rotateFailed(keys);
          if (_consecutiveFailures >= _maxConsecutiveFailures) {
            _pausedUntil = DateTime.now().add(_failureCooldown);
          }
        } finally {
          _failureCount = _translator.failureCount;
        }
        revision.value++;
        await _cache.flush();
        if (_pending.length >= before) break;
      }
    } finally {
      _running = false;
    }
    if (_pending.isNotEmpty && _enabled) {
      if (paused) {
        _scheduleResume();
      } else {
        _scheduleRetry();
      }
    }
  }

  /// 平假名与片假名
  static final RegExp _kanaPattern = RegExp(r'[\u3040-\u309F\u30A0-\u30FF]');

  /// 汉字与假名，用来算假名在译文里的占比
  static final RegExp _cjkPattern =
      RegExp(r'[\u4e00-\u9fff\u3040-\u309F\u30A0-\u30FF]');

  /// 判断“译了等于没译”
  ///
  /// 大模型偶尔把原文原样退回，或者只改了几个字；这种结果一旦写进缓存就会
  /// 永久显示日文，界面上看起来就是“这一段怎么都不更新”。这里按空串、
  /// 与原文相同、假名残留过多三种情况判掉，让它重新排队而不是存成译文。
  static bool _looksUntranslated(String source, String output) {
    final String out = output.trim();
    if (out.isEmpty) return true;
    if (out == source.trim()) return true;
    final int kana = _kanaPattern.allMatches(out).length;
    if (kana == 0) return false;
    final int cjk = _cjkPattern.allMatches(out).length;
    // 整段只有假名，肯定没译
    if (cjk == 0) return true;
    return kana / cjk > 0.35;
  }

  void _applyResult(List<String> keys, List<String> outputs) {
    for (int i = 0; i < keys.length; i++) {
      final String key = keys[i];
      final String value = i < outputs.length ? outputs[i] : '';
      final String source = _pending[key] ?? '';
      if (value.isEmpty || _looksUntranslated(source, value)) {
        // 返回里缺这一段，或者模型把日文原样退了回来：算一次尝试，到顶就丢弃。
        // 不计数会让同一批在队列里反复重发，界面一直卡在“待译”。
        final int used = (_attempts[key] ?? 0) + 1;
        if (used >= _maxAttemptsPerSegment) {
          _abandoned[key] = _pending.remove(key) ?? '';
          _attempts.remove(key);
        } else {
          _attempts[key] = used;
        }
        continue;
      }
      _pending.remove(key);
      _attempts.remove(key);
      _cache.put(key, value);
    }
  }

  void _countAttempts(List<String> keys) {
    for (final String key in keys) {
      _attempts[key] = (_attempts[key] ?? 0) + 1;
    }
  }

  void _dropExhausted(List<String> keys) {
    for (final String key in keys) {
      final int count = _attempts[key] ?? 0;
      if (count >= _maxAttemptsPerSegment) {
        _abandoned[key] = _pending.remove(key) ?? '';
        _attempts.remove(key);
      }
    }
  }

  /// 把刚失败的一批段落挪到队尾（仍保留在队列里，尝试次数不清零）
  ///
  /// 失败段落留在队首时，下一轮 drain 会原样再发同一批，把宝贵的请求额度
  /// 连续投在同一批上；挪到队尾后其他段落能先翻出来，坏批次等下一轮。
  void _rotateFailed(List<String> keys) {
    final List<String> survivors = <String>[];
    for (final String key in keys) {
      if (_pending.containsKey(key)) survivors.add(key);
    }
    if (survivors.isEmpty) return;
    final Map<String, String> rebuilt = <String, String>{};
    for (final MapEntry<String, String> entry in _pending.entries) {
      if (survivors.contains(entry.key)) continue;
      rebuilt[entry.key] = entry.value;
    }
    for (final String key in survivors) {
      final String? source = _pending[key];
      if (source != null) rebuilt[key] = source;
    }
    _pending
      ..clear()
      ..addAll(rebuilt);
  }

  void _scheduleResume() {
    _timer?.cancel();
    final DateTime? until = _pausedUntil;
    Duration wait = _failureCooldown;
    if (until != null) {
      wait = until.difference(DateTime.now());
      if (wait.isNegative) wait = const Duration(seconds: 1);
    }
    _timer = Timer(wait, () {
      _pausedUntil = null;
      if (_enabled && _pending.isNotEmpty) unawaited(_drain());
    });
  }

  void _scheduleRetry() {
    _timer?.cancel();
    _timer = Timer(_retryDelay, () {
      if (_enabled && _pending.isNotEmpty && !paused) unawaited(_drain());
    });
  }
}
