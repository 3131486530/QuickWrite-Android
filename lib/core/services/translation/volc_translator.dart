import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:quick_write/core/services/translation/mymemory_translator.dart'
    show TranslationException, TranslationQuotaException;

/// 火山翻译免 key 通道
///
/// 走 translate.volcengine.com 的 crx 接口，POST JSON：
/// {"text": "...", "source_language": "ja", "target_language": "zh",
///  "home_language": "zh"}，返回 {"translation": "..."}。
///
/// 免注册、免 API Key、国内域名直连。实测单次可吃 5000 字符（8000 报 400），
/// 多段用换行拼接时返回行数与输入一一对应（20 段、120 段均一致），
/// 平均耗时 0.25 秒；偶发 HTTP 500，按短退避重试。
class VolcTranslator {
  VolcTranslator({Dio? dio}) : _dio = dio ?? _createDio();

  /// 接口地址
  static const String _endpoint =
      'https://translate.volcengine.com/crx/translate/v1';

  /// 单次请求的原文上限，接口实测 5000 可用，留余量取 3000
  static const int chunkLimit = 3000;

  /// 一批最多拼多少段
  static const int maxBatchSegments = 60;

  /// 单段失败后的总尝试次数
  static const int _maxAttempts = 3;

  /// 长句硬切用的句末标点
  static const String _sentenceEnds = '。！？!?…；;';

  final Dio _dio;

  /// 火山接口没有额度耗尽的返回码，恒为 false
  bool get quotaExhausted => false;

  static Dio _createDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 25),
        responseType: ResponseType.json,
        headers: <String, String>{
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
      ),
    );
  }

  /// 把日文 [text] 译成简体中文，换行结构原样保留
  ///
  /// 多段文本会按换行分组拼成一次请求，返回后按换行拆回；
  /// 行数对不上时逐行重译，保证不会把错位译文写进缓存。
  Future<String> translate(String text) async {
    final String source = text.trim();
    if (source.isEmpty) return '';

    final List<String> results = <String>[];
    List<String> group = <String>[];
    int groupChars = 0;

    Future<void> flushGroup() async {
      if (group.isEmpty) return;
      final String joined = group.join('\n');
      final String translated = await _translateChunk(joined);
      final List<String> lines = translated.split('\n');
      if (lines.length == group.length) {
        results.addAll(lines);
      } else {
        for (final String one in group) {
          results.add(await _translateChunk(one));
        }
      }
      group = <String>[];
      groupChars = 0;
    }

    for (final String line in source.split('\n')) {
      final String piece = line.trim();
      if (piece.isEmpty) {
        await flushGroup();
        results.add('');
        continue;
      }
      for (final String fragment in splitSentences(piece)) {
        if (groupChars + fragment.length + 1 > chunkLimit) {
          await flushGroup();
        }
        group.add(fragment);
        groupChars += fragment.length + 1;
        if (group.length >= maxBatchSegments) await flushGroup();
      }
    }
    await flushGroup();
    return results.join('\n').trim();
  }

  /// 请求单段文本，撞上 500 或超时按短退避重试
  Future<String> _translateChunk(String chunk) async {
    TranslationException? last;
    for (int attempt = 0; attempt < _maxAttempts; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
      }
      try {
        return await _requestOnce(chunk);
      } on TranslationQuotaException {
        rethrow;
      } on TranslationException catch (error) {
        last = error;
      }
    }
    throw last ?? const TranslationException('翻译请求重试后仍失败');
  }

  /// 发一次请求并解析译文
  Future<String> _requestOnce(String chunk) async {
    final Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        _endpoint,
        data: <String, dynamic>{
          'text': chunk,
          'source_language': 'ja',
          // 目标语言只能是 zh，写 zh-CN 或 zh-Hans 都会返回英文
          'target_language': 'zh',
          'home_language': 'zh',
        },
      );
    } on DioException catch (error) {
      throw TranslationException('请求火山翻译失败：${error.type.name}');
    }

    Object? payload = response.data;
    if (payload is String) {
      final String body = payload.trim();
      if (body.isEmpty) {
        throw const TranslationException('火山翻译返回空响应');
      }
      try {
        payload = jsonDecode(body);
      } on FormatException {
        throw const TranslationException('火山翻译返回了无法识别的内容');
      }
    }
    if (payload is! Map) {
      throw const TranslationException('火山翻译返回了无法识别的内容');
    }

    final Map<String, dynamic> data = Map<String, dynamic>.from(payload);
    final Object? raw = data['translation'];
    if (raw is! String || raw.trim().isEmpty) {
      throw const TranslationException('火山翻译返回的译文为空');
    }
    return raw.trim();
  }

  /// 按句末标点切成不超过 [chunkLimit] 的片段
  ///
  /// 没有标点的长句会被硬切开，保证不会整段超长导致接口报 400。
  static List<String> splitSentences(String text) {
    final List<String> chunks = <String>[];
    final StringBuffer current = StringBuffer();
    int length = 0;

    for (final int codePoint in text.runes) {
      final String char = String.fromCharCode(codePoint);
      current.write(char);
      length++;
      if (length >= chunkLimit || _sentenceEnds.contains(char)) {
        _flush(chunks, current);
        length = 0;
      }
    }
    _flush(chunks, current);
    return chunks.isEmpty ? <String>[text] : chunks;
  }

  static void _flush(List<String> chunks, StringBuffer current) {
    final String piece = current.toString().trim();
    current.clear();
    if (piece.isNotEmpty) chunks.add(piece);
  }
}
