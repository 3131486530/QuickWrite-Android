/// 在线翻译通道的通用异常
class TranslationException implements Exception {
  const TranslationException(this.message);

  /// 给日志和设置页看的失败原因
  final String message;

  @override
  String toString() => message;
}

/// 请求被频率或额度挡住
///
/// 和普通失败区分开：这类失败只暂停发送、不清队列，
/// [retryAfter] 有值时按服务端给的时间退避，没有就用调度层的默认冷却。
class TranslationQuotaException extends TranslationException {
  const TranslationQuotaException(super.message, {this.retryAfter});

  /// 服务端建议的等待时长（retry-after 头）
  final Duration? retryAfter;
}