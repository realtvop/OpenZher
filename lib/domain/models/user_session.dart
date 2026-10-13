class UserSession {
  final String accessToken;
  final String refreshToken;
  final int expires;
  final int expiresIn;
  final String userId;
  final String tokenType;
  final String? v1AccessToken;
  final String? mobile;
  final String? nickname;

  const UserSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expires,
    required this.expiresIn,
    required this.userId,
    this.tokenType = 'Bearer',
    this.v1AccessToken,
    this.mobile,
    this.nickname,
  });

  /// §3.3 Checks whether the token is still fresh (`expires - now >= 172800` = 2 days).
  bool get shouldRefresh {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return (expires - nowSec) < 172800;
  }

  bool get isExpired {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return expires <= nowSec;
  }

  UserSession copyWith({
    String? accessToken,
    String? refreshToken,
    int? expires,
    int? expiresIn,
    String? userId,
    String? tokenType,
    String? v1AccessToken,
    String? mobile,
    String? nickname,
  }) {
    return UserSession(
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expires: expires ?? this.expires,
      expiresIn: expiresIn ?? this.expiresIn,
      userId: userId ?? this.userId,
      tokenType: tokenType ?? this.tokenType,
      v1AccessToken: v1AccessToken ?? this.v1AccessToken,
      mobile: mobile ?? this.mobile,
      nickname: nickname ?? this.nickname,
    );
  }
}
