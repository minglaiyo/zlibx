// Sanitizer ported from the Kotlin rewrite
// (core/errorreport/ErrorSanitizer.kt), rules unchanged: reports may
// be copied/shared to the developer, so credentials, cookies, tokens
// and emails must never survive into a stored report.
class ErrorSanitizer {
  ErrorSanitizer._();

  static const int maxTextLength = 16000;
  static const int maxMessageLength = 2000;
  static const int maxBreadcrumbLength = 300;
  static const int maxExtraValueLength = 500;

  static final _headerRe = RegExp(
    r'\b(cookie|set-cookie|authorization|x-api-key)\s*[:=]\s*[^\r\n]+',
    caseSensitive: false,
  );
  static final _bearerRe = RegExp(
    r'\bbearer\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final _sessionParamRe = RegExp(
    r"""\b(remix_userid|remix_userkey|sessionid|session|usertoken|access_token|refresh_token|token|password|passwd|api_key|apikey)\s*[:=]\s*[^;\s&"']+""",
    caseSensitive: false,
  );
  static final _queryParamRe = RegExp(
    r'([?&](?:t|token|access_token|refresh_token|key|api_key|apikey|session|sessionid|auth|password|pass|email)=)[^&#\s]+',
    caseSensitive: false,
  );
  static final _userInfoRe = RegExp(r'(https?://)[^/@\s]+@');
  static final _jsonSecretRe = RegExp(
    r'("(?:password|passwd|token|session|remix_userkey|remix_userid|email|authorization|cookie)"\s*:\s*)"[^"]*"',
    caseSensitive: false,
  );
  static final _emailRe = RegExp(
    r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',
  );

  static const _sensitiveKeys = {
    'password',
    'passwd',
    'token',
    'access_token',
    'refresh_token',
    'cookie',
    'authorization',
    'remix_userkey',
    'remix_userid',
    'email',
  };

  static String sanitize(String? input, [int maxLength = maxTextLength]) {
    if (input == null || input.isEmpty) return '';
    var out = input;
    out = out.replaceAllMapped(
      _headerRe,
      (m) => '${m.group(1)}: ***',
    );
    out = out.replaceAll(_bearerRe, 'Bearer ***');
    out = out.replaceAllMapped(
      _sessionParamRe,
      (m) => '${m.group(1)}=***',
    );
    out = out.replaceAllMapped(_queryParamRe, (m) => '${m.group(1)}***');
    out = out.replaceAllMapped(_userInfoRe, (m) => '${m.group(1)}***@');
    out = out.replaceAllMapped(
      _jsonSecretRe,
      (m) => '${m.group(1)}"***"',
    );
    out = out.replaceAll(_emailRe, '***@***');
    return _truncate(out, maxLength);
  }

  static String sanitizeUrl(String url) => sanitize(url, 1000);

  static Map<String, String> sanitizeExtras(Map<String, String> extras) {
    if (extras.isEmpty) return const {};
    return extras.map((rawKey, rawValue) {
      var key = rawKey.trim();
      if (key.length > 64) key = key.substring(0, 64);
      if (key.isEmpty) key = 'key';
      final value = _sensitiveKeys.contains(key.toLowerCase())
          ? '***'
          : sanitize(rawValue, maxExtraValueLength);
      return MapEntry(key, value);
    });
  }

  static String _truncate(String text, int maxLength) {
    if (maxLength <= 0 || text.length <= maxLength) return text;
    return '${text.substring(0, maxLength)}\n…(已截断)';
  }
}
