import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final roboto = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      roboto.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await roboto.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets(
    'Checking the connection is opt-in and never sends the entered credentials',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response(
          'Private response text',
          requests.length == 1 ? 401 : 503,
        );
      });
      final w = Workspace(StockBook.demo(), showLogin: true, apiClient: client);
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      Finder key(String name) => find.byKey(ValueKey(name));
      await t.enterText(key('login-name'), 'typed-name');
      await t.enterText(key('login-password'), 'typed-password');
      await t.pumpAndSettle();
      expect(requests, isEmpty);
      for (var i = 1; i <= 2; i++) {
        await t.ensureVisible(key('login-check'));
        await t.pumpAndSettle();
        await t.tap(key('login-check'));
        await t.pumpAndSettle();
        expect(requests, hasLength(i));
        final req = requests.last;
        expect(req.url.path, '/admin/api/v1/admin-user/info');
        expect(req.url.query, isEmpty);
        expect(req.method, 'GET');
        expect(req.bodyBytes, isEmpty);
        expect(req.headers.toString(), isNot(contains('typed-')));
        expect(req.headers['Authorization'] ?? '', isEmpty);
        expect(w.session, isNull);
        expect(w.showLogin, isTrue);
        expect(find.textContaining('Private response text'), findsNothing);
        expect(
          find.textContaining('Connected to Oyudent'),
          i == 1 ? findsOneWidget : findsNothing,
        );
        if (i == 2) {
          expect(
            find.text(LoginFailure.unavailable.message(false)),
            findsOneWidget,
          );
        }
        expect(t.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'An expired session during invoice loading clears the account and stops further requests',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 860);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final requests = <String>[];
      final auth = <String?>[];
      int? countWhenExpired;
      final client = MockClient((req) async {
        requests.add(req.url.path);
        auth.add(req.headers['Authorization']);
        if (req.url.path.endsWith('/branch/ref')) {
          return http.Response(
            '{"status":"success","data":[{"id":10,"name":"Oyudent"}]}',
            200,
          );
        }
        if (req.url.path.endsWith('/in-invoice/list')) {
          // Independent reads may already be in flight when the 401 arrives.
          await Future<void>.delayed(Duration.zero);
          countWhenExpired = requests.length;
          return http.Response('Session expired', 401);
        }
        if (req.url.path.endsWith('/warehouse/locations')) {
          return http.Response(
            '{"status":"success","data":{"rows":[],"locations":[],"warehouses":[]}}',
            200,
          );
        }
        return http.Response('{"status":"success","data":[]}', 200);
      });
      final w = Workspace(StockBook.demo(), apiClient: client);
      final originalCount = w.invoices.incoming(w.branch).length;
      w.enter(
        account: const LoginSession(
          token: 'mock-expired',
          displayName: 'Test',
          accountId: '11',
        ),
      );
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      expect(
        requests,
        contains('/admin/api/v1/in-invoice/list'),
        reason: w.onlineError,
      );
      expect(auth, everyElement('Bearer mock-expired'));
      expect(countWhenExpired, isNotNull);
      expect(requests.length, countWhenExpired);
      expect(
        requests,
        isNot(contains('/admin/api/v1/in-invoice/stock-detail/list')),
      );
      expect(w.session, isNull);
      expect(w.invoices.hasRemote, isFalse);
      expect(w.invoices.incoming(w.branch), hasLength(originalCount));
      expect(find.byKey(const ValueKey('login-name')), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  for (final width in [320, 1280]) {
    for (final mn in [false, true]) {
      testWidgets(
        'Sign in, read invoices, sign out and continue offline at $width ${mn ? "MN" : "EN"}',
        (t) async {
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = Size(width.toDouble(), width < 930 ? 640 : 860);
          addTearDown(t.view.resetDevicePixelRatio);
          addTearDown(t.view.resetPhysicalSize);
          const api = '/admin/api/v1';
          final requests = <String>[];
          final snapshots = <String>[];
          final client = MockClient((req) async {
            expect(req.url.scheme, 'https');
            expect(req.url.host, 'api.oyudent.com');
            final path = req.url.path;
            requests.add(path);
            http.Response reply(Object data) => http.Response.bytes(
              utf8.encode(jsonEncode({'status': 'success', 'data': data})),
              200,
            );
            if (path == '$api/admin-user/login') {
              expect(req.method, 'POST');
              expect(req.headers['Authorization'], isNull);
              final fields = jsonDecode(utf8.decode(req.bodyBytes));
              expect(fields['username'], 'login-fixture');
              if (fields['password'] == 'incorrect') {
                return http.Response('Private response text', 401);
              }
              expect(fields['password'], 'accepted-fixture');
              return reply({'accessToken': 'mock-session-only'});
            }
            expect(req.method, 'GET');
            expect(req.headers['Authorization'], 'Bearer mock-session-only');
            switch (path) {
              case '$api/admin-user/info':
                return reply({
                  'id': 17,
                  'name': 'Тест ажилтан',
                  'roles': ['test-private-role'],
                  'perms': ['test-private-perm'],
                  'roleCode': 'test-private-code',
                });
              case '$api/branch/ref':
                return reply([
                  {'id': 10, 'name': 'Oyudent'},
                  {'id': 22, 'name': 'Centech'},
                ]);
              case '$api/in-invoice/list':
              case '$api/in-invoice/stock-detail/list':
              case '$api/order/list':
              case '$api/order/internal-transfer/list':
                return reply([]);
              case '$api/warehouse/locations':
                return reply({'warehouses': [], 'rows': [], 'locations': []});
              case '$api/product/list':
                return reply([
                  {
                    'id': 101,
                    'name': 'Connected product',
                    'variants': [
                      {'id': 111, 'refNumber': 'TESTREF'},
                    ],
                  },
                ]);
              default:
                expect(req.url.queryParameters['branch_id'], '10');
                return reply([]);
            }
          });
          final w = Workspace(
            StockBook.demo(),
            showLogin: true,
            apiClient: client,
            saveProfile: (id, snapshot) async {
              expect(id, hasLength(64));
              snapshots.add(snapshot);
            },
            save: (snapshot) async {
              snapshots.add(snapshot);
            },
          );
          await t.pumpWidget(WarehouseApp(model: w));
          await t.pumpAndSettle();
          Finder key(String id) => find.byKey(ValueKey(id));
          Future<void> tap(Finder f) async {
            expect(f, findsWidgets);
            await t.ensureVisible(f.first);
            await t.pumpAndSettle();
            await t.tap(f.first);
            await t.pumpAndSettle();
          }

          Future<void> account({bool signedIn = false}) async {
            if (width < 930) await tap(find.byTooltip(mn ? 'Цэс' : 'Menu'));
            if (signedIn) expect(find.text('Тест ажилтан'), findsOneWidget);
            await tap(key('account-action'));
            expect(w.session, isNull);
            expect(w.showLogin, isTrue);
            expect(w.invoices.hasRemote, isFalse);
            for (final field in ['login-name', 'login-password']) {
              expect(t.widget<TextField>(key(field)).controller!.text, isEmpty);
            }
            expect(
              t.widget<TextField>(key('login-password')).obscureText,
              isTrue,
            );
          }

          if (mn) await tap(key('login-language'));
          expect(w.mn, mn);
          expect(
            t.widget<TextField>(key('login-password')).obscureText,
            isTrue,
          );
          await tap(key('login-submit'));
          expect(find.text(LoginFailure.missing.message(mn)), findsOneWidget);
          expect(requests, isEmpty);
          await t.enterText(key('login-name'), '  login-fixture ');
          await t.enterText(key('login-password'), 'incorrect');
          await tap(key('login-submit'));
          expect(
            find.text(LoginFailure.credentials.message(mn)),
            findsOneWidget,
          );
          expect(find.textContaining('Private response text'), findsNothing);
          expect(w.session, isNull);
          expect(requests, ['$api/admin-user/login']);

          await t.enterText(key('login-password'), 'accepted-fixture');
          await tap(key('login-submit'));
          expect(w.session?.displayName, 'Тест ажилтан');
          expect(w.session?.accountId, '17');
          expect(w.showLogin, isFalse);
          expect(key('login-password'), findsNothing);
          expect(requests.take(4), [
            '$api/admin-user/login',
            '$api/admin-user/login',
            '$api/admin-user/info',
            '$api/branch/ref',
          ]);
          expect(w.connected, isTrue);
          expect(w.onlineError, isEmpty);
          expect(w.book.products.single.name, 'Connected product');
          expect(key('open-demo'), findsNothing);
          expect(key('open-live'), findsNothing);
          expect(
            find.text(
              mn ? (width < 930 ? 'Тойм' : 'Ерөнхий тойм') : 'Overview',
            ),
            findsWidgets,
          );
          await tap(find.text(mn ? 'Орлого' : 'Receipts'));
          await tap(key('invoice-refresh'));
          expect(w.invoices.hasRemote, isTrue);
          expect(requests, contains('$api/branch/ref'));
          expect(requests, contains('$api/in-invoice/list'));
          expect(find.textContaining('mock-session-only'), findsNothing);
          w.commit();
          await w.pending;
          expect(snapshots, isNotEmpty);
          for (final private in [
            'login-fixture',
            'incorrect',
            'accepted-fixture',
            'mock-session-only',
            'test-private-role',
            'test-private-perm',
            'test-private-code',
            'Тест ажилтан',
            'Connected product',
          ]) {
            expect(snapshots.any((json) => json.contains(private)), isFalse);
          }
          final onlineRequests = requests.length;
          await account(signedIn: true);

          await tap(key('login-ai'));
          expect(w.session, isNull);
          expect(key('brand-discovery'), findsOneWidget);
          expect(key('paste-data'), findsNothing);
          expect(key('product-model-controls'), findsOneWidget);
          expect(key('brand-query'), findsOneWidget);
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
          await account();
          await tap(key('login-local'));
          expect(w.showLogin, isFalse);
          expect(w.session, isNull);
          await tap(find.text(mn ? 'Орлого' : 'Receipts'));
          expect(key('invoice-refresh'), findsNothing);
          expect(w.invoices.hasRemote, isFalse);
          expect(requests, hasLength(onlineRequests));
          expect(t.takeException(), isNull);
        },
      );
    }
  }
}
