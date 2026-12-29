import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';
import 'package:oyudent_warehouse/warehouse_api_branches.dart';

const orderId = '583902b9-08e3-47c1-80ae-d8e549506534';
const header = {
  'id': orderId,
  'branch_id': 'o',
  'branch_name': 'Oyudent',
  'company_name': 'Centech LLC',
  'company_id': 'customer',
  'invoice_date': '2026-12-18',
  'invoice_number': '2026-003/001/68',
  'status_code': 'ORDER_STATUS_PENDING',
};
const branches = [
  {'id': 'o', 'name': 'Oyudent'},
  {'id': 'c', 'name': 'Centech'},
];

Map<String, dynamic> item(String id, num qty) => {
  'id': id,
  'warehouse_id': 'w1',
  'product_id': 'p',
  'variant_id': 'v',
  'product_name': 'Tray',
  'quantity': qty,
  'unit_price': 200,
};
Map<String, dynamic> stock(String id, num qty) => {
  ...item(id, qty),
  'branch_id': 'o',
  'stock_id': id,
  'in_invoice_id': 'source-$id',
};

void main() {
  test('Ship posts only the reviewed ID, validates the acknowledgement and never retries', () async {
    var writes = 0;
    var response = http.Response('{"status":"success","data":"$orderId"}', 200);
    final transport = MockClient((r) async {
      expect(r.method, 'POST');
      expect(r.url.path, '/admin/api/v1/order/$orderId/ship');
      expect(r.headers['Authorization'], 'Bearer test');
      expect(jsonDecode(r.body), isEmpty);
      writes++;
      return response;
    });
    addTearDown(transport.close);
    final api = WarehouseApi('test', client: transport);
    for (final invalid in [
      'unknown',
      '00000000-0000-0000-0000-000000000000',
      '$orderId/ship',
    ]) {
      await expectLater(
        api.shipTransfer(invalid),
        throwsA(isA<WarehouseApiException>()),
      );
    }
    expect(writes, 0);
    await api.shipTransfer(orderId);
    for (final body in [
      '{}',
      '<html>',
      '{"status":"success","data":"another"}',
      '{"status":"success","data":"$orderId","order_id":"different"}',
    ]) {
      response = http.Response(body, 200);
      await expectLater(
        api.shipTransfer(orderId),
        throwsA(
          isA<WarehouseApiException>().having(
            (e) => e.uncertain,
            'uncertain',
            true,
          ),
        ),
      );
    }
    response = http.Response('denied', 403);
    await expectLater(
      api.shipTransfer(orderId),
      throwsA(
        isA<WarehouseApiException>().having((e) => e.statusCode, 'denied', 403),
      ),
    );
    expect(writes, 6);
  });

  test('Review checks Go transfer names, stock pools, duplicates, and status independently of the list', () async {
    final lines = [item('a', 2), item('b', 3)];
    var detail = <String, dynamic>{...header, 'items': lines};
    final transport = MockClient((r) async {
      expect(r.method, 'GET');
      final path = r.url.path;
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'status': 'success',
            'data': path.endsWith('/order/detail/$orderId')
                ? detail
                : path.endsWith('/order/list') &&
                      r.url.queryParameters['branch_id'] == 'o'
                ? [
                    {...header, 'items': lines},
                  ]
                : [],
          }),
        ),
        200,
      );
    });
    addTearDown(transport.close);
    final book = InvoiceBook();
    final api = WarehouseApi('test', client: transport);
    final choices = connectedBranches(branches);
    await book.refresh(
      baseUrl: InvoiceBook.defaultBaseUrl,
      token: 'test',
      client: transport,
      verifiedDirectory: choices,
      branchIds: {Branch.oyudent: 'o', Branch.centech: 'c'},
    );
    final order = book.transfers(Branch.oyudent).single;
    Future<TransferDispatch> review() => book.reviewDispatch(
      order,
      api: api,
      sender: 'o',
      receiver: 'c',
      directory: choices,
    );
    final original = await review();
    final refused = throwsA(isA<WarehouseApiException>());
    original.checkStock([stock('x', 2), stock('y', 3)]);
    for (final bad in [
      [
        stock('x', 4),
        {...stock('y', 10), 'warehouse_id': 'w2'},
      ],
      [
        stock('x', 4),
        {...stock('y', 10), 'variant_id': 'other'},
      ],
      [
        stock('x', 4),
        {...stock('y', 10), 'is_virtual': true},
      ],
      [stock('x', 8), stock('y', -4)],
      [stock('x', 4), stock('x', 4)],
      [
        {...stock('x', 6), 'branch_id': 'c'},
      ],
    ]) {
      expect(() => original.checkStock(bad), refused);
    }
    detail = {...header, 'items': lines.reversed.toList()};
    original.ensureUnchanged(await review());
    for (final unsafe in <Map<String, dynamic>>[
      {'company_name': 'Сентех'}, // Directory alias unsupported by Go.
      {'company_name': 'Dental supply shop'},
      {'company_name': 'Oyudent'},
      {'branch_name': 'Downtown'},
      {'company_id': ''},
      {'destination_branch_id': 'other'},
      {'status_code': 'ORDER_STATUS_SHIPPING'},
      {'is_loan': true},
      {'partial': true},
      {
        'items': [item('a', 2), item('b', 0)],
      },
      {
        'items': [item('a', 2), item('a', 3)],
      },
      {
        'items': [item('a', 2)],
      },
      {
        'items': [
          item('a', 2),
          {...item('b', 3), 'warehouse_id': ''},
        ],
      },
    ]) {
      detail = {...header, 'items': lines, ...unsafe};
      await expectLater(review(), refused, reason: unsafe.toString());
    }
  });
}
