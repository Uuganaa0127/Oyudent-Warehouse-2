import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, OSError, SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/login_api.dart';

http.Response reply(Object? data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'success', 'data': data})),
  200,
);

void main() {
  const root = 'https://api.oyudent.com/admin/api/v1/admin-user';
  test(
    'Connection check uses only an anonymous request to the info endpoint',
    () async {
      for (final (response, failure) in [
        (http.Response('unauthorized', 401), null),
        (reply({}), null),
        (http.Response('<html>intercepted</html>', 200), LoginFailure.invalid),
        (http.Response('{}', 200), LoginFailure.invalid),
        (http.Response('forbidden', 403), LoginFailure.blocked),
        (http.Response('unavailable', 503), LoginFailure.unavailable),
      ]) {
        var calls = 0;
        final client = MockClient((request) async {
          calls++;
          expect(request.method, 'GET');
          expect(request.url.toString(), '$root/info');
          expect(request.followRedirects, isFalse);
          expect(request.bodyBytes, isEmpty);
          expect(request.headers['Authorization'] ?? '', isEmpty);
          expect(request.headers['Cookie'], isNull);
          return response;
        });
        final check = checkOyudentConnection(client: client);
        if (failure == null) {
          await check;
        } else {
          await expectLater(check, throwsA(failure));
        }
        expect(calls, 1);
      }
    },
  );

  test('Native connection errors identify the failed step without exposing client details', () async {
    SocketException socket(int code) => SocketException(
      'private input',
      osError: OSError('private input', code),
    );
    for (final (error, failure) in [
      (socket(11001), LoginFailure.dns),
      (socket(10013), LoginFailure.blocked),
      (socket(10061), LoginFailure.refused),
      (socket(10060), LoginFailure.timeout),
      (
        const SocketException('Failed host lookup private input'),
        LoginFailure.dns,
      ),
      (const HandshakeException('private input'), LoginFailure.tls),
    ]) {
      final client = MockClient((request) async => throw error);
      await expectLater(
        checkOyudentConnection(client: client),
        throwsA(failure),
      );
      await expectLater(
        loginOyudent('user', 'input', client: client),
        throwsA(failure),
      );
      for (final mn in [true, false]) {
        expect(failure.message(mn), isNot(contains('private input')));
      }
    }
  });

  test(
    'Access metadata is limited to verified roles and permissions',
    () async {
      final client = MockClient(
        (request) async => request.method == 'POST'
            ? reply({'accessToken': 'fixture', 'roleCode': 'admin'})
            : reply({
                'id': 17,
                'password': 'private input',
                'token': 'private input',
                'roles': [
                  'staff',
                  {'token': 'private input'},
                ],
                'perms': ['count', null, 42],
                'roleCode': 'user',
                'phone': 'private input',
                'other': 'private input',
              }),
      );
      final session = await loginOyudent('user', 'input', client: client);
      expect(session.access, {
        'roles': ['staff'],
        'perms': ['count'],
        'roleCode': 'user',
      });
      expect(
        () => session.access['roleCode'] = 'admin',
        throwsUnsupportedError,
      );
    },
  );
  test(
    'POS sign-in posts JSON and verifies the profile with the returned bearer',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return requests.length == 1
            ? reply({'accessToken': 'fixture'})
            : reply({'id': 17, 'name': ' Тест ', 'username': 'user'});
      });
      final session = await loginOyudent(
        '  хэрэглэгч ',
        ' үг&= ',
        client: client,
      );
      expect(requests, hasLength(2));
      for (final req in requests) {
        expect(req.followRedirects, isFalse);
        expect(req.headers['Accept'], 'application/json');
      }
      final login = requests.first, info = requests.last;
      expect(login.method, 'POST');
      expect(login.url.toString(), '$root/login');
      expect(login.headers['Authorization'], isNull);
      expect(login.headers['Content-Type'], 'application/json');
      expect(jsonDecode(utf8.decode(login.bodyBytes)), {
        'username': 'хэрэглэгч',
        'password': ' үг&= ',
      });
      expect(info.method, 'GET');
      expect(info.url.toString(), '$root/info');
      expect(info.headers['Authorization'], 'Bearer fixture');
      expect(info.bodyBytes, isEmpty);
      expect(session.token, 'fixture');
      expect(session.accountId, '17');
      expect(session.displayName, 'Тест');
      expect(session.toString(), isNot(contains('fixture')));
    },
  );

  test(
    'POS token variations and profile fallback names are supported',
    () async {
      for (final data in [
        'fixture',
        {'token': 'fixture'},
        {'access_token': 'Bearer fixture'},
      ]) {
        final client = MockClient((r) async {
          if (r.method == 'POST') return reply(data);
          expect(r.headers['Authorization'], 'Bearer fixture');
          return reply({'name': ' ', 'email': 'example@example.org'});
        });
        final session = await loginOyudent('user', 'input', client: client);
        expect(session.displayName, 'example@example.org');
        expect(session.accountId, 'user');
      }
    },
  );

  test('Incomplete sign-in does not send any request', () async {
    final client = MockClient((_) async => fail('Unexpected request'));
    for (final (name, password) in [('  ', 'input'), ('user', '')]) {
      await expectLater(
        loginOyudent(name, password, client: client),
        throwsA(LoginFailure.missing),
      );
    }
  });

  test(
    'Empty, missing or malformed token data stops before requesting a profile',
    () async {
      for (final data in [
        null,
        {},
        true,
        '',
        {'token': 12},
        'bad token',
        'value\r\nX-Test: bad',
      ]) {
        final client = MockClient((req) async {
          expect(req.method, 'POST');
          return reply(data);
        });
        await expectLater(
          loginOyudent('user', 'input', client: client),
          throwsA(LoginFailure.invalid),
        );
      }
    },
  );

  test(
    'Rejects explicit API failure even when the response is HTTP 200',
    () async {
      final client = MockClient((req) async {
        expect(req.method, 'POST');
        return http.Response('{"status":"error","data":"rejected"}', 200);
      });
      await expectLater(
        loginOyudent('user', 'input', client: client),
        throwsA(LoginFailure.credentials),
      );
    },
  );

  test('HTTP failures never retry or forward sign-in to another URL', () async {
    for (final (status, failure) in [
      (307, LoginFailure.unavailable),
      (401, LoginFailure.credentials),
      (403, LoginFailure.denied),
      (404, LoginFailure.route),
      (405, LoginFailure.route),
      (407, LoginFailure.proxy),
      (422, LoginFailure.credentials),
      (429, LoginFailure.limited),
      (500, LoginFailure.unavailable),
      (504, LoginFailure.timeout),
      (505, LoginFailure.unavailable),
    ]) {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return http.Response(
          'response containing private input',
          status,
          headers: {'location': 'https://example.org/'},
        );
      });
      await expectLater(
        loginOyudent('user', 'input', client: client),
        throwsA(failure),
      );
      expect(calls, 1);
      for (final mn in [true, false]) {
        expect(failure.message(mn), isNot(contains('private input')));
      }
    }
  });

  test('A missing or unauthorized account cannot complete sign-in', () async {
    for (final (response, failure) in [
      (reply(null), LoginFailure.invalid),
      (reply({}), LoginFailure.invalid),
      (http.Response('unexpected', 200), LoginFailure.invalid),
      (http.Response('denied', 401), LoginFailure.denied),
      (
        http.Response('{"status":"error","data":{"name":"Rejected"}}', 200),
        LoginFailure.denied,
      ),
    ]) {
      final client = MockClient(
        (r) async => r.method == 'POST' ? reply('fixture') : response,
      );
      await expectLater(
        loginOyudent('user', 'input', client: client),
        throwsA(failure),
      );
    }
  });

  test('Connection and timeout failures return localizable messages', () async {
    final failing = MockClient(
      (_) async => throw http.ClientException('sensitive network detail'),
    );
    await expectLater(
      loginOyudent('user', 'input', client: failing),
      throwsA(LoginFailure.connection),
    );
    final response = Completer<http.Response>();
    final slow = MockClient((_) => response.future);
    await expectLater(
      loginOyudent(
        'user',
        'input',
        client: slow,
        timeout: const Duration(milliseconds: 5),
      ),
      throwsA(LoginFailure.timeout),
    );
    response.complete(reply('late'));
    for (final error in LoginFailure.values) {
      expect(error.message(true), matches('[А-Яа-яӨөҮү]'));
      expect(error.message(false), isNot(contains('sensitive network detail')));
      expect(error.message(false), isNotEmpty);
    }
  });
}
