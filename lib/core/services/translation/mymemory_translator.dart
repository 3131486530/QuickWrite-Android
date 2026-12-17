import 'dart:convert';

import 'package:dio/dio.dart';

/// 翻译通道异常
///
/// 网络、接口返回异常、译文为空都收敛到这里，由上层决定是重试还是放弃。
class TranslationException implements Exception {
  const TranslationException(this.message);

  /// 面向日志的错误说明
  final String message;

  @override
  String toString() => 'TranslationException: $message';
}

/// 公共接口当日额度用完
///
/// 单独一类，因为它不该当作普通失败重试：再试只会继续拿错误，
/// 上层应直接停掉后台队列，等额度恢复。
class TranslationQuotaException extends TranslationException {
  const TranslationQuotaException(String message) : super(message);
}

/// MyMemory 免 key 翻译通道
///
/// 走公共 GET 接口，不需要 API Key，也不需要注册：
/// `https://api.mymemory.translated.net/get?q=...&langpair=ja|zh-CN`
///
/// 接口单次原文上限 500 字符，这里把每次请求压到 [chunkLimit] 以内，
/// 更长的文本按句末标点切成多段逐段请求，再按原顺序拼回。
class MyMemoryTranslator {
  MyMemoryTranslator({Dio? dio}) : _dio = dio ?? _createDio();

  /// 接口地址
  static const String _endpoint = 'https://api.mymemory.translated.net/get';

  /// 单次请求的原文上限，接口本身是 500 字符，留出余量避免边界报错
  static const int chunkLimit = 450;

  /// 句末标点，切分长文本用
  static const String _sentenceEnds = '。！？!?…；;：:\n';

  final Dio _dio;

  /// 上一次请求是否撞到配额上限
  ///
  /// 接口会把配额信息放在响应里，即使这一次仍返回了译文，
  /// 记下来让上层在后续请求前就停手。
  bool get quotaExhausted => _quotaExhausted;
  bool _quotaExhausted = false;

  static Dio _createDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
        responseType: ResponseType.plain,
        headers: <String, String>{
          'Accept': 'application/json',
        },
      ),
    );
  }

  /// 把日文 [text] 译成简体中文
  ///
  /// 空文本直接返回空串；接口连续失败或译文为空时抛 [TranslationException]。
  Future<String> translate(String text) async {
    final String source = text.trim();
    if (source.isEmpty) return '';

    final StringBuffer buffer = StringBuffer();
    for (final String chunk in splitSentences(source)) {
      buffer.write(await _translateChunk(chunk));
    }
    return buffer.toString().trim();
  }

  /// 请求单段文本，长度必须已经在 [chunkLimit] 以内
  Future<String> _translateChunk(String chunk) async {
    final Response<String> response;
    try {
      response = await _dio.get<String>(
        _endpoint,
        queryParameters: <String, dynamic>{
          'q': chunk,
          'langpair': 'ja|zh-CN',
        },
      );
    } on DioException catch (error) {
      throw TranslationException('请求翻译接口失败：${error.type.name}');
    }

    final String body = response.data ?? '';
    if (body.trim().isEmpty) {
      throw const TranslationException('翻译接口返回空响应');
    }

    final Object? decoded = jsonDecode(body);
    if (decoded is! Map) {
      throw const TranslationException('翻译接口返回了无法识别的内容');
    }
    final Map<String, dynamic> data = Map<String, dynamic>.from(decoded);

    final Object? rawStatus = data['responseStatus'];
    final int statusCode = rawStatus is num ? rawStatus.toInt() : 200;
    final bool quotaFinished = data['quotaFinished'] == true;

    final String translated = _readTranslatedText(data);
    if (quotaFinished) _quotaExhausted = true;

    if (statusCode != 200 || translated.isEmpty) {
      if (quotaFinished) {
        throw const TranslationQuotaException('MyMemory 今日免费额度已用完');
      }
      throw TranslationException('翻译接口返回异常状态：$statusCode');
    }
    return translated;
  }

  /// 译文可能落在 responseData.translatedText，也可能是平铺的 translatedText
  String _readTranslatedText(Map<String, dynamic> data) {
    final Object? nested = data['responseData'];
    if (nested is Map) {
      final Object? text = nested['translatedText'];
      if (text is String) return _cleanTranslated(text);
    }
    final Object? flat = data['translatedText'];
    if (flat is String) return _cleanTranslated(flat);
    return '';
  }

  /// 接口会把配额提示塞进译文里，这种内容不能当译文用
  String _cleanTranslated(String text) {
    final String result = text.trim();
    if (result.toUpperCase().contains('MYMEMORY WARNING')) return '';
    return result;
  }

  /// 按句末标点切成不超过 [chunkLimit] 的片段
  ///
  /// 没有标点的长句会被硬切开，保证不会出现超长而整段失败的情况。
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