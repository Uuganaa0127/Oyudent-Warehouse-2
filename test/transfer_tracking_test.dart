import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

import 'transfer_editor_test.dart' show TransferServer, key, tap;

const _orderId = '583902b9-08e3-47c1-80ae-d8e549506534';
const _receiptId = '9cbf7139-99ba-57d3-b00e-ed6d848c2ab1';
const _branches = {Branch.oyudent: 'b1', Branch.centech: 'b2'};

class _Server extends TransferServer {
  _Server({this.issue = ''}) {
    status = 'ORDER_STATUS_SHIPPING';
  }
  final String issue;
  final readBranches = <String>[];

  @override
  Map<String, dynamic> get order => {
    ...super.order,
    'id': _orderId,
    'items': [
      for (final id in ['v1', 'v2'])
        {
          'id': 'out-$id',
          'product_id': 'p1',
          'variant_id': id,
          'quantity': 3,
          'unit_price': 120,
          'product_name': 'Tray $id',
        },
    ],
  };

  @override
  Future<http.Response> reply(http.Request r) async {
    expectSync(r.method, 'GET');
    final path = r.url.path;
    final site = r.url.queryParameters['branch_id'];
    http.Response ok(Object value) =>
        http.Response(jsonEncode({'status': 'success', 'data': value}), 200);
    if (path.endsWith('/order/detail/$_orderId')) {
      readBranches.add(site!);
      return ok({
        ...order,
        if (issue == 'order') 'id': 'wrong',
        if (issue == 'sender') 'branch_id': 'b2',
        if (issue == 'company') 'company_name': 'Oyudent',
        if (issue == 'state') 'status_code': 'ORDER_STATUS_RETURNED',
        if (issue == 'truncated') 'partial': true,
      });
    }
    if (path.endsWith('/in-invoice/list')) {
      if (issue == 'denied' && site == 'b2') {
        return http.Response('denied', 403);
      }
      return ok([
        if (issue != 'absent' && site == (issue == 'site' ? 'b1' : 'b2'))
          for (final id in [
            issue == 'key' ? 'different' : _receiptId,
            if (issue == 'duplicate') 'copy',
          ])
            {
              'id': id,
              'branch_id': site,
              'invoice_number': issue == 'number'
                  ? 'TR-$_orderId-extra'
                  : 'TR-$_orderId',
              if (issue == 'order-link') 'source_order_id': 'another-order',
              if (issue == 'truncated-receipt') 'partial': true,
              'in_invoice_date': '2026-12-18',
            },
      ]);
    }
    if (path.endsWith('/in-invoice/stock-detail/list')) {
      if (r.url.queryParameters['in_invoice_id'] == null) return ok([]);
      expectSync(r.url.queryParameters['in_invoice_id'], _receiptId);
      readBranches.add(site!);
      return ok([
        for (var i = 0; i < 3; i++)
          {
            'stock_id': issue == 'repeated' ? 'stock' : 's$i',
            'branch_id': site,
            'in_invoice_id': issue == 'foreign'
                ? 'another-receipt'
                : _receiptId,
            'product_id': 'p1',
            'variant_id': i == 2 ? 'v2' : 'v1',
            'product_name': 'Tray',
            'quantity': 0,
            if (issue != 'quantity')
              'first_quantity': (issue == 'mismatch'
                  ? [1, 1, 4]
                  : [1, 2, 3])[i],
            'unit_cost': 120,
          },
      ]);
    }
    return super.reply(r);
  }

  Future<TransferComparison> check() async {
    final client = MockClient(reply);
    addTearDown(client.close);
    final book = InvoiceBook();
    await book.refresh(
      baseUrl: 'https://example.org/admin/api/v1',
      token: 'test',
      branchIds: _branches,
      client: client,
    );
    return book.compareTransfer(
      book.transfers(Branch.oyudent).single,
      api: WarehouseApi('test', client: client),
      branchIds: _branches,
    );
  }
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

  test(
    'Go transfer receipt UUID v5 requires one complete, non-zero order UUID',
    () {
      expect(transferReceiptId(_orderId), _receiptId);
      for (final id in [
        'short',
        'TR-$_orderId',
        '$_orderId-2',
        '00000000-0000-0000-0000-000000000000',
      ]) {
        expect(transferReceiptId(id), isNull);
      }
    },
  );

  test(
    'Only original receipt quantities match, including split lots',
    () async {
      final server = _Server();
      final result = await server.check();
      expect(result.outcome, TransferOutcome.matched);
      expect(result.rows.length, 2);
      expect(result.rows.first.received, 3);
      expect(result.receipt!.canEditReceipt, isFalse);
      expect(result.receipt!.linkedToOrder, isTrue);
      expect(server.readBranches, ['b1', 'b2']);
    },
  );

  test('Equal totals cannot hide an incorrect variant quantity', () async {
    final result = await _Server(issue: 'mismatch').check();
    expect(result.outcome, TransferOutcome.different);
    expect(result.rows.map((r) => r.received), [2, 4]);
  });

  test('Distinguish no listed match from incomplete or unsafe data', () async {
    expect(
      (await _Server(issue: 'absent').check()).outcome,
      TransferOutcome.notListed,
    );
    for (final issue in [
      'denied',
      'duplicate',
      'key',
      'number',
      'order-link',
      'truncated-receipt',
      'site',
      'order',
      'company',
      'sender',
      'state',
      'truncated',
      'foreign',
      'repeated',
      'quantity',
    ]) {
      final result = await _Server(issue: issue).check();
      expect(result.outcome, TransferOutcome.unavailable, reason: issue);
      expect(result.receipt, isNull);
    }
  });

  testWidgets(
    'Shipped order opens a read-only receipt comparison in Mongolian on phones',
    (t) async {
      final server = _Server()..status = 'ORDER_STATUS_DELIVERED';
      final w = await server.start(t);
      await tap(t, find.text('Transfers'));
      final order = w.invoices.transfers(w.branch).single;
      w.mn = true;
      w.changedView();
      t.view.physicalSize = const Size(360, 890);
      await t.pumpAndSettle();
      await tap(t, key('invoice-${order.id}'));
      expect(key('transfer-timeline'), findsOneWidget);
      expect(key('transfer-check-matched'), findsOneWidget);
      await tap(t, key('transfer-compare'));
      expect(find.text('3 → 3'), findsNWidgets(2));
      expect(find.textContaining('Анх орлогод авсан'), findsOneWidget);
      expect(server.readBranches, ['b1', 'b2']);
      expect(t.takeException(), isNull);
    },
  );
}
