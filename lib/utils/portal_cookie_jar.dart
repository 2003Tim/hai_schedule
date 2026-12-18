import 'dart:io';

import 'package:hai_schedule/utils/portal_origin_policy.dart';

/// Isolate the cookies each trusted host returned, even when a server uses a
/// parent-domain attribute. A CAS cookie is never sent to the schedule API.
class PortalCookieJar {
  final Map<String, Map<(String, String), Cookie>> _hosts = {};

  void store(Uri origin, Iterable<String> headers, {DateTime? now}) {
    if (!PortalOriginPolicy.permits(origin)) return;
    final currentTime = now ?? DateTime.now();
    final hostCookies = _hosts.putIfAbsent(origin.host, () => {});
    for (final header in headers) {
      try {
        final cookie = Cookie.fromSetCookieValue(header);
        final domain = cookie.domain?.toLowerCase().replaceFirst(
          RegExp(r'^\.'),
          '',
        );
        if (domain != null &&
            domain != origin.host &&
            (domain != 'hainanu.edu.cn' || !origin.host.endsWith('.$domain'))) {
          continue;
        }
        final path = cookie.path;
        final scopePath =
            path != null && path.startsWith('/')
                ? path
                : _defaultPath(origin.path);
        final key = (scopePath, cookie.name);
        final maxAge = cookie.maxAge;
        if (maxAge != null) {
          cookie.expires = currentTime.add(
            Duration(seconds: maxAge.clamp(-1, 31536000)),
          );
        }
        if (cookie.value.isEmpty ||
            (cookie.expires != null && !cookie.expires!.isAfter(currentTime))) {
          hostCookies.remove(key);
        } else {
          hostCookies[key] = cookie;
        }
      } on FormatException {
        // Ignore malformed individual Set-Cookie entries.
      } on HttpException {
        // Ignore malformed individual Set-Cookie entries.
      }
    }
  }

  String headerFor(Uri uri, {DateTime? now}) {
    if (!PortalOriginPolicy.permits(uri)) return '';
    final hostCookies = _hosts[uri.host];
    if (hostCookies == null) return '';
    final currentTime = now ?? DateTime.now();
    final path = uri.path.isEmpty ? '/' : uri.path;
    final applicable =
        hostCookies.entries.where((entry) {
            final scope = entry.key.$1;
            final expires = entry.value.expires;
            return (expires == null || expires.isAfter(currentTime)) &&
                (path == scope ||
                    path.startsWith(scope.endsWith('/') ? scope : '$scope/'));
          }).toList()
          ..sort(
            (left, right) => right.key.$1.length.compareTo(left.key.$1.length),
          );
    return applicable
        .map((entry) => '${entry.value.name}=${entry.value.value}')
        .join('; ');
  }

  static String _defaultPath(String path) {
    final slash = path.lastIndexOf('/');
    return slash <= 0 ? '/' : path.substring(0, slash);
  }
}
