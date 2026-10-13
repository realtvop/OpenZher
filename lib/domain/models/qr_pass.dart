enum QrPassMode {
  ymtV1,
  encryptInfoV2,
}

class QrPass {
  final String payload;
  final QrPassMode mode;
  final DateTime? expiresAt;
  final DateTime updatedAt;
  final bool isFromCache;

  const QrPass({
    required this.payload,
    required this.mode,
    required this.updatedAt,
    this.expiresAt,
    this.isFromCache = false,
  });

  bool get isExpired {
    final exp = expiresAt;
    if (exp == null) return false;
    return DateTime.now().isAfter(exp);
  }

  String get modeLabel {
    return switch (mode) {
      QrPassMode.ymtV1 => '一码通 · 动态通行码',
      QrPassMode.encryptInfoV2 => '睿易行 · 加密通行码',
    };
  }
}
