import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

/// One branch on a server that several devices share.
class Server {
  final invoices = <String, Map<String, dynamic>>{};
  final requests = <String, Map<String, dynamic>>{};
  final requestAuthors = <String, String>{};
  final closed = <String, String>{};
  final orders = <Map<String, dynamic>>[];
  final deleted = <String>[];
  bool shared = true, dropOrderReply = false, shelfInUse = false;
  int photoReads = 0;

  http.Response reply(Object? data, [int code = 200]) => http.Response.bytes(
    utf8.encode(
      jsonEncode({'status': code == 200 ? 'success' : 'failed', 'data': data}),
    ),
    code,
  );

  Future<http.Response> call(http.Request r, String author) async {
    final path = r.url.path.replaceFirst('/admin/api/v1', '');
    final parts = path.split('/');
    Map<String, dynamic> body() => jsonDecode(utf8.decode(r.bodyBytes));
    http.Response close(Map<String, dynamic> entries, Set<String> allowed) {
      expectSync(r.method, 'POST');
      final id = parts[3], status = body()['status'];
      if (!allowed.contains(status)) return reply(null, 422);
      if (entries.remove(id) == null && closed[id] != status) {
        return reply(null, 409);
      }
      closed[id] = status;
      return reply(true);
    }

    if (path.startsWith('/warehouse/incoming') ||
        path.startsWith('/warehouse/product-requests')) {
      if (!shared) return reply(null, 404);
      expectSync(r.url.queryParameters['branch_id'], '12');
    }
    if (path == '/warehouse/incoming' && r.method == 'GET') {
      return reply({'items': invoices.values.toList()});
    }
    if (path == '/warehouse/incoming') {
      expectSync(r.method, 'POST');
      final data = body();
      final id = data['id'], old = invoices[id];
      data['number'] = data['number'].trim();
      data['supplier'] = data['supplier'].trim();
      if (data['number'].isEmpty || data['payload'] is! Map) {
        return reply(null, 422);
      }
      final duplicate = invoices.values.any(
        (e) =>
            e['id'] != id &&
            e['number'].toLowerCase() == data['number'].toLowerCase() &&
            e['supplier'].toLowerCase() == data['supplier'].toLowerCase(),
      );
      if (duplicate || closed.containsKey(id)) return reply(null, 409);
      // Go accepts an identical retry if the first create reply was lost.
      if (data['version'] == 0 && old != null) {
        if (old['version'] != 1 ||
            old['author'] != author ||
            !equals(old['payload']).matches(data['payload'], {})) {
          return reply(null, 409);
        }
        return reply({'id': id, 'version': 1});
      }
      if ((old?['version'] ?? 0) != data['version']) return reply(null, 409);
      final version = (data['version'] as int) + 1;
      invoices[id] = {
        ...data,
        'version': version,
        'author': author,
        'updated_at': '2026-12-28T01:00:00Z',
      };
      return reply({'id': id, 'version': version});
    }
    if (path.startsWith('/warehouse/incoming/')) {
      expectSync(path, '/warehouse/incoming/${parts[3]}/close');
      return close(invoices, {'received', 'cancelled'});
    }
    if (path == '/warehouse/product-requests' && r.method == 'GET') {
      return reply({
        'items': [
          for (final e in requests.values) {...e}..remove('photos'),
        ],
      });
    }
    if (path == '/warehouse/product-requests') {
      expectSync(r.method, 'POST');
      final data = body(), id = data['id'];
      if (requestAuthors.putIfAbsent(id, () => author) != author) {
        return reply(null, 409);
      }
      if (!closed.containsKey(id)) {
        requests.putIfAbsent(
          id,
          () => {
            ...data,
            'author': author,
            'created_at': '2026-12-28T01:00:00Z',
          },
        );
      }
      return reply({'id': id});
    }
    if (path.endsWith('/resolve')) {
      expectSync(path, '/warehouse/product-requests/${parts[3]}/resolve');
      return close(requests, {'registered', 'rejected'});
    }
    if (path.startsWith('/warehouse/product-requests/')) {
      expectSync(r.method, 'GET');
      photoReads++;
      if (!requests.containsKey(parts[3])) return reply(null, 409);
      return reply(requests[parts[3]]);
    }
    if (r.method == 'DELETE') {
      expectSync(path, '/warehouse/locations/${parts.last}');
      expectSync(r.url.queryParameters['branch_id'], '12');
      if (shelfInUse) return reply(null, 409);
      deleted.add(parts.last);
      return reply(true);
    }
    if (path == '/order/' && r.method == 'POST') {
      orders.add(body());
      if (dropOrderReply) {
        dropOrderReply = false;
        throw http.ClientException('connection closed');
      }
      return reply({'id': body()['requestId'], 'invoiceNumber': 'Z2026-9'});
    }
    expectSync(r.method, 'GET');
    return reply(switch (path) {
      '/branch/ref' => [
        {'id': 12, 'name': 'Oyudent'},
        {'id': 38, 'name': 'Centech'},
      ],
      '/company/ref' => [
        {'id': 'c-centech', 'name': 'Сэнтех ХХК'},
        {'id': 'c-other', 'name': 'Clinic'},
      ],
      '/product/list' => [
        {
          'id': 'p1',
          'name': 'Medical',
          'variants': [
            {'id': 'v1', 'refNumber': 'REF-1', 'barCode': '12451'},
          ],
        },
      ],
      '/order/get-available-stocks' => [
        {
          'stock_id': 's1',
          'variant_id': 'v1',
          'product_id': 'p1',
          'in_invoice_id': 'receipt-1',
          'quantity': 4,
          'gross_unit_price': 1500,
          'batch_number': 'B-1',
          'warehouse_id': 'w1',
          'branch_id': '12',
        },
      ],
      '/warehouse/locations' => {
        'warehouses': [
          {'id': 'w1', 'name': 'Site', 'layout_version': 0},
        ],
        'locations': [
          for (final (i, code) in ['O-1-1', 'EMPTY'].indexed)
            if (!deleted.contains('l$i'))
              {'id': 'l$i', 'warehouse_id': 'w1', 'code': code},
        ],
        'rows': [
          {
            'stock_id': 's1',
            'warehouse_id': 'w1',
            'location_id': 'l0',
            'qty': 4,
          },
        ],
      },
      _ => [],
    });
  }

  Workspace device(String account) =>
      Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) => call(r, account)),
      )..enter(
        account: LoginSession(
          token: 't',
          displayName: account,
          accountId: account,
        ),
      );
}

Future<void> settle(Workspace w) async {
  for (var i = 0; i < 200; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(w.onlineError, isEmpty);
}

Map<String, dynamic> invoice(
  String number, {
  String id = '1700000000',
  String supplier = 'Supplier',
}) => {
  'id': id,
  'branch': 'oyudent',
  'number': number,
  'supplier': supplier,
  'updated': '2026-12-28T00:00:00.000',
  'rows': [
    {'ref': 'REF-1', 'qty': 2},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse')
      ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
    await fonts.load();
  });

  test(
    'An invoice saved offline reaches the other device, closing it removes it',
    () async {
      final server = Server();
      final a = server.device('a'), b = server.device('b');
      await settle(a);
      await settle(b);
      a.arrivals.add(invoice('IN-1'));
      a.saveDraft('incoming:oyudent:1700000000', {'number': 'unfinished'});
      await a.syncInbox();
      final id = a.incomingPending.single['id'] as String;
      expect(id, hasLength(36), reason: 'old device IDs become server IDs');
      expect(a.drafts['incoming:oyudent:$id'], {'number': 'unfinished'});
      expect(server.invoices[id]!['payload'].keys, isNot(contains('branch')));
      await b.syncInbox();
      expect(b.inboxShared, isTrue);
      expect(b.incomingPending.single['number'], 'IN-1');
      expect(b.incomingPending.single['rows'].single['qty'], 2);

      b.closeArrival(b.incomingPending.single, 'received');
      expect(b.incomingPending, isEmpty);
      await b.syncInbox();
      expect(server.closed[id], 'received');
      expect(b.arrivals, isEmpty);
      await a.syncInbox();
      expect(a.arrivals, isEmpty);
    },
  );

  test(
    'A stale edit is kept as a draft, a duplicate stays on its device',
    () async {
      final server = Server();
      final a = server.device('a'), b = server.device('b');
      await settle(a);
      await settle(b);
      a.arrivals.add(invoice('IN-1'));
      await a.syncInbox();
      await b.syncInbox();
      a.incomingPending.single
        ..['supplier'] = 'From A'
        ..['invoiceDate'] = '2026-12-20'
        ..['changed'] = true;
      b.incomingPending.single
        ..['supplier'] = 'From B'
        ..['invoiceDate'] = '2026-12-21'
        ..['changed'] = true;
      await a.syncInbox();
      await b.syncInbox();
      final entry = b.incomingPending.single;
      expect(entry['supplier'], 'From A');
      expect(entry['invoiceDate'], '2026-12-20');
      expect(entry['issue'], 'stale');
      final draft = b.drafts['incoming:oyudent:${entry['id']}'];
      expect(draft['supplier'], 'From B');
      expect(draft['invoiceDate'], '2026-12-21');

      b.arrivals.add(invoice(' in-1 ', id: '1800000000', supplier: 'from a'));
      await b.syncInbox();
      expect(server.invoices, hasLength(1));
      expect(
        b.incomingPending.where((e) => e['issue'] == 'duplicate'),
        hasLength(1),
      );
    },
  );

  test(
    'Incoming retries preserve one version per invoice and supplier',
    () async {
      final server = Server();
      final a = server.device('a'), b = server.device('b');
      await settle(a);
      await settle(b);
      final id = newRecordId();
      Future<int> create(Workspace w, {int quantity = 1}) =>
          w.api!.saveIncoming(
            '12',
            id: id,
            number: 'IN-1',
            supplier: 'Clinic A',
            version: 0,
            payload: {
              'rows': [
                {'ref': 'REF-1', 'qty': quantity},
              ],
            },
          );
      final conflict = throwsA(
        isA<WarehouseApiException>().having((e) => e.statusCode, 'status', 409),
      );
      expect(await create(a), 1);
      expect(await create(a), 1);
      await expectLater(create(a, quantity: 2), conflict);
      await expectLater(create(b), conflict);
      expect(server.invoices, hasLength(1));
      b.arrivals.add(invoice('IN-1', supplier: 'Clinic B'));
      await b.syncInbox();
      expect(
        b.incomingPending.map((e) => e['supplier']),
        unorderedEquals(['Clinic A', 'Clinic B']),
      );
      await a.api!.closeIncoming('12', id, 'received');
      await a.api!.closeIncoming('12', id, 'received');
      await expectLater(a.api!.closeIncoming('12', id, 'cancelled'), conflict);
      await expectLater(create(a), conflict);
      expect(server.invoices.values.single['supplier'], 'Clinic B');
    },
  );

  test('A server without the inbox leaves everything on this device', () async {
    final server = Server()..shared = false;
    final a = server.device('a');
    await settle(a);
    a.arrivals.add(invoice('IN-1'));
    await a.syncInbox();
    expect(a.inboxShared, isFalse);
    expect(a.incomingPending.single['id'], '1700000000');
    a.closeArrival(a.incomingPending.single, 'received');
    expect(a.arrivals, isEmpty);
  });

  test(
    'Product requests carry photos once and disappear when registered',
    () async {
      final server = Server();
      final a = server.device('a'), b = server.device('b');
      await settle(a);
      await settle(b);
      a.requests.add(
        ProductRequest(
          id: newRecordId(),
          name: 'Unknown',
          note: 'Box',
          branch: Branch.oyudent,
          photos: const ['iVBORw0KGgo='],
          time: DateTime(2026, 12, 28),
        ),
      );
      await a.syncInbox();
      await b.syncInbox();
      await b.syncInbox();
      expect(b.pendingProducts.single.photos, ['iVBORw0KGgo=']);
      expect(server.photoReads, 1);
      final id = b.pendingProducts.single.id;
      b.closeRequest(b.pendingProducts.single, 'registered');
      await b.syncInbox();
      await b.api!.resolveProductRequest('12', id, 'registered');
      await expectLater(
        b.api!.resolveProductRequest('12', id, 'rejected'),
        throwsA(
          isA<WarehouseApiException>().having(
            (e) => e.statusCode,
            'status',
            409,
          ),
        ),
      );
      expect(server.closed.values, ['registered']);
      await a.syncInbox();
      expect(a.requests, isEmpty);
    },
  );

  testWidgets(
    'A retried transfer reuses its request and creates one pending order',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 970);
      addTearDown(t.view.reset);
      final server = Server()..dropOrderReply = true;
      final w = server.device('a');
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      openTransfer(
        t.element(find.byType(Scaffold).first),
        w,
        selected: w.items.single,
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-number')), findsNothing);
      final price = find.byWidgetPredicate(
        (e) => e is TextField && e.decoration?.labelText == 'Unit price',
      );
      await t.enterText(price, '2500');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('transfer-review')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('transfer-post')));
      await t.pumpAndSettle();
      expect(find.textContaining('unconfirmed'), findsWidgets);
      expect(find.text('Edit'), findsNothing);
      await t.tap(find.byKey(const ValueKey('transfer-post')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-post')), findsNothing);
      expect(server.orders, hasLength(2));
      expect(server.orders.first, server.orders.last);
      final order = server.orders.last;
      expect(order['companyId'], 'c-centech');
      expect(order['branchId'], '12');
      expect(order['total'], 2500);
      expect(order['items'].single, containsPair('inInvoiceId', 'receipt-1'));
      expect(order['items'].single, containsPair('quantity', 1));
      expect(w.items.single.qty, 4, reason: 'stock moves when it is shipped');
    },
  );

  testWidgets('Deleting a shelf on the shared map removes its server address', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1360, 970);
    addTearDown(t.view.reset);
    final server = Server()..shelfInUse = true;
    final w = server.device('a');
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    await t.tap(find.text('Warehouses'));
    await t.pumpAndSettle();
    Future<void> remove() async {
      if (find
          .byKey(const ValueKey('confirm-delete-shelf'))
          .evaluate()
          .isEmpty) {
        await t.tap(find.byKey(const ValueKey('delete-shelf')));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(const ValueKey('confirm-delete-shelf')));
      await t.pumpAndSettle();
    }

    await t.tap(find.byKey(const ValueKey('shelf-filter')));
    await t.pumpAndSettle();
    await t.tap(find.text('EMPTY').last);
    await t.pumpAndSettle();
    await remove();
    expect(w.shelves, contains('EMPTY'));
    server.shelfInUse = false;
    await remove();
    expect(server.deleted, ['l1']);
    expect(w.shelves, ['O-1-1']);
  });
}
