import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

LoginSession user(String id) =>
    LoginSession(token: 'auth-$id', displayName: 'Display $id', accountId: id);

http.Response success(Object value) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'success', 'data': value})),
  200,
);

http.Response fixture(http.Request req) {
  final id = req.url.queryParameters['branch_id'];
  final path = req.url.path.replaceFirst('/admin/api/v1', '');
  return success(switch (path) {
    '/branch/ref' => [
      {'id': 12, 'name': 'Oyudent'},
      {'id': 38, 'name': 'Centech'},
      {'id': 42, 'name': 'Other'},
    ],
    '/product/list' => [
      {
        'id': 702,
        'name': 'Medical $id',
        'variants': [
          {'id': 5002, 'refNumber': 'REF-$id', 'barCode': '1245$id'},
        ],
      },
    ],
    '/order/get-available-stocks' => [
      {
        'stock_id': 101,
        'variant_id': 5002,
        'product_id': 702,
        'quantity': 4,
        'batch_number': 'B-$id',
        'warehouse_id': 2,
        'branch_id': id,
      },
    ],
    '/warehouse/locations' => {
      'warehouses': [
        {'id': 2, 'name': 'Site $id', if (id == '38') 'layout_version': 0},
      ],
      'locations': [
        {'id': 31, 'warehouse_id': 2, 'code': 'O-1-1'},
      ],
      'rows': [
        {'stock_id': 101, 'warehouse_id': 2, 'location_id': 31, 'qty': 4},
      ],
    },
    _ => [],
  });
}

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

  testWidgets('Dashboard alert level stays on one site without stock writes', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1360, 970);
    addTearDown(t.view.reset);
    final sent = <http.Request>[];
    final w = Workspace(
      StockBook.empty(),
      apiClient: MockClient((r) async {
        sent.add(r);
        return fixture(r);
      }),
    );
    w.enter(account: user('alerts'));
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    expect(find.text('Review counts'), findsNothing);
    expect(find.text('Alert at ≤ 0'), findsOneWidget);
    expect(find.text('1 product in stock'), findsOneWidget);
    final loaded = sent.length;
    await t.tap(find.byKey(const ValueKey('dash-limit')));
    await t.pumpAndSettle();
    await t.tap(find.text('≤ 5 units'));
    await t.pumpAndSettle();
    expect(find.text('Alert at ≤ 5'), findsOneWidget);
    expect(find.text('Medical 12'), findsOneWidget);
    expect(w.items.single.minimum, 0);
    expect(sent, hasLength(loaded));
    await t.tap(find.text('Low stock'));
    await t.pumpAndSettle();
    expect(find.textContaining('1 matching product'), findsOneWidget);
    await t.tap(find.text('Overview').first);
    await t.pumpAndSettle();
    w.chooseBranch(Branch.centech);
    await t.pumpAndSettle();
    expect(find.text('Alert at ≤ 0'), findsOneWidget);
    w.chooseBranch(Branch.oyudent);
    await t.pumpAndSettle();
    expect(find.text('Alert at ≤ 5'), findsOneWidget);
    expect(sent.map((r) => r.method), everyElement('GET'));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Stock errors, partial balances and a successful overview refresh',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 970);
      addTearDown(t.view.reset);
      var mode = 0;
      final w = Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) async {
          if (r.url.path.endsWith('/order/get-available-stocks')) {
            if (mode == 0) return http.Response('', 503);
            if (mode == 1) {
              return success([
                {'quantity': 1.25, 'branch_id': 12},
              ]);
            }
          }
          return fixture(r);
        }),
      );
      w.enter(
        account: const LoginSession(
          token: 'admin',
          displayName: 'Test',
          accountId: 'review',
          access: {'roleCode': 'SUPER_ADMIN'},
        ),
      );
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      expect(find.text('Review counts'), findsOneWidget);
      expect(w.lastStockRefresh, isNull);
      expect(find.byKey(const ValueKey('dash-empty')), findsNothing);
      await t.tap(find.text('Inventory').first);
      await t.pumpAndSettle();
      expect(find.text('No matching products'), findsNothing);
      mode = 1;
      await t.tap(find.text('Reload stock'));
      await t.pumpAndSettle();
      await t.tap(find.text('Overview').first);
      await t.pumpAndSettle();
      expect(find.textContaining('Partial stock totals'), findsOneWidget);
      mode = 2;
      await t.tap(find.byKey(const ValueKey('dash-refresh')));
      await t.pumpAndSettle();
      expect(find.textContaining('Partial stock totals'), findsNothing);
      expect(w.lastStockRefresh, isNotNull);
      expect(w.items.single.qty, 4);
      for (final width in [320.0, 415.0, 930.0, 1280.0]) {
        t.view.physicalSize = Size(width, 800);
        w.mn = !w.mn;
        w.changedView();
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Same Flutter home after login, AI, branch changes and sign out. No stock writes.',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 970);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final sent = <http.Request>[];
      final w = Workspace(
        StockBook.demo(),
        apiClient: MockClient((r) async {
          sent.add(r);
          return fixture(r);
        }),
      );
      final before = w.items.length;
      w.enter(account: user('one'));
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      expect(w.onlineError, isEmpty);
      expect(w.items.single.name, 'Medical 12');
      expect(w.items.single.qty, 4);
      expect(w.lastStockRefresh, isNotNull);
      int directoryReads() =>
          sent.where((r) => r.url.path.endsWith('/branch/ref')).length;
      expect(directoryReads(), 1);
      await w.refreshInvoices();
      await t.pumpAndSettle();
      expect(directoryReads(), 2);
      expect(w.items.single.shelf, 'O-1-1');
      expect(w.branchIds.values, unorderedEquals(['12', '38']));
      expect(find.byTooltip('Reset demo'), findsNothing);
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await tap(find.text('Add with AI'));
      expect(find.byKey(const ValueKey('brand-discovery')), findsOneWidget);
      expect(find.byKey(const ValueKey('paste-data')), findsNothing);
      expect(w.connected, isTrue);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(w.invoices.hasRemote, isTrue);
      await tap(find.text('Warehouses'));
      expect(find.text('Site 12'), findsWidgets);
      expect(find.text('Shelf codes · Server'), findsOneWidget);
      expect(find.text('3D map · This device'), findsOneWidget);
      await tap(find.byTooltip('Switch branch'));
      await tap(find.text('Centech').last);
      expect(w.items.single.name, 'Medical 38');
      expect(find.text('Site 38'), findsWidgets);
      expect(find.text('Shelf codes · Server'), findsOneWidget);
      expect(find.text('3D map · Server'), findsOneWidget);
      expect(find.text('3D map · This device'), findsNothing);
      await tap(find.text('All products'));
      expect(find.text('Medical 38'), findsWidgets);
      await tap(find.text('Transfers'));
      expect(find.text('New transfer'), findsOneWidget);
      await tap(find.text('Receipts'));
      expect(find.text('New receipt'), findsWidgets);
      await tap(find.byKey(const ValueKey('account-action')));
      expect(w.session, isNull);
      expect(w.items, hasLength(before));
      expect(sent.map((r) => r.method), everyElement('GET'));
      expect(
        sent.map((r) => r.headers['Authorization']),
        everyElement('Bearer auth-one'),
      );
    },
  );

  for (final shared in [false, true]) {
    testWidgets('Adding a shelf on a branch with shared map = $shared', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 970);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final writes = <http.Request>[];
      final w = Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) async {
          if (r.method != 'GET') {
            writes.add(r);
            return success(r.method == 'PUT' ? {'version': 1} : true);
          }
          final response = fixture(r);
          if (!r.url.path.endsWith('/warehouse/locations')) return response;
          final data = jsonDecode(response.body)['data'];
          final site = data['warehouses'].single;
          if (writes.isNotEmpty) {
            data['locations'].add({
              'id': 32,
              'warehouse_id': 2,
              'code': 'BLUE',
            });
          }
          if (shared) {
            site['layout_version'] = writes.length == 2 ? 1 : 0;
            if (writes.length == 2) {
              site['layout'] = jsonDecode(writes.last.body)['layout'];
            }
          }
          return success(data);
        }),
      );
      w.enter(account: user('shelf'));
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      await t.tap(find.text('Warehouses'));
      await t.pumpAndSettle();
      await t.tap(find.text('Add shelf'));
      await t.pumpAndSettle();
      // Submit immediately, before another frame paints the new preview.
      await t.enterText(find.byKey(const ValueKey('location-name')), 'BLUE');
      await t.tap(find.byKey(const ValueKey('location-save')));
      await t.pumpAndSettle();
      expect(writes.map((r) => r.method), ['POST', if (shared) 'PUT']);
      expect(
        writes.map((r) => r.url.queryParameters['branch_id']),
        everyElement('12'),
      );
      expect(writes.first.url.path, endsWith('/warehouse/locations'));
      expect(jsonDecode(writes.first.body), {
        'kind': 'save',
        'warehouse_id': '2',
        'code': 'BLUE',
      });
      if (shared) {
        expect(writes.last.url.path, endsWith('/warehouse/2/layout'));
        final body = jsonDecode(writes.last.body);
        expect(body['version'], 0);
        expect(body['layout']['shelf_ids'], {'O-1-1': '31', 'BLUE': '32'});
      }
      expect(w.shelves, contains('BLUE'));
      expect(w.items.single.qty, 4);
      expect(w.items.single.shelf, 'O-1-1');
    });
  }

  testWidgets('A warehouse directory alone does not imply shelf sync', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1360, 970);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var unavailable = true;
    final site = {'id': 2, 'name': 'Site 12'};
    final w = Workspace(
      StockBook.empty(),
      apiClient: MockClient((r) async {
        expectSync(r.method, 'GET');
        if (r.url.path.endsWith('/warehouse/locations')) {
          if (unavailable) return http.Response('', 503);
          return success({
            'warehouses': [site],
            'locations': [],
            'rows': [],
          });
        }
        if (r.url.path.endsWith('/warehouse/ref/list')) return success([site]);
        return fixture(r);
      }),
    );
    w.enter(account: user('reader'));
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    await t.tap(find.text('Warehouses'));
    await t.pumpAndSettle();
    expect(find.text('Site 12'), findsWidgets);
    expect(find.text('Shelf data unavailable'), findsOneWidget);
    expect(find.text('Shelf codes · Server'), findsNothing);
    expect(find.text('No shelves yet'), findsNothing);
    expect(
      t.widget<TextButton>(find.byKey(const ValueKey('edit-layout'))).onPressed,
      isNull,
    );
    unavailable = false;
    await t.tap(find.text('Reload shelves'));
    await t.pumpAndSettle();
    expect(find.text('No shelves yet'), findsOneWidget);
    expect(find.text('Shelf codes · Server'), findsOneWidget);
    expect(find.text('3D map · This device'), findsOneWidget);
  });

  test(
    'A local drawing survives refresh until the site supports shared edits',
    () async {
      Map<String, dynamic> drawing(int width) => {
        'rows': 3,
        'columns': 4,
        'bayWidth': width,
        'walls': [],
        'racks': {
          'O-1-1': [0, 0, 1],
        },
      };
      var share = false;
      final w = Workspace(
        StockBook.empty(),
        readProfile: (_) async => jsonEncode({
          'branch': 'oyudent',
          'plans': {'12:Site 12': drawing(320)},
        }),
        apiClient: MockClient((r) async {
          expectSync(r.method, 'GET');
          final response = fixture(r);
          if (!r.url.path.endsWith('/warehouse/locations')) return response;
          final data = jsonDecode(response.body)['data'];
          final site = data['warehouses'].single;
          site['layout'] = drawing(260);
          if (share) site['layout_version'] = 0;
          return success(data);
        }),
      );
      w.enter(account: user('map'));
      while (w.onlineBusy || w.invoicesBusy) {
        await Future<void>.delayed(Duration.zero);
      }
      double width() =>
          w.locations.layout(w.branch, w.book, 'Site 12').bayWidth;
      expect(width(), 320);
      await w.refreshOnline();
      expect(width(), 320);
      share = true;
      await w.refreshOnline();
      expect(width(), 260);
    },
  );

  testWidgets(
    'Unavailable branch data never falls back to demo, retry stays in the same session',
    (t) async {
      var denied = true;
      final w = Workspace(
        StockBook.demo(),
        apiClient: MockClient(
          (r) async =>
              denied ? http.Response('untrusted error', 403) : fixture(r),
        ),
      );
      w.enter(account: user('A'));
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      expect(w.book.products, isEmpty);
      expect(w.items, isEmpty);
      expect(w.invoices.incoming(w.branch), isEmpty);
      expect(find.textContaining('untrusted error'), findsNothing);
      denied = false;
      await t.tap(find.byKey(const ValueKey('retry-warehouse')));
      await t.pumpAndSettle();
      expect(w.items.single.name, 'Medical 12');
      expect(w.invoices.hasRemote, isTrue);
    },
  );

  test('Per-account local notes survive login without copying stock, session or demo data', () async {
    final private = <String, String>{};
    final offline = <String>[];
    final w = Workspace(
      StockBook.demo(),
      apiClient: MockClient((r) async => fixture(r)),
      readProfile: (key) async => private[key],
      saveProfile: (key, body) async {
        private[key] = body;
      },
      save: (value) async => offline.add(value),
    );
    w.saveDraft('demo', {'name': 'sample'});
    w.commit();
    Future<void> login(String name) async {
      w.enter(account: user(name));
      while (w.onlineBusy || w.invoicesBusy) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(w.onlineError, isEmpty);
    }

    await login('alpha');
    expect(w.drafts, isEmpty);
    w.saveDraft('receipt:oyudent', {'number': 'private-invoice'});
    w.languageTerms.add({'term': 'fixed-term'});
    await w.flushDrafts();
    expect(private.values.single, isNot(contains('Medical 12')));
    expect(private.values.single, isNot(contains('auth-alpha')));
    expect(private.values.single, isNot(contains('Display alpha')));
    w.signOut();
    expect(w.drafts.keys, ['demo']);
    expect(w.languageTerms, isEmpty);
    expect(offline.last, isNot(contains('private-invoice')));
    await login('beta');
    expect(w.drafts, isEmpty);
    expect(w.languageTerms, isEmpty);
    w.signOut();
    await login('alpha');
    expect(w.drafts['receipt:oyudent']['number'], 'private-invoice');
    expect(w.languageTerms.single['term'], 'fixed-term');
  });
  testWidgets(
    'New receipt loads zero-stock variants on product selection without submitting',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1320, 940);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final reads = <Uri>[];
      final w = Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) async {
          expectSync(r.method, 'GET');
          final u = r.url;
          if (u.path.endsWith('/branch/ref') ||
              u.path.endsWith('/warehouse/locations')) {
            return fixture(r);
          }
          if (u.path.endsWith('/product/list')) {
            return success([
              {'id': 72, 'name': 'Empty tray'},
            ]);
          }
          if (u.path.endsWith('/product/variant/list') &&
              u.queryParameters.containsKey('product_id')) {
            reads.add(u);
            return success([
              {'id': 123, 'product_id': 72, 'refNumber': 'TRAY-RED'},
            ]);
          }
          return success([]);
        }),
      );
      w.enter(account: user('receipt'));
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      Finder key(String id) => find.byKey(ValueKey(id));
      expect(w.onlineError, isEmpty);
      expect(w.book.products.single.id, '72');
      await tap(find.text('Receipts').first);
      await tap(find.text('New receipt'));
      await tap(key('match-parent-0'));
      expect(reads, isEmpty);
      await tap(key('option-parent-72'));
      expect(reads.single.queryParameters['branch_id'], '12');
      expect(reads.single.queryParameters['product_id'], '72');
      await tap(key('match-0'));
      await tap(key('option-variant-TRAY-RED'));
      expect(w.book.variants.single.ref, 'TRAY-RED');
      expect(w.items, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  test(
    'Delayed branch response cannot replace demo data after sign-out',
    () async {
      final wait = Completer<http.Response>();
      final w = Workspace(
        StockBook.demo(),
        apiClient: MockClient((_) => wait.future),
      );
      final first = w.items.first.name;
      w.enter(account: user('A'));
      expect(w.items, isEmpty);
      w.signOut();
      wait.complete(
        success([
          {'id': 22, 'name': 'Centech'},
        ]),
      );
      await Future<void>.delayed(Duration.zero);
      expect(w.items.first.name, first);
      expect(w.remote, isNull);
      expect(w.branchIds, isEmpty);
      expect(w.connected, isFalse);
    },
  );
  testWidgets(
    'Duplicate company rows ask once, exact branch keys go to the stock and catalog endpoints',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 860);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final calls = <Uri>[];
      final data = <String, String>{};
      const second = '42e02307-464d-4af7-9ece-4e7aad6de3cc';
      const other = '0012';
      final w = Workspace(
        StockBook.demo(),
        apiClient: MockClient((r) async {
          calls.add(r.url);
          if (r.url.path.endsWith('/branch/ref')) {
            return success([
              {'id': other, 'name': 'Oyudent'},
              {'branch_id': other, 'name': 'Oyudent'},
              {'id': second, 'name': 'Oyudent'},
              {'id': 'B-1', 'name': 'Centech'},
            ]);
          }
          return fixture(r);
        }),
        readProfile: (id) async => data[id],
        saveProfile: (id, v) async {
          data[id] = v;
        },
      );
      w.enter(account: user('demo-user'));
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      expect(w.needsBranch, isTrue);
      expect(calls, hasLength(1));
      expect(find.byKey(const ValueKey('choose-branch-0012')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('choose-branch-$second')));
      await t.pumpAndSettle();
      expect(w.branchId, second);
      expect(w.items.single.lot, 'B-$second');
      expect(w.onlineError, isEmpty);
      w.saveDraft('receipt:oyudent', {'number': 'second-draft'});
      Future<void> choose(String id) async {
        await t.tap(find.byTooltip('Switch branch'));
        await t.pumpAndSettle();
        await t.tap(find.byKey(ValueKey('switch-branch-$id')));
        await t.pumpAndSettle();
        expect(w.branchId, id);
        expect(w.items.single.lot, 'B-$id');
      }

      await choose(other);
      expect(w.drafts, isEmpty);
      w.saveDraft('receipt:oyudent', {'number': 'other-draft'});
      await choose('B-1');
      expect(w.drafts, isEmpty);
      await choose(second);
      expect(w.drafts['receipt:oyudent']['number'], 'second-draft');
      for (final endpoint in ['/product/list', '/order/get-available-stocks']) {
        expect(
          calls
              .where((u) => u.path.endsWith(endpoint))
              .map((u) => u.queryParameters['branch_id']),
          [second, other, 'B-1', second],
        );
      }
      await w.pending;
      w.signOut();
      await t.pumpAndSettle();
      w.enter(account: user('demo-user'));
      await t.pumpAndSettle();
      expect(w.branchId, second);
      expect(w.drafts['receipt:oyudent']['number'], 'second-draft');
      await choose(other);
      expect(w.drafts['receipt:oyudent']['number'], 'other-draft');
    },
  );

  test(
    'Slow Oyudent stock cannot replace Centech after switching branches',
    () async {
      final waiting = Completer<void>();
      final pause = Completer<void>();
      final w = Workspace(
        StockBook.demo(),
        apiClient: MockClient((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith('/order/get-available-stocks') &&
              request.url.queryParameters['branch_id'] == '12') {
            waiting.complete();
            await pause.future;
          }
          return fixture(request);
        }),
      );
      w.enter(account: user('branch-change'));
      await waiting.future.timeout(const Duration(seconds: 3));
      expect(w.branchId, '12');
      expect(w.onlineBusy, isTrue);
      w.chooseBranch(Branch.centech, id: '38');
      while (w.onlineBusy || w.invoicesBusy) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(w.branchId, '38');
      expect(w.items.single.lot, 'B-38');
      pause.complete();
      await Future<void>.delayed(Duration.zero);
      expect(w.onlineBusy, isFalse);
      expect(w.onlineError, isEmpty);
      expect(w.branchId, '38');
      expect(w.items.single.name, 'Medical 38');
      expect(w.items.single.lot, 'B-38');
    },
  );
}
