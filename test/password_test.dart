import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:e_season_station/api.dart';
import 'package:e_season_station/screens/password_screens.dart';

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Future<StationApi> _signedIn(MockClient client) async {
  SharedPreferences.setMockInitialValues({});
  final api = StationApi(baseUrl: 'http://test.local', client: client);
  await api.login('station@eseason.test', 'ChangeMe#2026');
  return api;
}

MockClient _server(Future<http.Response> Function(http.Request) rest) => MockClient((req) async {
      if (req.url.path == '/api/auth/staff/login') {
        return _json(200, {'token': 'tok', 'staff': {'id': 's', 'fullName': 'Station', 'role': 'station_staff'}});
      }
      if (req.url.path == '/api/ticket-public-key') return http.Response('-----BEGIN PUBLIC KEY-----\nx\n', 200);
      return rest(req);
    });


Future<ValueGetter<Object?>> _open(WidgetTester tester, Widget screen) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Object? result;
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async =>
              result = await Navigator.push<Object>(context, MaterialPageRoute(builder: (_) => screen)),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return () => result;
}

void main() {
  group('StationApi passwords', () {
    test('forgot, reset and change send the right requests', () async {
      final seen = <String>[];
      final api = await _signedIn(_server((req) async {
        seen.add('${req.method} ${req.url.path}');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        switch (req.url.path) {
          case '/api/auth/staff/password/forgot':
            expect(body, {'email': 'station@eseason.test'});
            return _json(200, {'sent': true, 'devCode': '123456'});
          case '/api/auth/staff/password/reset':
            expect(body, {'email': 'station@eseason.test', 'code': '123456', 'newPassword': 'Station#New1'});
            return _json(200, {'reset': true});
          case '/api/staff/me':
            expect(req.headers['Authorization'], 'Bearer tok');
            expect(body, {'currentPassword': 'old-pass-1', 'newPassword': 'Station#New1'});
            return _json(200, {'id': 's'});
        }
        return _json(404, {});
      }));
      expect(await api.forgotPassword(' station@eseason.test '), '123456');
      await api.resetPassword('station@eseason.test', ' 123456 ', 'Station#New1');
      await api.changePassword('old-pass-1', 'Station#New1');
      expect(seen, ['POST /api/auth/staff/password/forgot', 'POST /api/auth/staff/password/reset', 'PATCH /api/staff/me']);
    });

    test('server messages and an expired session are reported', () async {
      final api = await _signedIn(_server((req) async => req.url.path == '/api/staff/me'
          ? _json(401, {'error': {'code': 'unauthorized', 'message': 'Invalid or expired token'}})
          : _json(400, {'error': {'code': 'reset_code_invalid', 'message': 'That code is incorrect or has expired. Ask for a new one'}})));
      await expectLater(api.resetPassword('a@b.lk', '000000', 'Station#New1'),
          throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('incorrect or has expired'))));
      await expectLater(api.changePassword('x', 'Station#New1'),
          throwsA(isA<ApiException>().having((e) => e.unauthorized, 'unauthorized', isTrue)));
    });
  });

  group('password screens', () {
    testWidgets('forgot password: code, new password, closes with true', (tester) async {
      final api = await _signedIn(_server((req) async => req.url.path.endsWith('/forgot')
          ? _json(200, {'sent': true, 'devCode': '654321'})
          : _json(200, {'reset': true})));
      final result = await _open(tester, ForgotPasswordScreen(api: api, initialEmail: 'station@eseason.test'));
      await tester.tap(find.text('Send code'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Demo mode: your code is 654321'), findsOneWidget);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), '654321');
      await tester.enterText(fields.at(1), 'Station#New1');
      await tester.enterText(fields.at(2), 'Station#New1');
      await tester.tap(find.text('Change password'));
      await tester.pumpAndSettle();
      expect(result(), true);
    });

    testWidgets('change password checks the two new passwords before calling the server', (tester) async {
      var calls = 0;
      final api = await _signedIn(_server((req) async {
        calls++;
        return _json(200, {});
      }));
      await _open(tester, ChangePasswordScreen(api: api));
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'old-pass-1');
      await tester.enterText(fields.at(1), 'Station#New1');
      await tester.enterText(fields.at(2), 'Different#1');
      await tester.tap(find.text('Change password').last);
      await tester.pumpAndSettle();
      expect(find.text('The two new passwords are not the same.'), findsOneWidget);
      expect(calls, 0);
    });
  });
}
