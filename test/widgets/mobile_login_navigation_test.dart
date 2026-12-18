import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/models/schedule_source.dart';
import 'package:hai_schedule/services/schedule_login_fetch_service.dart';
import 'package:hai_schedule/widgets/login_webview_adapters.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  for (final source in ScheduleSource.values) {
    group(source.name, () {
      final service = ScheduleLoginFetchService(source: source);
      late List<String> reloads;

      setUp(() => reloads = []);

      NavigationDecision decide(String url, {bool mainFrame = true}) {
        return decideMobileLoginNavigation(
          NavigationRequest(url: url, isMainFrame: mainFrame),
          normalizeUrl: service.normalizeNavigationUrl,
          reload: reloads.add,
        );
      }

      test('ignores subframe navigation and does not reload', () {
        expect(
          decide('about:blank', mainFrame: false),
          NavigationDecision.navigate,
        );
        expect(reloads, isEmpty);
      });

      test('blocks disallowed main-frame navigation without reloading', () {
        expect(decide('https://example.com'), NavigationDecision.prevent);
        expect(decide('about:blank'), NavigationDecision.prevent);
        expect(reloads, isEmpty);
      });

      test('allows unchanged HTTPS school and authentication URLs', () {
        expect(
          decide('https://jxgl.hainanu.edu.cn/login'),
          NavigationDecision.navigate,
        );
        expect(
          decide('https://authserver.hainanu.edu.cn/authserver/login'),
          NavigationDecision.navigate,
        );
        expect(reloads, isEmpty);
      });

      test('upgrades HTTP once, then allows the normalized request', () {
        expect(
          decide('http://ehall.hainanu.edu.cn/app?tab=login'),
          NavigationDecision.prevent,
        );
        expect(reloads, ['https://ehall.hainanu.edu.cn/app?tab=login']);
        expect(decide(reloads.single), NavigationDecision.navigate);
        expect(reloads, hasLength(1));
      });
    });
  }
}
