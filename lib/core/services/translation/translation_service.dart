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
  static const int _maxBatchSegments = 20;
  static const int _maxAttemptsPerSegment = 3;
  static const int _maxConsecutiveFailures = 3;
  /// 入队后等一小会儿再开跑，让整页段落先攒齐再发
  static const Duration _drainDelay = Duration(milliseconds: 180);
  static const Duration _retryDelay = Duration(seconds: 3);
  static const Duration _failureCooldown = Duration(seconds: 60);

  final AgnesTranslator _translator = AgnesTranslator();
  final TranslationCache _cache = TranslationCache();
  final AgnesConfigStore _store = AgnesConfigStore();

  final Map<String, String> _pending = <String, String>{};
  final Map<String, int> _attempts = <String, int>{};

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
  int get failureCount => _failureCount;
  int get pendingCount => _pending.length;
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
    _consecutiveFailures = 0;
    _lastError = null;
    _pausedUntil = null;
    revision.value++;
    if (_enabled && _pending.isNotEmpty) unawaited(_drain());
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
      revision.value++;
      return;
    }
    _pausedUntil = null;
    revision.value++;
    unawaited(_drain());
  }

  /// 同步取译文：命中缓存返回译文，否则返回原文并把段落排进队列
  String translateSync(String text) {
    final String source = text.trim();
    if (source.isEmpty) return text;
    if (!_enabled) return text;
    final String key = _keyOf(source);
    final String? cached = _cache.get(key);
    if (cached != null) return cached;
    _enqueue(key, source);
    return text;
  }

  Future<void> flush() => _cache.flush();

  Future<void> clearCache() async {
    await _cache.clear();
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

  void _enqueue(String key, String source) {
    if (_pending.containsKey(key)) return;
    _pending[key] = source;
    if (paused) {
      _scheduleResume();
      return;
    }
    _scheduleDrain();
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
        final List<String> keys = <String>[];
        final List<String> sources = <String>[];
        for (final MapEntry<String, String> entry in _pending.entries) {
          keys.add(entry.key);
          sources.add(entry.value);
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

  void _applyResult(List<String> keys, List<String> outputs) {
    for (int i = 0; i < keys.length; i++) {
      final String key = keys[i];
      final String value = i < outputs.length ? outputs[i] : '';
      if (value.isEmpty) {
        // 返回里缺这一段：算一次尝试，到顶就丢弃。
        // 不计数会让同一批在队列里反复重发，界面一直卡在“待译”。
        final int used = (_attempts[key] ?? 0) + 1;
        if (used >= _maxAttemptsPerSegment) {
          _pending.remove(key);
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
        _pending.remove(key);
        _attempts.remove(key);
      }
    }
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
