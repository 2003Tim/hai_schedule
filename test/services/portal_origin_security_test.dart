import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hai_schedule/services/api_service.dart';
import 'package:hai_schedule/services/auth_credentials_service.dart';
import 'package:hai_schedule/services/portal_http_login_service.dart';
import 'package:hai_schedule/utils/portal_cookie_jar.dart';
import 'package:hai_schedule/utils/portal_origin_policy.dart';
import 'package:hai_schedule/utils/schedule_login_autofill_script.dart';

void main() {
  test(
    'portal origins require precise campus host, HTTPS and default port',
    () {
      expect(
        PortalOriginPolicy.normalizeNavigation(
          'http://jxgl.hainanu.edu.cn/jsxsd/',
        ),
        'https://jxgl.hainanu.edu.cn/jsxsd/',
      );
      for (final url in [
        'https://example.invalid/',
        'https://ehall.hainanu.edu.cn.example.invalid/',
        'https://ehall.hainanu.edu.cn:444/',
        'https://user@ehall.hainanu.edu.cn/',
        'http://authserver.hainanu.edu.cn/',
      ]) {
        expect(PortalOriginPolicy.permits(Uri.parse(url)), isFalse);
      }
      expect(
        ScheduleLoginAutofillScript.build(
          username: 'fixture',
          password: 'test',
        ),
        contains(PortalOriginPolicy.javaScriptGuard),
      );
    },
  );

  test('CAS cookies stay on CAS; paths and expiry apply independently', () {
    final jar = PortalCookieJar();
    final cas = Uri.parse('https://authserver.hainanu.edu.cn/authserver/login');
    final ehall = Uri.parse('https://ehall.hainanu.edu.cn/gsapp/class');
    jar.store(cas, ['SID=cas; Domain=hainanu.edu.cn; Path=/']);
    jar.store(ehall, [
      'SID=ehall; Path=/gsapp',
      'BAD=cross; Domain=authserver.hainanu.edu.cn',
    ]);
    expect(jar.headerFor(cas), 'SID=cas');
    expect(jar.headerFor(ehall), 'SID=ehall');
    expect(jar.headerFor(ehall.replace(path: '/gsappother')), isEmpty);
    jar.store(ehall, ['SID=deleted; Path=/gsapp; Max-Age=0']);
    expect(jar.headerFor(ehall), isEmpty);
  });

  for (final useForm in [false, true]) {
    test(
      'HTTP login blocks untrusted ${useForm ? 'form actions' : 'redirects'} before sending',
      () async {
        final client = Dio();
        final requests = <RequestOptions>[];
        client.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              final response =
                  useForm
                      ? Response<String>(
                        requestOptions: options,
                        statusCode: 200,
                        data:
                            '<form action="https://outside.invalid/login"><input name="username"><input name="password"></form>',
                      )
                      : Response<String>(
                        requestOptions: options,
                        statusCode: 302,
                        data: '',
                        headers: Headers.fromMap({
                          'location': [
                            'http://authserver.hainanu.edu.cn/login',
                          ],
                        }),
                      );
              handler.resolve(response);
            },
          ),
        );
        final future = PortalHttpLoginService(
          client: client,
        ).loginWithCredential(
          SavedPortalCredential(
            username: 'fixture-user',
            password: 'fixture-password',
          ),
        );
        await expectLater(future, throwsA(isA<ApiException>()));
        expect(requests, hasLength(1));
        expect(requests.single.method, 'GET');
        expect(requests.single.followRedirects, isFalse);
        expect(requests.single.data, isNull);
      },
    );
  }
}
