import 'dart:convert';

/// Keep portal credentials on these exact HTTPS origins.
abstract final class PortalOriginPolicy {
  static const hosts = {
    'ehall.hainanu.edu.cn',
    'authserver.hainanu.edu.cn',
    'jxgl.hainanu.edu.cn',
  };

  static const allowedOrigins = {
    'https://ehall.hainanu.edu.cn',
    'https://authserver.hainanu.edu.cn',
    'https://jxgl.hainanu.edu.cn',
  };

  static bool permits(Uri uri) =>
      uri.scheme == 'https' &&
      uri.hasAuthority &&
      uri.userInfo.isEmpty &&
      uri.port == 443 &&
      hosts.contains(uri.host);

  /// For UI navigation only, upgrade old HTTP campus links before loading.
  static String? normalizeNavigation(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final normalized =
        uri.scheme == 'http' && !uri.hasPort
            ? uri.replace(scheme: 'https')
            : uri;
    return permits(normalized) ? normalized.toString() : null;
  }

  /// Re-check in the page itself, not only before scheduling script execution.
  static String get javaScriptGuard =>
      'if (${jsonEncode(allowedOrigins.toList())}.indexOf(location.origin) < 0) return;';
}
