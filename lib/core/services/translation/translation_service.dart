import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/translation/mymemory_translator.dart';
import 'package:quick_write/core/services/translation/translation_cache.dart';
import 'package:quick_write/core/services/translation/volc_translator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 轻小说阅读页的翻译服务
///
/// 双通道：火山翻译为主通道，MyMemory 为备用通道，连续失败自动切换。
/// 渲染期 [translateSync] 不阻塞：命中缓存返回译文，否则先返回日文原文并入队，
/// 后台译完一批就让 [revision] 自增，页面据此把正文换成中文。
/// 请求串行 + 固定间隔；批量失败的段落放回队列尾部重试，同一段最多试 3 次。
/// 连续失败 3 次换通道并清空冷却，90 秒内再次连续失败 3 次则暂停 60 秒，
/// 暂停结束由定时器自动恢复队列，不会让队列卡死。
class TranslationService {
  TranslationService._();

  /// 全局单例，页面与顶层翻译函数共用
  static final TranslationService instance = TranslationService._();

  /// 译完一批自增，页面监听它刷新
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 开关存 shared_preferences，默认打开（用户可以关）
  static const String _enabledKey = 'translation.mymemory.enabled';

  /// 两次请求之间的间隔
  static const Duration _requestGap = Duration(milliseconds: 60);

  /// 连续失败到这个数就换一条通道
  static const int _maxConsecutiveFailures = 3;

  /// 换通道后这么短时间内又连续失败，说明两条通道都不健康
  static const Duration _switchWindow = Duration(seconds: 90);

  /// 两条通道都不可用时的暂停时长
  static const Duration _failureCooldown = Duration(seconds: 60);

  /// 额度用尽且无通道可换时的冷却时间
  static const Duration _quotaCooldown = Duration(hours: 6);

  /// 同一段最多重试次数，超过就放弃，避免死循环
  static const int _maxAttemptsPerSegment = 3;

  /// 重试前的等待时间，给打不通的接口留点喘息
  static const Duration _retryDelay = Duration(milliseconds: 1500);

  /// MyMemory 一批最多拼多少段
  static const int _mymemoryBatchSegments = 20;

  final VolcTranslator _volc = VolcTranslator();
  final MyMemoryTranslator _mymemory = MyMemoryTranslator();
  final TranslationCache _cache = TranslationCache();

  /// 待译队列：键是原文哈希，值保留插入顺序，天然就是先进先出
  final Map<String, String> _pending = <String, String>{};

  /// 每段已经失败过几次，成功或放弃后清掉
  final Map<String, int> _attempts = <String, int>{};

  /// 当前通道：true 走火山，false 走 MyMemory
  bool _useVolc = true;

  /// 各通道是否已被判定额度用尽，用尽的不再切回去
  bool _volcQuota = false;
  bool _mymemoryQuota = false;

  bool _enabled = true;
  bool _ready = false;
  bool _running = false;

  /// 本轮批量失败过，drain 要让出控制权后延迟重试
  bool _failedThisRound = false;

  int _requestCount = 0;
  int _failureCount = 0;
  int _consecutiveFailures = 0;

  DateTime? _pausedUntil;
  DateTime? _lastSwitchAt;
  Timer? _resumeTimer;
  Timer? _retryTimer;

  /// 在线翻译是否打开
  bool get enabled => _enabled;

  /// 已缓存的译文条数
  int get cacheSize => _cache.length;

  /// 本次启动后发起的请求数
  int get requestCount => _requestCount;

  /// 本次启动后失败的请求数
  int get failureCount => _failureCount;

  /// 当前通道的中文名，设置页展示用
  String get channelName => _useVolc ? '火山翻译（免 key）' : 'MyMemory（免 key）';

  /// 当前是否处于暂停状态
  bool get paused {
    final DateTime? until = _pausedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// 待译队列长度
  int get pendingCount => _pending.length;

  /// 批量字符上限与段数上限按当前通道取值
  int get _chunkLimit =>
      _useVolc ? VolcTranslator.chunkLimit : MyMemoryTranslator.chunkLimit;

  int get _batchSegments =>
      _useVolc ? VolcTranslator.maxBatchSegments : _mymemoryBatchSegments;

  /// 统一按当前通道发请求
  Future<String> _request(String text) =>
      _useVolc ? _volc.translate(text) : _mymemory.translate(text);

  bool get _quotaExhausted =>
      _useVolc ? _volc.quotaExhausted : _mymemory.quotaExhausted;

  /// 读开关与磁盘缓存，重复调用只生效一次
  Future<void> warmUp() async {
    if (_ready) return;
    _ready = true;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_enabledKey) ?? true;
    } catch (error) {
      debugPrint('读取翻译开关失败: $error');
    }
    await _cache.load();
  }

  /// 切换开关并落盘；关掉时清空队列，打开时清掉冷却让队列马上跑起来
  Future<void> setEnabled(bool value) async {
    _enabled = value;
    if (value) {
      _pausedUntil = null;
      _consecutiveFailures = 0;
      _lastSwitchAt = null;
      _resumeTimer?.cancel();
      _resumeTimer = null;
      if (_pending.isNotEmpty) unawaited(_drain());
    } else {
      _pending.clear();
      _attempts.clear();
    }
    revision.value++;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledKey, value);
    } catch (error) {
      debugPrint('保存翻译开关失败: $error');
    }
  }

  /// 渲染期取译文
  ///
  /// 命中缓存返回中文；否则原样返回 [text]，并把这段排进后台队列。
  /// 暂停期间照样入队，只是不发请求，冷却结束会自动补译。
  String translateSync(String text) {
    final String source = text.trim();
    if (source.isEmpty) return text;
    if (!_enabled) return text;

    final String key = _hashOf(source);
    final String? cached = _cache.get(key);
    if (cached != null) return cached;

    _enqueue(key, source);
    return text;
  }

  /// 把内存里的译文立刻写盘，页面退出时调用
  Future<void> flush() => _cache.flush();

  /// 清空译文缓存
  Future<void> clearCache() async {
    await _cache.clear();
    revision.value++;
  }

  static String _hashOf(String text) {
    return sha256.convert(utf8.encode(text)).toString();
  }

  void _enqueue(String key, String source) {
    if (_pending.containsKey(key)) return;
    _pending[key] = source;
    if (paused) {
      _scheduleResume();
      return;
    }
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_enabled && _pending.isNotEmpty) {
        final DateTime? until = _pausedUntil;
        if (until != null) {
          if (DateTime.now().isBefore(until)) {
            _scheduleResume();
            break;
          }
          _pausedUntil = null;
        }

        final List<String> keys = <String>[];
        final List<String> sources = <String>[];
        final StringBuffer buffer = StringBuffer();
        final int chunkLimit = _chunkLimit;
        final int batchSegments = _batchSegments;
        for (final String key in _pending.keys.toList()) {
          final String piece = _pending[key] ?? '';
          if (piece.isEmpty) {
            _pending.remove(key);
            continue;
          }
          final int next = buffer.length + piece.length + 1;
          if (buffer.isNotEmpty && next > chunkLimit) break;
          if (buffer.isNotEmpty) buffer.write('\n');
          buffer.write(piece);
          keys.add(key);
          sources.add(piece);
          if (keys.length >= batchSegments) break;
        }
        if (keys.isEmpty) break;
        for (final String key in keys) {
          _pending.remove(key);
        }
        await Future<void>.delayed(_requestGap);
        await _translateBatch(keys, sources, buffer.toString());
        if (_failedThisRound) {
          _failedThisRound = false;
          if (_enabled && _pending.isNotEmpty && !paused) _scheduleRetry();
          break;
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _translateBatch(
    List<String> keys,
    List<String> sources,
    String batch,
  ) async {
    if (keys.isEmpty) return;
    if (keys.length == 1) {
      await _translateOne(keys.first, sources.first);
      return;
    }
    _requestCount++;
    try {
      final String translated = await _request(batch);
      final List<String> lines = translated.split('\n');
      if (lines.length == keys.length) {
        int cached = 0;
        final List<int> missing = <int>[];
        for (int i = 0; i < keys.length; i++) {
          final String line = lines[i].trim();
          if (line.isEmpty) {
            missing.add(i);
            continue;
          }
          _cache.put(keys[i], line);
          _attempts.remove(keys[i]);
          cached++;
        }
        if (cached > 0) {
          _consecutiveFailures = 0;
          revision.value++;
        }
        // 少了几段译文就退回逐段请求补，已经拿到的不动
        for (final int index in missing) {
          await Future<void>.delayed(_requestGap);
          await _translateOne(keys[index], sources[index]);
        }
        return;
      }
      // 行数对不上，无法可靠对齐，整批退成逐段请求
      for (int i = 0; i < keys.length; i++) {
        await Future<void>.delayed(_requestGap);
        await _translateOne(keys[i], sources[i]);
      }
    } on TranslationQuotaException catch (error) {
      _handleQuota(error.message, keys, sources);
    } on TranslationException catch (error) {
      debugPrint('批量翻译失败：${error.message}');
      _recordFailure();
      _requeue(keys, sources);
    } catch (error) {
      debugPrint('批量翻译异常：$error');
      _recordFailure();
      _requeue(keys, sources);
    }
  }

  Future<void> _translateOne(String key, String source) async {
    _requestCount++;
    try {
      final String translated = await _request(source);
      if (translated.isEmpty) {
        _recordFailure();
        _requeueOne(key, source);
        return;
      }
      _cache.put(key, translated);
      _attempts.remove(key);
      _consecutiveFailures = 0;
      revision.value++;
      // 这一条虽然拿到了译文，但通道已提示额度用尽，后面的就别再发了
      if (_quotaExhausted) {
        _handleQuota('通道额度已用尽', const <String>[], const <String>[]);
      }
    } on TranslationQuotaException catch (error) {
      _handleQuota(error.message, <String>[key], <String>[source]);
    } on TranslationException catch (error) {
      debugPrint('翻译失败：${error.message}');
      _recordFailure();
      _requeueOne(key, source);
    } catch (error) {
      debugPrint('翻译异常：$error');
      _recordFailure();
      _requeueOne(key, source);
    }
  }

  /// 记一次失败；连续失败到阈值就换通道，短时间内再次触发则暂停 60 秒
  void _recordFailure() {
    _failureCount++;
    _consecutiveFailures++;
    _failedThisRound = true;
    if (_consecutiveFailures < _maxConsecutiveFailures) return;
    _consecutiveFailures = 0;
    final DateTime now = DateTime.now();
    final DateTime? last = _lastSwitchAt;
    final bool recent = last != null && now.difference(last) < _switchWindow;
    _lastSwitchAt = now;
    _switchChannel();
    if (recent) {
      _pausedUntil = now.add(_failureCooldown);
      _scheduleResume();
    }
  }

  /// 切到另一条通道并清空冷却；另一条已判额度用尽时就原地不动
  void _switchChannel() {
    if (_useVolc) {
      if (!_mymemoryQuota) _useVolc = false;
    } else if (!_volcQuota) {
      _useVolc = true;
    }
    _consecutiveFailures = 0;
    _pausedUntil = null;
    _resumeTimer?.cancel();
    _resumeTimer = null;
  }

  /// 额度用尽：先换通道，两条都用尽才长时间停手
  void _handleQuota(
    String message,
    List<String> keys,
    List<String> sources,
  ) {
    debugPrint('翻译通道额度受限：$message');
    _failedThisRound = true;
    if (_useVolc) {
      _volcQuota = true;
    } else {
      _mymemoryQuota = true;
    }
    _requeue(keys, sources);
    if (_useVolc && !_mymemoryQuota) {
      _switchChannel();
      return;
    }
    if (!_useVolc && !_volcQuota) {
      _switchChannel();
      return;
    }
    _pausedUntil = DateTime.now().add(_quotaCooldown);
    _scheduleResume();
  }

  /// 失败段落放回队列尾部，超过重试上限就放弃
  void _requeue(List<String> keys, List<String> sources) {
    for (int i = 0; i < keys.length; i++) {
      _requeueOne(keys[i], sources[i]);
    }
  }

  void _requeueOne(String key, String source) {
    final int attempts = (_attempts[key] ?? 0) + 1;
    _attempts[key] = attempts;
    if (attempts > _maxAttemptsPerSegment) {
      _attempts.remove(key);
      return;
    }
    _pending.remove(key);
    _pending[key] = source;
  }

  /// 冷却结束时自动恢复队列，避免队列被卡死
  void _scheduleResume() {
    final DateTime? until = _pausedUntil;
    if (until == null) return;
    Duration wait = until.difference(DateTime.now());
    if (wait.isNegative) wait = Duration.zero;
    wait += const Duration(milliseconds: 250);
    _resumeTimer?.cancel();
    _resumeTimer = Timer(wait, () {
      _resumeTimer = null;
      _pausedUntil = null;
      _consecutiveFailures = 0;
      _lastSwitchAt = null;
      if (_enabled && _pending.isNotEmpty) unawaited(_drain());
    });
  }

  /// 失败后延迟重试，不空转打接口
  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(_retryDelay, () {
      _retryTimer = null;
      if (_enabled && _pending.isNotEmpty && !paused) unawaited(_drain());
    });
  }
}
