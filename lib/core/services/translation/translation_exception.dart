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

/// 请求在时限内没有返回
///
/// 单独成类是为了让上层区分"网络/额度问题"和"这一批太长译不完"：
/// 超时说明这批对模型来说太重，重发同一批往往还是超时，
/// 应当在重试前把批次改小，而不是原样再发三遍把整批段落丢掉。
class TranslationTimeoutException extends TranslationException {
  const TranslationTimeoutException(super.message);
}

/// 批量请求的返回行数和请求行数对不上
///
/// 单独成类是为了让上层只在形状不符时做拆批降级；
/// 网络错误和额度拦截不触发这种降级，避免请求数被无谓放大。
class TranslationShapeException extends TranslationException {
  const TranslationShapeException(super.message);
}