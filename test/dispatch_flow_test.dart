import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/transfer_lot.dart';

import 'transfer_editor_test.dart' show TransferServer, key, tap;

const _orderId = '583902b9-08e3-47c1-80ae-d8e549506534';
const _receiptId = '9cbf7139-99ba-57d3-b00e-ed6d848c2ab1';

class _DispatchServer extends TransferServer {
  _DispatchServer({bool preparing = false}) {
    status = preparing ? 'ORDER_STATUS_PROCESSING' : 'ORDER_STATUS_PENDING';
  }

  int available = 8, requested = 2;
  bool loseReply = false, showReceipt = true, delayedStatus = false;
  bool withLot = false, supported = true;
  String sourceBatch = 'LOT-A',
      receivedBatch = 'LOT-A',
      receivedDate = '2028-06-17';
  String? refusal;
  // Set for servers that keep goods in transit until they are counted.
  bool transit = false, loseReceipt = false;
  String? received;
  String get state => received == null
      ? 'IN_TRANSIT'
      : received == '$requested'
      ? 'RECEIVED'
      : 'DIFFERENT';
  Map<String, dynamic> get transfer => {
    'state': state,
    'from_branch_id': 'b1',
    'to_branch_id': 'b2',
    'shipped_at': '2026-12-18T02:00:00Z',
    'shipped_by_name': 'Sam',
    'received_at': received == null ? null : '2026-12-19T02:00:00Z',
    'received_by_name': received == null ? '' : 'Bat',
    'receiver': received == null ? '' : 'Ari',
    'lines': [
      {
        'id': 'lot-1',
        'product_id': 'p1',
        'product_name': 'Zirconia',
        'variant_id': 'v1',
        'variant_code': '123',
        'batch_number': 'LOT-A',
        'expiration_date': '2028-06-17T00:00:00+08:00',
        'sent': '$requested',
        'received': received,
        'received_batch_number': '',
      },
    ],
  };
  final calls = <String>[];
  bool get shipped =>
      status == 'ORDER_STATUS_SHIPPING' || status == 'ORDER_STATUS_DELIVERED';
  static const _product = {
    'product_id': 'p1',
    'product_name': 'Zirconia',
    'variant_id': 'v1',
    'warehouse_id': 'w1',
    'warehouse_name': 'Main',
  };
  Map<String, dynamic> get header => {
    'id': _orderId,
    'branch_id': 'b1',
    'branch_name': 'Oyudent',
    'company_id': 'c2',
    'company_name': 'Centech',
    'invoice_number': '2026-001/001/42',
    'invoice_date': '2026-12-17T10:00:00+08:00',
    'status_code': status,
    'total': requested * 1100,
    'is_loan': false,
    if (transit && shipped) 'transfer_state': state,
  };

  @override
  Map<String, dynamic> get order => {
    ...header,
    if (withLot) 'transfer_lots_supported': supported,
    if (transit && shipped) 'transfer': transfer,
    'items': [
      {
        ..._product,
        'id': 'out-1',
        if (withLot)
          'note': const TransferLot(
            stockId: 'stock',
            receiptId: 'in1',
            batch: 'LOT-A',
            expiry: '2028-06-17',
          ).note,
        'quantity': requested,
        'unit_price': 1100,
        'price': requested * 1100,
      },
    ],
  };

  @override
  Future<http.Response> reply(http.Request r) async {
    final path = r.url.path.replaceFirst('/admin/api/v1', '');
    final params = r.url.queryParameters;
    final branch = params['branch_id'];
    http.Response ok(Object data) =>
        http.Response(jsonEncode({'status': 'success', 'data': data}), 200);
    if (path == '/order/$_orderId/receive') {
      calls.add('receive');
      posts.add(jsonDecode(utf8.decode(r.bodyBytes)));
      received ??= (posts.last['lines'] as List).single['quantity'];
      status = 'ORDER_STATUS_DELIVERED';
      if (loseReceipt) throw http.ClientException('Reply lost after commit');
      return ok(transfer);
    }
    if (r.method != 'GET') {
      calls.add('ship');
      expectSync(r.method, 'POST');
      expectSync(path, '/order/$_orderId/ship');
      expectSync(r.headers['Authorization'], 'Bearer test');
      expectSync(shipped, isFalse);
      posts.add(jsonDecode(utf8.decode(r.bodyBytes)));
      if (refusal case final reason?) {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'status': 'failed',
              'errors': [reason],
            }),
          ),
          409,
        );
      }
      available -= requested;
      if (!delayedStatus) status = 'ORDER_STATUS_SHIPPING';
      if (loseReply) throw http.ClientException('Reply lost after commit');
      return ok(_orderId);
    }
    switch (path) {
      case '/order/list':
        return ok([if (branch == 'b1') header]);
      case '/order/detail/$_orderId':
        expectSync(branch, 'b1');
        calls.add('detail');
        return ok(order);
      case '/order/get-available-stocks':
        expectSync(params['only_received'], '1');
        calls.add('stock-$branch');
        return ok([
          if (branch == 'b1')
            for (final (warehouse, stockId, qty) in [
              ('w1', 'stock', available),
              // Another warehouse cannot cover a shortage on the order.
              ('w2', 'other', 50),
            ])
              {
                ..._product,
                'branch_id': 'b1',
                'warehouse_id': warehouse,
                'warehouse_name': warehouse == 'w1' ? 'Main' : 'Spare',
                'id': stockId,
                'stock_id': stockId,
                'in_invoice_id': 'in1',
                if (withLot) 'batch_number': sourceBatch,
                if (withLot) 'expiration_date': '2028-06-17T00:00:00+08:00',
                'is_virtual': false,
                'unit_cost': '800',
                'unit_price': '1000',
                'price': '1100',
                'quantity': '$qty',
              },
        ]);
      case '/in-invoice/list':
        return ok([
          if (shipped && showReceipt && branch == 'b2')
            {
              'id': _receiptId,
              'branch_id': 'b2',
              'invoice_number': 'TR-$_orderId',
              'in_invoice_date': '2026-12-18',
            },
        ]);
      case '/in-invoice/stock-detail/list':
        if (params['in_invoice_id'] != null) {
          expectSync(params['in_invoice_id'], _receiptId);
          expectSync(branch, 'b2');
          calls.add('receipt');
        }
        return ok([
          if (shipped && showReceipt && branch == 'b2')
            {
              ..._product,
              // The receiving branch keeps its goods in another warehouse.
              'warehouse_id': 'w-home',
              'warehouse_name': 'Home',
              'stock_id': 'received',
              if (withLot) 'batch_number': receivedBatch,
              if (withLot) 'expiration_date': receivedDate,
              'branch_id': 'b2',
              'in_invoice_id': _receiptId,
              'first_quantity': '$requested',
              'quantity': '1',
              'unit_cost': '1000',
            },
        ]);
      default:
        return super.reply(r);
    }
  }

  Future<void> review(WidgetTester t) async {
    await open(t);
    calls.clear();
    await _openReview(t);
    expect(calls, contains('detail'));
    expect(posts, isEmpty);
    calls.clear();
  }
}

// The invoice remains busy behind the modal until the user chooses an action.
Future<void> _openReview(WidgetTester t) async {
  final action = key('transfer-dispatch');
  await t.ensureVisible(action);
  await t.pumpAndSettle();
  await t.tap(action);
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
  expect(key('transfer-dispatch-confirm'), findsOneWidget);
}

Future<void> _choose(WidgetTester t, String action) async {
  await t.tap(key('transfer-dispatch-$action'));
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final f = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      f.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await f.load();
  });

  testWidgets('Canceling dispatch on a phone leaves the order pending', (
    t,
  ) async {
    final server = _DispatchServer();
    final w = await server.start(t);
    await tap(t, find.text('Transfers'));
    w.mn = true;
    w.changedView();
    t.view.physicalSize = const Size(360, 815);
    await t.pumpAndSettle();
    await tap(t, key('invoice-${w.invoices.transfers(w.branch).single.id}'));
    await _openReview(t);
    await _choose(t, 'cancel');
    expect(key('transfer-dispatch-confirm'), findsNothing);
    expect(key('transfer-status-pending'), findsOneWidget);
    expect(server.posts, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('The receiving branch can inspect but cannot dispatch', (
    t,
  ) async {
    final server = _DispatchServer();
    final w = await server.start(t);
    w.chooseBranch(Branch.centech);
    await t.pumpAndSettle();
    await tap(t, find.text('Transfers'));
    await tap(t, key('invoice-${w.invoices.transfers(w.branch).single.id}'));
    expect(key('transfer-status-pending'), findsOneWidget);
    expect(key('transfer-dispatch'), findsNothing);
    expect(server.posts, isEmpty);
  });

  testWidgets('A viewer can find the correct POS steps without posting', (
    t,
  ) async {
    final server = _DispatchServer();
    final w = await server.start(t);
    w.session = const LoginSession(
      token: 'test',
      displayName: 'Test',
      accountId: 'test',
      access: {
        'perms': ['GET_API_V1_ORDER_LIST'],
      },
    );
    await tap(t, find.text('Transfers'));
    await tap(t, key('invoice-${w.invoices.transfers(w.branch).single.id}'));
    expect(key('transfer-dispatch'), findsNothing);
    await tap(t, key('transfer-pos-help'));
    expect(find.textContaining('Зарлага > Бүх зарлага'), findsOneWidget);
    expect(find.textContaining('Бэлтгэж эхлэх'), findsOneWidget);
    expect(find.textContaining('Зарлагын баримт үүсгэх'), findsOneWidget);
    expect(find.textContaining('Хүргэлт бүртгэх'), findsOneWidget);
    expect(server.posts, isEmpty);
  });

  for (final changed in [true, false]) {
    testWidgets(
      changed
          ? 'POS changed a quantity after review, no dispatch'
          : 'A balance drop after review prevents a negative stock dispatch',
      (t) async {
        final server = _DispatchServer();
        await server.review(t);
        if (changed) {
          server.requested++;
        } else {
          server.available = 1;
        }
        await _choose(t, 'confirm');
        expect(server.calls, contains(changed ? 'detail' : 'stock-b1'));
        expect(server.posts, isEmpty);
        expect(server.shipped, isFalse);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('Legacy server cannot silently strip a selected batch', (
    t,
  ) async {
    final server = _DispatchServer()
      ..withLot = true
      ..supported = false;
    await server.open(t);
    await tap(t, key('transfer-dispatch'));
    expect(find.textContaining('Server update required'), findsOneWidget);
    expect(key('transfer-dispatch-confirm'), findsNothing);
    expect(server.posts, isEmpty);
  });

  testWidgets('An altered source lot stops the shipment before issuing stock', (
    t,
  ) async {
    final server = _DispatchServer()..withLot = true;
    await server.review(t);
    server.sourceBatch = 'LOT-B';
    await _choose(t, 'confirm');
    expect(
      find.textContaining('Selected lot, expiry or balance changed'),
      findsOneWidget,
    );
    expect(server.posts, isEmpty);
  });

  for (final issue in ['matching', 'expiry', 'lot']) {
    testWidgets(
      'Receipt verification compares actual lot and expiry · $issue',
      (t) async {
        final server = _DispatchServer()..withLot = true;
        if (issue == 'expiry') server.receivedDate = '2028-06-18';
        if (issue == 'lot') server.receivedBatch = '';
        await server.review(t);
        expect(find.textContaining('LOT LOT-A'), findsWidgets);
        await _choose(t, 'confirm');
        expect(server.posts, hasLength(1));
        expect(
          key(
            issue == 'matching'
                ? 'transfer-check-matched'
                : 'transfer-check-different',
          ),
          findsOneWidget,
        );
        if (issue != 'matching') expect(key('warehouse-success'), findsNothing);
      },
    );
  }

  testWidgets('A server refusal shows its reason and can be reviewed again', (
    t,
  ) async {
    final server = _DispatchServer()
      ..withLot = true
      ..refusal = 'Zirconia · лот LOT-A: үлдэгдэл 1, шаардлагатай 2.';
    await server.review(t);
    await _choose(t, 'confirm');
    expect(find.textContaining('үлдэгдэл 1, шаардлагатай 2'), findsOneWidget);
    expect(server.posts, hasLength(1));
    expect(server.shipped, isFalse);
    expect(key('transfer-dispatch'), findsOneWidget);
  });

  testWidgets('A missing receipt never triggers a second dispatch', (t) async {
    final server = _DispatchServer()..showReceipt = false;
    await server.review(t);
    await _choose(t, 'confirm');
    expect(server.posts, hasLength(1));
    expect(key('transfer-status-shipping'), findsOneWidget);
    expect(key('transfer-check-notListed'), findsOneWidget);
    expect(key('transfer-dispatch'), findsNothing);
    expect(key('transfer-check-matched'), findsNothing);
  });

  testWidgets('Unconfirmed dispatch only allows a read-only status check', (
    t,
  ) async {
    final server = _DispatchServer()
      ..loseReply = true
      ..delayedStatus = true;
    await server.review(t);
    await _choose(t, 'confirm');
    expect(key('transfer-dispatch'), findsNothing);
    expect(key('transfer-check-status'), findsOneWidget);
    server.status = 'ORDER_STATUS_SHIPPING';
    await tap(t, key('transfer-check-status'));
    expect(server.posts, hasLength(1));
    expect(key('transfer-check-matched'), findsOneWidget);
    expect(key('transfer-dispatch'), findsNothing);
  });

  testWidgets('Dispatch leaves the goods in transit without a receipt', (
    t,
  ) async {
    final server = _DispatchServer()
      ..transit = true
      ..showReceipt = false;
    await server.review(t);
    await _choose(t, 'confirm');
    expect(server.posts, hasLength(1));
    expect(key('transfer-check-inTransit'), findsOneWidget);
    expect(key('transfer-receive'), findsNothing);
    expect(key('transfer-compare'), findsNothing);
    expect(find.textContaining('Sent · Sam'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final lost in [false, true]) {
    testWidgets(
      lost
          ? 'A lost receipt reply shows the saved result'
          : 'The receiving branch counts a short transfer once',
      (t) async {
        final server = _DispatchServer()
          ..transit = true
          ..showReceipt = false
          ..loseReceipt = lost
          ..status = 'ORDER_STATUS_SHIPPING';
        final w = await server.start(t);
        w.chooseBranch(Branch.centech);
        await t.pumpAndSettle();
        await tap(t, find.text('Transfers'));
        t.view.physicalSize = const Size(360, 815);
        await t.pumpAndSettle();
        await tap(
          t,
          key('invoice-${w.invoices.transfers(w.branch).single.id}'),
        );
        await tap(t, key('transfer-receive'));
        await tap(t, key('transfer-receive-confirm'));
        expect(find.text('Enter a quantity.'), findsOneWidget);
        await t.enterText(key('transfer-count-0'), '3');
        await tap(t, key('transfer-receive-confirm'));
        expect(find.text('More than sent.'), findsOneWidget);
        await t.enterText(key('transfer-receiver'), 'Ari');
        await t.enterText(key('transfer-count-0'), '1');
        await t.pumpAndSettle();
        expect(find.textContaining('1 short'), findsOneWidget);
        expect(server.posts, isEmpty);
        await tap(t, key('transfer-receive-confirm'));
        final body = server.posts.single;
        expect(body['requestId'], matches(RegExp(r'^[0-9a-f-]{36}$')));
        expect(body['receiver'], 'Ari');
        expect(body['lines'], [
          {'id': 'lot-1', 'quantity': '1', 'batchNumber': ''},
        ]);
        expect(key('transfer-check-different'), findsOneWidget);
        expect(key('transfer-receive'), findsNothing);
        expect(find.textContaining('Received · Ari, Bat'), findsOneWidget);
        await tap(t, key('transfer-compare'));
        expect(find.text('2 → 1'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final preparing in [false, true]) {
    testWidgets(
      preparing
          ? 'A POS processing order ships once even when its reply is lost'
          : 'A pending order ships once and verifies the linked TR receipt',
      (t) async {
        final server = _DispatchServer(preparing: preparing)
          ..loseReply = preparing;
        await server.review(t);
        await _choose(t, 'confirm');
        expect(server.posts.single, isEmpty);
        final sent = server.calls.indexOf('ship');
        expect(server.calls.take(sent), containsAll(['detail', 'stock-b1']));
        expect(server.calls.skip(sent), containsAll(['stock-b1', 'receipt']));
        expect(server.available, 6);
        expect(key('transfer-dispatch'), findsNothing);
        expect(key('transfer-check-matched'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
}
