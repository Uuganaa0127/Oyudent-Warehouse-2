import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

const _approve = {'roleCode': 'SUPER_ADMIN'};
const _review = {
  'perms': ['GET_API_V1_WAREHOUSE_COUNTS_REVIEW'],
};

class _Fixture {
  final requests = <http.Request>[];
  Iterable<http.Request> get posts => requests.where((r) => r.method == 'POST');
  bool failSubmit = false;
  bool stripProposal = false;
  bool swapCounts = false;
  bool unassigned = false;
  bool withDetails = false;
  bool twoProducts = false;
  String status = 'pending';
  String? detailStatus;
  String lot = 'LOT-ORIGINAL';
  int count = 1;
  late Workspace w;
  Future<void> start({Map<String, dynamic> access = const {}}) async {
    List<WarehouseApiRow>? submitted;
    final client = MockClient((r) async {
      requests.add(r);
      expectSync(r.headers['Authorization'], 'Bearer fixture');
      final path = r.url.path.replaceFirst(
        Uri.parse(InvoiceBook.defaultBaseUrl).path,
        '',
      );
      final query = r.url.queryParameters;
      if (path.startsWith('/warehouse/counts')) {
        expectSync(query['branch_id'], '29');
        if (query.containsKey('id')) expectSync(query['id'], '33');
      }
      if (r.method == 'POST') {
        if (failSubmit) return http.Response('', 503);
        if (path == '/warehouse/counts') {
          final received = (jsonDecode(utf8.decode(r.bodyBytes)) as List)
              .cast<WarehouseApiRow>();
          if (stripProposal) {
            received.single['placements'].single.remove('note');
          }
          if (swapCounts) {
            final shelves = received.single['placements'] as List;
            final first = shelves.first['counted'];
            shelves.first['counted'] = shelves.last['counted'];
            shelves.last['counted'] = first;
          }
          submitted = received;
        }
      }
      final result = switch (path) {
        '/branch/ref' => [
          {'id': 29, 'name': 'Oyudent'},
        ],
        '/product/list' => [
          {'id': 'p', 'name': 'Test item'},
          if (twoProducts) {'id': 'p2', 'name': 'Second item'},
        ],
        '/product/variant/list' => [
          {'id': 'v', 'product_id': 'p', 'ref': 'shared', 'barCode': 'B1'},
          {'id': 'x', 'product_id': 'p', 'ref': 'shared', 'barCode': 'B2'},
          {'id': 'z', 'product_id': 'p'},
          if (twoProducts) {'id': 'v2', 'product_id': 'p2', 'ref': 'SECOND'},
        ],
        '/order/get-available-stocks' => [
          {
            'stock_id': 's',
            'product_id': 'p',
            'variant_id': 'v',
            'quantity': 7,
            'warehouse_id': 'w',
            'expiration_date': '2028-01-01',
            if (withDetails) ...{
              'batch_number': lot,
              'net_unit_price': '1450.5',
              'unit_cost': 600,
            },
          },
          if (twoProducts)
            {
              'stock_id': 's2',
              'product_id': 'p2',
              'variant_id': 'v2',
              'quantity': 11,
              'warehouse_id': 'w',
              'batch_number': 'LOT-SECOND',
              'expiration_date': '2029-02-01',
              'net_unit_price': 800,
            },
        ],
        '/warehouse/locations' => {
          'warehouses': [
            {'id': 'w'},
            {'id': 'other'},
          ],
          'locations': [
            for (final n in [1, 2, 3])
              {'id': 'l$n', 'warehouse_id': 'w', 'code': 'O-1-$n'},
            {'id': 'l9', 'warehouse_id': 'other', 'code': 'OTHER-9'},
          ],
          'rows': [
            for (final n in unassigned ? <int>[] : [1, 2])
              {
                'stock_id': 's',
                'location_id': 'l$n',
                'warehouse_id': 'w',
                'qty': n + 2,
              },
          ],
        },
        '/warehouse/counts/decision' => true,
        '/warehouse/counts' || '/warehouse/counts/review' =>
          r.method == 'POST'
              ? {'id': 33}
              : query.containsKey('id')
              ? [
                  if (submitted case final rows?)
                    for (final row in rows)
                      {
                        ...row,
                        'report_id': 33,
                        'branch_id': '29',
                        'status': detailStatus ?? status,
                        'product': row['stock_id'] == 's'
                            ? 'Test item'
                            : 'Second item',
                      }
                  else
                    {
                      'report_id': 33,
                      'product': 'Reviewed line',
                      'expected': 7,
                      'placements': [
                        {'location_id': 'l1', 'expected': 3, 'counted': 4},
                        {'location_id': 'l2', 'expected': 4, 'counted': 5},
                      ],
                      'counted': 9,
                      'delta': 2,
                    },
                ]
              : [
                  {
                    'id': 33,
                    'n': submitted?.length ?? count,
                    'status': status,
                    'author': 'Counter',
                    'branch_id': '29',
                  },
                ],
        _ => [],
      };
      return http.Response.bytes(
        utf8.encode(jsonEncode({'status': 'success', 'data': result})),
        200,
      );
    });
    addTearDown(client.close);
    final api = WarehouseApi('fixture', client: client);
    final stock = await ConnectedWarehouse(api).load(Branch.oyudent, '29');
    w = Workspace(stock.book, apiClient: client)
      ..session = LoginSession(
        token: 'fixture',
        displayName: 'Fixture',
        accountId: 'user',
        access: access,
      )
      ..branchIds = {Branch.oyudent: '29'}
      ..api = api
      ..remote = stock
      ..refs = stock.refs
      ..locations = stock.locations;
  }

  void stage(Item i) {
    w.counts.stage(
      w,
      CountEntry(
        id: 'line-${i.id}',
        itemId: i.id,
        variantId: i.spec.id,
        name: i.name,
        ref: i.ref,
        shelf: i.shelf,
        lot: i.lot,
        expiry: i.expiry,
        price: i.price,
        minimum: i.minimum,
        previousMinimum: i.minimum,
        before: i.qty,
        movements: 0,
        quantity: i.qty + 1,
        note: '',
        time: DateTime.utc(2026, 12, 23),
      ),
    );
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: StockCountPage(w: w)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Finder _key(String id) => find.byKey(ValueKey(id));
Future<void> _tap(WidgetTester tester, String id) async {
  final target = _key(id);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Received LOT, calendar and VAT amounts restore and stay tied to the original stock ID',
    (tester) async {
      final f = _Fixture()
        ..stripProposal = true
        ..unassigned = true
        ..withDetails = true;
      await f.start();
      final w = f.w, item = w.items.single;
      await f.show(tester);
      await _tap(tester, 'count-item-${item.id}');
      String text(String key) =>
          tester.widget<TextField>(_key(key)).controller!.text;
      Future<void> enter(String key, String value) async {
        await tester.ensureVisible(_key(key));
        await tester.enterText(_key(key), value);
        await tester.pumpAndSettle();
      }

      expect(
        tester.widget<TextField>(_key('count-lot')).decoration!.labelText,
        'Lot number',
      );
      expect(
        find.textContaining('After approval in Warehouse'),
        findsOneWidget,
      );
      expect(text('count-lot'), 'LOT-ORIGINAL');
      expect(text('count-expiry'), '2028-01-01');
      expect(text('count-sale-net'), '1450.5');
      expect(text('count-sale-gross'), '1595.55');
      await enter('count-sale-net', '2000');
      expect(text('count-sale-gross'), '2200');
      await enter('count-sale-gross', '3300');
      expect(text('count-sale-net'), '3000');
      await enter('count-lot', 'LOT-PHYSICAL');
      await enter('amount', '6');
      await enter('count-expiry', '2028-02-31');
      await _tap(tester, 'confirm-operation');
      expect(w.counts.draft(w.branch), isEmpty);
      await enter('count-expiry', '2028-02-10');
      final dateButton = find.byTooltip('Choose expiry date');
      await tester.ensureVisible(dateButton);
      await tester.tap(dateButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(CalendarDatePicker),
          matching: find.text('29'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(text('count-expiry'), '2028-02-29');
      await _tap(tester, 'confirm-operation');
      expect(f.posts, isEmpty);
      w.counts = CountBatches.fromJson(
        jsonDecode(jsonEncode(w.counts.toJson())),
      );
      final entry = w.counts.draft(w.branch).single;
      expect(entry.itemId, item.id);
      expect(entry.lot, 'LOT-ORIGINAL');
      expect(entry.price, item.price);
      expect(entry.netPrice, 3000);
      expect(entry.reportExpiry, '2028-02-29');
      expect(entry.reportLot, 'LOT-PHYSICAL');
      await _tap(tester, 'edit-count-${entry.id}');
      expect(text('count-sale-net'), '3000');
      expect(text('count-lot'), 'LOT-PHYSICAL');
      expect(text('count-expiry'), '2028-02-29');
      await _tap(tester, 'confirm-operation');
      await _tap(tester, 'finish-count');
      await _tap(tester, 'submit-count');
      final request = f.posts.single;
      expect(request.url.path, endsWith('/warehouse/counts'));
      final posted = jsonDecode(utf8.decode(request.bodyBytes)).single;
      expect(posted['stock_id'], 's');
      expect(posted['counted'], 6);
      expect(posted['expiration_date'], '2028-02-29');
      expect(posted, isNot(contains('batch_number')));
      expect(posted, isNot(contains('net_unit_price')));
      expect(posted, isNot(contains('barCode')));
      expect(posted['placements'].single['note'], contains('LOT-PHYSICAL'));
      expect(posted['placements'].single['note'], contains('3000 MNT'));
      final note = posted['placements'].single['note'] as String;
      expect(note, startsWith('W2-LOT/1 '));
      final change = jsonDecode(
        note.split('\n').first.substring('W2-LOT/1 '.length),
      );
      expect(change['stock'], 's');
      expect(change['branch'], '29');
      expect(change['before'], ['LOT-ORIGINAL', '2028-01-01', 1450.5, null]);
      expect(change['after'], ['LOT-PHYSICAL', '2028-02-29', 3000, 3300]);
      // This fixture deliberately returns a report without the proposal.
      expect(find.textContaining('Do not resubmit'), findsOneWidget);
      expect(_key('warehouse-success'), findsNothing);
      expect(item.lot, 'LOT-ORIGINAL');
      expect(item.expiry, DateTime(2028, 1, 1));
      expect(w.remote!.netSalePrice(item.spec, item), 1450.5);
      expect(item.qty, 7);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'One blank stock shares a generated barcode across shelves and reserves it',
    (tester) async {
      final f = _Fixture()
        ..withDetails = true
        ..lot = '';
      await f.start();
      final w = f.w;
      const code = 'LOT-29-s';
      await f.show(tester);
      for (final item in w.items) {
        await _tap(tester, 'count-item-${item.id}');
        expect(
          find.textContaining('Automatic lot number · $code'),
          findsOneWidget,
        );
        await tester.enterText(_key('amount'), item.qty.toString());
        await tester.pumpAndSettle();
        await _tap(tester, 'confirm-operation');
        w.counts = CountBatches.fromJson(
          jsonDecode(jsonEncode(w.counts.toJson())),
        );
        expect(w.counts.reservedLots, contains(code));
        expect(w.counts.defaultLot(w, null), isNot(code));
      }
      expect(w.counts.draft(w.branch).map((e) => e.reportLot), [code, code]);
      final posted = w.counts.serverRows(w).single;
      expect(posted['stock_id'], 's');
      expect(posted['counted'], 7);
      expect(
        (posted['placements'] as List).where(
          (p) => p['note'].startsWith('W2-LOT/1 '),
        ),
        hasLength(1),
      );
      expect(f.posts, isEmpty);
    },
  );
  testWidgets('A split lot needs matching sale prices on all shelves', (
    tester,
  ) async {
    final f = _Fixture()..withDetails = true;
    await f.start();
    final w = f.w, first = w.items.first;
    await f.show(tester);
    await _tap(tester, 'count-item-${first.id}');
    await tester.enterText(_key('count-sale-net'), '3000');
    await tester.enterText(_key('amount'), '3');
    await tester.pumpAndSettle();
    await _tap(tester, 'confirm-operation');
    f.stage(w.items.last);
    expect(() => w.counts.serverRows(w), throwsStateError);
    expect(f.posts, isEmpty);
  });
  testWidgets('A split lot needs matching observed dates on all shelves', (
    tester,
  ) async {
    final f = _Fixture()..withDetails = true;
    await f.start();
    final w = f.w, first = w.items.first;
    await f.show(tester);
    await _tap(tester, 'count-item-${first.id}');
    await tester.enterText(_key('count-expiry'), '2028-02-29');
    await tester.enterText(_key('amount'), '3');
    await tester.pumpAndSettle();
    await _tap(tester, 'confirm-operation');
    f.stage(w.items.last);
    expect(() => w.counts.serverRows(w), throwsStateError);
    expect(f.posts, isEmpty);
  });
  testWidgets(
    'Editing a split shelf counts existing allocations and defers the new shelf until approval',
    (tester) async {
      final f = _Fixture();
      await f.start();
      final w = f.w, item = f.w.items.first;
      await f.show(tester);
      await _tap(tester, 'count-item-${item.id}');
      await _tap(tester, 'count-shelf');
      expect(_key('option-count-shelf-OTHER-9'), findsNothing);
      await _tap(tester, 'option-count-shelf-O-1-2');
      await tester.enterText(_key('amount'), '3');
      await tester.pumpAndSettle();
      await _tap(tester, 'confirm-operation');
      expect(find.textContaining('already on that shelf'), findsOneWidget);
      expect(w.counts.draft(w.branch), isEmpty);
      await _tap(tester, 'count-shelf');
      await _tap(tester, 'option-count-shelf-O-1-3');
      await _tap(tester, 'confirm-operation');
      expect(f.posts, isEmpty);
      expect(w.counts.draft(w.branch).single.destinationLocationId, 'l3');
      f.stage(w.items.last);
      await _tap(tester, 'finish-count');
      await _tap(tester, 'submit-count');
      final posted = jsonDecode(f.posts.single.body).single;
      expect(posted['expected'], 7);
      expect(posted['counted'], 8);
      expect(
        posted['placements'],
        unorderedEquals([
          {'location_id': 'l1', 'expected': 3, 'counted': 3},
          {'location_id': 'l2', 'expected': 4, 'counted': 5},
        ]),
      );
      final note = posted['note'] as String;
      expect(find.text('Count #33 sent for approval.'), findsOneWidget);
      expect(note, startsWith('W2-SHELF/1 '));
      expect(jsonDecode(note.split(' ').skip(1).join(' '))['moves'], [
        {'from': 'l1', 'to': 'l3', 'shelf': 'O-1-3', 'quantity': 3},
      ]);
      expect(item.shelf, 'O-1-1');
      expect(w.items.map((i) => i.qty), [3, 4]);
    },
  );
  testWidgets(
    'Unassigned stock retains a null source location in the count report',
    (tester) async {
      final f = _Fixture()..unassigned = true;
      await f.start();
      final w = f.w, item = f.w.items.single;
      expect(item.shelf, isEmpty);
      await f.show(tester);
      await _tap(tester, 'count-item-${item.id}');
      await _tap(tester, 'count-shelf');
      await _tap(tester, 'option-count-shelf-O-1-3');
      await tester.enterText(_key('amount'), '7');
      await tester.pumpAndSettle();
      await _tap(tester, 'confirm-operation');
      w.counts = CountBatches.fromJson(w.counts.toJson());
      expect(w.counts.serverRows(w).single['placements'], [
        {'location_id': null, 'expected': 7, 'counted': 7},
      ]);
      expect(w.counts.serverRows(w).single['note'], contains('"to":"l3"'));
      expect(item.shelf, isEmpty);
      expect(f.posts, isEmpty);
    },
  );
  testWidgets('a partial lot shows the missing address without posting', (
    tester,
  ) async {
    final f = _Fixture();
    await f.start();
    f.stage(f.w.items.first);
    await f.show(tester);
    await _tap(tester, 'finish-count');
    await _tap(tester, 'submit-count');
    expect(
      find.textContaining('1/2) · ${f.w.items.last.shelf}'),
      findsOneWidget,
    );
    expect(f.posts, isEmpty);
  });

  testWidgets(
    'registering missing products uses the catalog form and keeps the count draft',
    (tester) async {
      final f = _Fixture();
      await f.start();
      f.w.items.forEach(f.stage);
      await f.show(tester);
      await _tap(tester, 'count-register-product');
      expect(_key('save-product'), findsOneWidget);
      expect(f.w.counts.draft(f.w.branch), hasLength(2));
      expect(f.posts, isEmpty);
    },
  );

  test('ambiguous and blank references resolve uniquely without changing server variant IDs', () async {
    final f = _Fixture();
    await f.start();
    expect(f.w.book.variants.map((v) => v.ref), ['B1', 'B2', 'z']);
    expect(f.w.book.variants.map(f.w.remote!.variantId), ['v', 'x', 'z']);
  });
  test(
    'a count requires all placements and cannot invoke a local stock mutation',
    () async {
      final f = _Fixture();
      await f.start();
      f.stage(f.w.items.first);
      expect(() => f.w.counts.serverRows(f.w), throwsStateError);
      f.stage(f.w.items.last);
      final combined = f.w.counts.serverRows(f.w).single;
      expect(
        combined.remove('placements'),
        unorderedEquals([
          {'location_id': 'l1', 'expected': 3, 'counted': 4},
          {'location_id': 'l2', 'expected': 4, 'counted': 5},
        ]),
      );
      expect(combined, {
        'stock_id': 's',
        'counted': 9,
        'expected': 7,
        'expiration_date': '2028-01-01',
        'at': '2026-12-23T00:00:00.000Z',
      });
      expect(() => f.w.counts.submit(f.w), throwsStateError);
      expect(() => f.w.counts.approve(f.w), throwsStateError);
      expect(f.w.items.map((i) => i.qty), [3, 4]);
    },
  );
  testWidgets(
    'two products share one count invoice and one approval after finishing',
    (tester) async {
      final f = _Fixture()
        ..unassigned = true
        ..withDetails = true
        ..twoProducts = true;
      await f.start(access: _approve);
      final w = f.w;
      await f.show(tester);
      final loaded = f.requests.length;
      final first = w.items.singleWhere((i) => i.spec.product.id == 'p');
      final second = w.items.singleWhere((i) => i.spec.product.id == 'p2');
      final quantities = {first.id: 9, second.id: 10};
      for (final item in [first, second]) {
        await _tap(tester, 'count-item-${item.id}');
        await tester.enterText(_key('amount'), '${quantities[item.id]}');
        await tester.pumpAndSettle();
        await _tap(tester, 'confirm-operation');
        expect(f.requests, hasLength(loaded));
      }
      void expectDraft() {
        expect({
          for (final entry in w.counts.draft(w.branch))
            entry.itemId: entry.quantity,
        }, quantities);
        expect(_key('submit-count'), findsNothing);
        expect(f.requests, hasLength(loaded));
      }

      void expectBothProducts(String key) {
        for (final product in ['Test item', 'Second item']) {
          expect(
            find.descendant(
              of: _key(key),
              matching: find.textContaining(product),
            ),
            findsOneWidget,
          );
        }
      }

      expectDraft();
      await _tap(tester, 'finish-count');
      expect(_key('submit-count'), findsOneWidget);
      expectBothProducts('count-invoice-preview');
      for (final balance in ['7 → 9', '11 → 10']) {
        expect(
          find.descendant(
            of: _key('count-invoice-preview'),
            matching: find.byWidgetPredicate(
              (w) => w is Text && w.semanticsLabel == balance,
            ),
          ),
          findsOneWidget,
        );
      }
      await _tap(tester, 'continue-count');
      expectDraft();
      await _tap(tester, 'finish-count');
      expect(f.requests, hasLength(loaded));
      await _tap(tester, 'submit-count');
      final submitted = f.posts.single;
      expect(submitted.url.path, endsWith('/warehouse/counts'));
      final rows = jsonDecode(utf8.decode(submitted.bodyBytes)) as List;
      expect(
        rows.map((row) => (row['stock_id'], row['expected'], row['counted'])),
        unorderedEquals([('s', 7, 9), ('s2', 11, 10)]),
      );
      expect(w.counts.draft(w.branch), isEmpty);
      expect([first.qty, second.qty], [7, 11]);
      expect(f.requests.last.method, 'GET');
      expect(f.requests.last.url.path, endsWith('/warehouse/counts'));
      expect(f.requests.last.url.queryParameters['id'], '33');
      expect(find.text('Count invoice #33'), findsOneWidget);
      expect(find.text('Count #33 sent for approval.'), findsOneWidget);
      expect(find.textContaining('Do not resubmit'), findsNothing);

      expect(_key('review-count-invoices'), findsOneWidget);
      await _tap(tester, 'count-history');
      expect(_key('count-report-33'), findsOneWidget);
      await _tap(tester, 'count-reviews');
      await _tap(tester, 'count-report-33');
      await _tap(tester, 'refresh-count-report');
      expectBothProducts('server-count-lines-33');
      expect(_key('approve-count'), findsOneWidget);
      await _tap(tester, 'approve-count');
      expect(f.posts, hasLength(1));
      await _tap(tester, 'confirm-count-decision');
      expect(f.posts, hasLength(2));
      expect(find.text('Count #33 approved and saved.'), findsOneWidget);
      final decision = f.posts.last;
      expect(decision.url.path, endsWith('/warehouse/counts/decision'));
      expect(jsonDecode(decision.body), {
        'id': 33,
        'action': 'approved',
        'reason': '',
      });
      expect(tester.takeException(), isNull);
    },
  );
  for (final decision in ['approved', 'rejected']) {
    testWidgets(
      'Refreshing after a remote $decision decision updates the last count without resending',
      (tester) async {
        final f = _Fixture();
        await f.start(access: _approve);
        await f.w.refreshOnline();
        f.w.items.forEach(f.stage);
        await f.show(tester);
        await _tap(tester, 'finish-count');
        await _tap(tester, 'submit-count');
        expect(find.textContaining('Sent for approval'), findsOneWidget);
        if (decision == 'approved') {
          await _tap(tester, 'review-count-invoices');
          await _tap(tester, 'count-report-33');
          expect(find.text('Awaiting approval'), findsOneWidget);
          // The list is one snapshot behind the stamped Go detail response.
          f.detailStatus = decision;
          await _tap(tester, 'refresh-count-report');
          expect(find.text('Approved'), findsOneWidget);
          expect(find.text('Awaiting approval'), findsNothing);
          expect(_key('approve-count'), findsNothing);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.textContaining('Oyudent  ·  Approved'), findsOneWidget);
        } else {
          f.status = decision;
          await _tap(tester, 'refresh-count');
          expect(find.textContaining('Oyudent  ·  Rejected'), findsOneWidget);
        }
        expect(find.textContaining('Sent for approval'), findsNothing);
        expect(f.posts, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'One stock ID with swapped shelf balances is unverified even when the total matches',
    (tester) async {
      final f = _Fixture()..swapCounts = true;
      await f.start();
      f.w.items.forEach(f.stage);
      await f.show(tester);
      await _tap(tester, 'finish-count');
      await _tap(tester, 'submit-count');
      expect(f.posts, hasLength(1));
      expect(f.requests.last.method, 'GET');
      expect(f.requests.last.url.queryParameters['id'], '33');
      expect(find.textContaining('Do not resubmit'), findsOneWidget);
      expect(_key('warehouse-success'), findsNothing);
      expect(f.w.counts.draft(f.w.branch), isEmpty);
      expect(f.w.items.map((i) => i.qty), [3, 4]);
    },
  );

  for (final failSubmit in [true, false]) {
    testWidgets(
      'submission preserves stock and clears only accepted drafts (failure $failSubmit)',
      (tester) async {
        final f = _Fixture()..failSubmit = failSubmit;
        await f.start();
        f.w.items.forEach(f.stage);
        await f.show(tester);
        expect(_key('count-new-v'), findsNothing);
        await _tap(tester, 'finish-count');
        await _tap(tester, 'submit-count');
        final post = f.posts.single;
        expect(post.url.path, endsWith('/warehouse/counts'));
        expect(jsonDecode(post.body).single['counted'], 9);
        expect(jsonDecode(post.body).single['placements'], hasLength(2));
        expect(
          _key('warehouse-success'),
          failSubmit ? findsNothing : findsOneWidget,
        );
        expect(f.w.counts.draft(f.w.branch), hasLength(failSubmit ? 2 : 0));
        expect(f.w.counts.pending(f.w.branch), isNull);
        expect(f.w.items.map((i) => i.qty), [3, 4]);
      },
    );
  }
  testWidgets(
    'an ordinary user sees their count history with no review actions',
    (tester) async {
      final f = _Fixture();
      await f.start();
      await f.show(tester);
      expect(_key('review-count-invoices'), findsNothing);
      await _tap(tester, 'count-history');
      expect(_key('count-reviews'), findsNothing);
      await _tap(tester, 'count-report-33');
      expect(find.text('Reviewed line'), findsOneWidget);
      expect(_key('approve-count'), findsNothing);
    },
  );
  testWidgets('review-only permission cannot approve a count', (tester) async {
    final f = _Fixture();
    await f.start(access: _review);
    await f.show(tester);
    await _tap(tester, 'count-history');
    await _tap(tester, 'count-reviews');
    await _tap(tester, 'count-report-33');
    expect(find.text('Reviewed line'), findsOneWidget);
    expect(_key('approve-count'), findsNothing);
    expect(_key('reject-count'), findsNothing);
  });
  testWidgets('incomplete report details block decisions', (tester) async {
    final f = _Fixture()..count = 2;
    await f.start(access: _approve);
    await f.show(tester);
    await _tap(tester, 'count-history');
    await _tap(tester, 'count-reviews');
    await _tap(tester, 'count-report-33');
    expect(find.textContaining('Incomplete count report'), findsOneWidget);
    expect(_key('approve-count'), findsNothing);
  });
  for (final approve in [true, false]) {
    testWidgets(
      'authorized reviewer confirms a decision ($approve) before any POST',
      (tester) async {
        final f = _Fixture();
        await f.start(access: _approve);
        await f.show(tester);
        await _tap(tester, 'count-history');
        await _tap(tester, 'count-reviews');
        await _tap(tester, 'count-report-33');
        await _tap(tester, approve ? 'approve-count' : 'reject-count');
        expect(f.posts, isEmpty);
        if (!approve) {
          expect(
            tester
                .widget<FilledButton>(_key('confirm-count-decision'))
                .onPressed,
            isNull,
          );
          await tester.enterText(_key('count-review-reason'), 'Recount');
          await tester.pumpAndSettle();
        }
        await _tap(tester, 'confirm-count-decision');
        expect(f.posts.single.url.path, endsWith('/warehouse/counts/decision'));
        expect(jsonDecode(f.posts.single.body), {
          'id': 33,
          'action': approve ? 'approved' : 'rejected',
          'reason': approve ? '' : 'Recount',
        });
        expect(f.w.items.map((i) => i.qty), [3, 4]);
      },
    );
  }
}
