import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

const _site = '00000000-0000-4000-8000-000000000011';
const _warehouse = '00000000-0000-4000-8000-000000000012';
const _invoice = '00000000-0000-4000-8000-000000000013';
const _stock = '00000000-0000-4000-8000-000000000014';
const _openingNumber = 'NEG-STOCK-00000000-0000-4000-8000-000000000019';
const _product = '00000000-0000-4000-8000-000000000015';
const _variant = '00000000-0000-4000-8000-000000000016';
const _from = '00000000-0000-4000-8000-000000000017';
const _to = '00000000-0000-4000-8000-000000000018';
const _shelves = {_from: 'O-1-1', _to: 'O-1-3'};
const _counts = '/warehouse/counts';
const _decision = '$_counts/decision';
const _receipt = '/in-invoice/';
const _locations = '/warehouse/locations';

// Flutter's widget clock is paused while the real sockets are in use. Only
// path/query are carried over. No system proxy, external host or redirect.
class _RealSockets extends HttpOverrides {}

class _Loopback extends http.BaseClient {
  _Loopback(this.port);
  final int port;
  final _io = IOClient(
    _RealSockets().createHttpClient(null)..findProxy = (_) => 'DIRECT',
  );
  final _pending = <(http.Request, Completer<http.StreamedResponse>)>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final response = Completer<http.StreamedResponse>();
    _pending.add((request as http.Request, response));
    return response.future;
  }

  Future<http.Response> _exchange(http.Request request) async {
    final uri = Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: port,
      path: request.url.path,
      query: request.url.hasQuery ? request.url.query : null,
    );
    final local = http.Request(request.method, uri)
      ..followRedirects = false
      ..headers.addAll(request.headers)
      ..bodyBytes = request.bodyBytes;
    return http.Response.fromStream(await _io.send(local));
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 150; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (_pending.isEmpty) {
        if (!tester.binding.hasScheduledFrame) return;
        continue;
      }
      final batch = _pending.toList();
      _pending.clear();
      final result = (await tester.runAsync(
        () => Future.wait([for (final (req, _) in batch) _exchange(req)]),
      ))!;
      for (final (index, response) in result.indexed) {
        batch[index].$2.complete(
          http.StreamedResponse(
            Stream.value(response.bodyBytes),
            response.statusCode,
            headers: response.headers,
          ),
        );
      }
    }
    fail('Count flow did not settle.');
  }

  @override
  void close() => _io.close();
}

enum _ReceiptKind { ordinary, opening, unnumbered }

// The count decision changes the balance at its original location. The Go
// receipt and move handlers each own different fields and run separately.
class _CountStore {
  _CountStore(this.kind) {
    if (opening) {
      shelf = null;
      lot = '';
      expiry = '0001-01-01';
      received = quantity = net = gross = cost = 0;
    } else if (kind == _ReceiptKind.unnumbered) {
      shelf = null;
      lot = '';
      expiry = '2026-12-23';
      received = quantity = 1;
      net = cost = 0;
      gross = 4000000;
    }
  }

  final _ReceiptKind kind;
  bool get opening => kind == _ReceiptKind.opening;
  String get number => switch (kind) {
    _ReceiptKind.ordinary => 'IN-101',
    _ReceiptKind.opening => _openingNumber,
    _ReceiptKind.unnumbered => '',
  };
  String get date => switch (kind) {
    _ReceiptKind.ordinary => '2026-12-01',
    _ReceiptKind.opening => '',
    _ReceiptKind.unnumbered => '2024-11-20',
  };
  final writes = <String>[];
  final reads = <String>[];
  WarehouseApiRow? report, receiptBody;
  String? shelf = _from;
  String status = 'pending', lot = 'LOT-OLD', expiry = '2030-10-20';
  num received = 8, quantity = 4, net = 500, gross = 550, cost = 250;

  WarehouseApiRow get detail => {
    'id': _stock,
    'branch_id': _site,
    'warehouse_id': _warehouse,
    'in_invoice_id': _invoice,
    'product_id': _product,
    'variant_id': _variant,
    'product_name': 'Material',
    'sku': 'REF-1',
    'barcode': '701',
    'batch_number': lot,
    'expiration_date': '${expiry}T00:00:00Z',
    'unit_cost': cost.toStringAsFixed(4),
    'first_quantity': received.toStringAsFixed(3),
    'quantity': quantity.toStringAsFixed(3),
    'net_unit_price': net.toStringAsFixed(4),
    'gross_unit_price': gross.toStringAsFixed(4),
    'include_in_stock_report': !opening,
  };

  Object read(String path, Map<String, String> query) => switch (path) {
    '/branch/ref' => [
      {'id': _site, 'name': 'Oyudent'},
    ],
    '/product/list' => [
      {
        'id': _product,
        'name': 'Material',
        'variants': [
          {
            'id': _variant,
            'refNumber': 'REF-1',
            'barCode': '701',
            'includeInStockReport': !opening,
          },
        ],
      },
    ],
    '/order/get-available-stocks' => [
      {
          ...detail,
          'stock_id': _stock,
          'base_unit_price': '$net',
          'base_price': '$gross',
        }
        ..remove('net_unit_price')
        ..remove('gross_unit_price'),
    ],
    '/in-invoice/list' => [
      {
        'id': _invoice,
        'invoice_number': number,
        'invoice_date': date,
        'created_at': '2026-12-01T01:00:00Z',
        'branch_id': _site,
        'product_line_count': 1,
        'total_quantity': '$received',
      },
    ],
    '/in-invoice/stock-detail/list' => [
      if (query['in_invoice_id'] == null || query['in_invoice_id'] == _invoice)
        detail,
    ],
    _locations => {
      'warehouses': [
        {'id': _warehouse, 'name': 'Store'},
      ],
      'locations': [
        for (final e in _shelves.entries)
          {'id': e.key, 'warehouse_id': _warehouse, 'code': e.value},
      ],
      'rows': [
        if (shelf != null || quantity != 0)
          {
            'stock_id': _stock,
            'branch_id': _site,
            'warehouse_id': _warehouse,
            'location_id': shelf,
            'code': _shelves[shelf],
            'quantity': quantity,
            'lot_quantity': quantity,
            'qty': '$quantity',
            'location_quantity': '$quantity',
            'batch_number': lot,
            'expiration_date': detail['expiration_date'],
          },
      ],
    },
    _counts || '$_counts/review' => [
      if (opening &&
          report != null &&
          path.endsWith('/review') &&
          query['id'] == null)
        {'id': 32, 'branch_id': _site, 'n': 2, 'status': 'pending'},
      if (opening && query['id'] == '32')
        for (final stock in [_stock, 'other-stock'])
          {
            'stock_id': stock,
            'report_id': 32,
            'branch_id': _site,
            'status': 'pending',
          },
      if (report != null && query['id'] == null)
        {'id': 33, 'branch_id': _site, 'n': 1, 'status': status}
      else if (report != null && query['id'] == '33')
        {...report!, 'report_id': 33, 'branch_id': _site, 'status': status},
    ],
    _ => [],
  };

  Object write(String path, dynamic body) {
    switch (path) {
      case _counts:
        final line = body.single as WarehouseApiRow;
        final place = line['placements'].single as WarehouseApiRow;
        if (report != null ||
            line['stock_id'] != _stock ||
            line['expected'] != quantity ||
            place['location_id'] != shelf ||
            place['expected'] != quantity ||
            place['counted'] != line['counted']) {
          throw const FormatException();
        }
        report = {
          ...line,
          'product': 'Material',
          'batch': lot,
          'balance': '$quantity',
          'variant_id': _variant,
          'warehouse_id': _warehouse,
          'expected': '$quantity',
          'counted': '${line['counted']}',
          'placements': [
            {
              ...place,
              'code': _shelves[shelf],
              'expected': '$quantity',
              'counted': '${place['counted']}',
            },
          ],
        };
        return {'id': 33};
      case _decision:
        if (body['id'] != 33 ||
            status != 'pending' ||
            body['action'] != 'approved' ||
            report == null) {
          throw const FormatException();
        }
        status = body['action'];
        quantity = num.parse(report!['counted']);
        return true;
      case _receipt:
        receiptBody = body as WarehouseApiRow;
        final group = body['list'].single;
        final line = group['lines'].single;
        if (status != 'approved' ||
            body['id'] != _invoice ||
            body['branchId'] != _site ||
            body['invoice_number'] != number ||
            (body['in_invoice_date'] ?? '') != date ||
            group['branch_id'] != _site ||
            group['product_id'] != _product ||
            group['product_variant_id'] != _variant ||
            group['unit_cost'] != cost ||
            line['warehouse_id'] != _warehouse ||
            line['stock_id'] != _stock ||
            line['include_in_stock_report'] != !opening ||
            line['placements'] != null ||
            !group['expiration_date'].endsWith(' 00:00')) {
          throw const FormatException();
        }
        // Go adjusts balance by the difference from first_quantity only.
        quantity += (line['quantity'] as num) - received;
        received = line['quantity'];
        lot = line['batch_number'];
        expiry = group['expiration_date'].split(' ').first;
        net = group['net_unit_price'];
        gross = group['gross_unit_price'];
        cost = group['unit_cost'] == 0 ? net : group['unit_cost'];
        return _invoice;
      case _locations:
        if (status != 'approved' ||
            body['kind'] != 'move' ||
            body['stock_id'] != _stock ||
            body['from_id'] != shelf ||
            body['to_id'] != _to ||
            body['expected'] != quantity ||
            body['quantity'] != quantity) {
          throw const FormatException();
        }
        shelf = body['to_id'];
        return true;
      default:
        throw const FormatException();
    }
  }

  Future<void> handle(HttpRequest request) async {
    final path = request.uri.path.replaceFirst('/admin/api/v1', '');
    final query = request.uri.queryParameters;
    final response = request.response;
    response.headers.contentType = ContentType.json;
    try {
      if (request.headers.value('authorization') != 'Bearer fixture' ||
          ((path.startsWith(_counts) || path == _locations) &&
              query['branch_id'] != _site)) {
        response.statusCode = 403;
        return;
      }
      final Object data;
      if (request.method == 'GET') {
        reads.add(path);
        data = read(path, query);
      } else if (request.method == 'POST') {
        writes.add(path);
        data = write(path, jsonDecode(await utf8.decoder.bind(request).join()));
      } else {
        response.statusCode = 405;
        return;
      }
      response.write(jsonEncode({'status': 'success', 'data': data}));
    } on FormatException {
      response.statusCode = 409;
    } finally {
      await response.close();
    }
  }
}

void main() {
  for (final kind in _ReceiptKind.values) {
    final opening = kind == _ReceiptKind.opening;
    final unnumbered = kind == _ReceiptKind.unnumbered;
    testWidgets(
      switch (kind) {
        _ReceiptKind.ordinary => 'Count submission and approval round-trip stock, receipt and shelf over HTTP',
        _ReceiptKind.opening => 'Count approval updates a zero-opening POS lot without adding a receipt or changing the original zero',
        _ReceiptKind.unnumbered => 'An unchanged count updates an unnumbered receipt and moves its unit without inventing an invoice number',
      },
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1360, 980);
        addTearDown(t.view.reset);
        final store = _CountStore(kind);
        final received = store.received;
        final (
          targetLot,
          targetDate,
          targetQty,
          targetNet,
          targetGross,
        ) = switch (kind) {
          _ReceiptKind.ordinary => ('LOT-NEW', '2031-11-21', 6, 700, 770),
          _ReceiptKind.opening => ('213', '2026-12-29', 1, 1.01, 1.11),
          _ReceiptKind.unnumbered => ('1111', '2026-12-23', 1, 1.01, 1.11),
        };
        final listener = (await t.runAsync(() async {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          server.listen(store.handle);
          return server;
        }))!;
        addTearDown(() => listener.close(force: true));
        final client = _Loopback(listener.port);
        addTearDown(client.close);
        final w = Workspace(StockBook.empty(), apiClient: client)
          ..enter(
            account: const LoginSession(
              token: 'fixture',
              displayName: 'Reviewer',
              accountId: 'fixture',
              access: {'roleCode': 'SUPER_ADMIN'},
            ),
          );
        await t.pumpWidget(WarehouseApp(model: w));
        await client.settle(t);
        expect(w.onlineError, isEmpty);
        expect(w.invoiceError, isEmpty);
        Finder key(String id) => find.byKey(ValueKey(id));
        Future<void> tap(Finder finder) async {
          await t.ensureVisible(finder.first);
          await client.settle(t);
          await t.tap(finder.first);
          await client.settle(t);
        }

        final before = w.items.single;
        expect(
          (before.shelf, before.qty, before.lot),
          (_shelves[store.shelf] ?? '', store.quantity, store.lot),
        );
        if (opening) {
          expect(before.expiry, isNull);
          expect(w.invoices.incoming(w.branch).single.isNegativeStock, isTrue);
        } else if (unnumbered) {
          expect(before.expiry, DateTime(2026, 12, 23));
          final original = w.invoices.incoming(w.branch).single;
          expect(original.number, isEmpty);
          expect(original.isNegativeStock, isFalse);
          expect(original.remoteId, _invoice);
        }
        await tap(find.text('Stock count'));
        await tap(key('count-item-${before.id}'));
        await tap(key('count-shelf'));
        await tap(key('option-count-shelf-O-1-3'));
        await t.enterText(key('count-lot'), targetLot);
        if (!unnumbered) await t.enterText(key('count-expiry'), targetDate);
        await t.enterText(key('count-sale-net'), '$targetNet');
        await t.enterText(key('amount'), '$targetQty');
        await client.settle(t);
        await tap(key('confirm-operation'));
        await tap(key('finish-count'));
        expect(store.writes, isEmpty);
        await tap(key('submit-count'));
        expect(store.writes, [_counts]);
        expect(store.report!['note'], startsWith('W2-SHELF/1 '));
        expect(
          store.report!['placements'].single['note'],
          startsWith('W2-LOT/1 '),
        );
        expect(store.report!['expiration_date'], targetDate);
        expect(find.text('Count #33 sent for approval.'), findsOneWidget);
        expect(
          (store.status, store.quantity, store.lot, store.shelf, store.net),
          switch (kind) {
            _ReceiptKind.ordinary => ('pending', 4, 'LOT-OLD', _from, 500),
            _ReceiptKind.opening => ('pending', 0, '', null, 0),
            _ReceiptKind.unnumbered => ('pending', 1, '', null, 0),
          },
        );
        if (unnumbered) {
          final report = store.report!;
          expect((report['expected'], report['counted']), ('1', '1'));
          final note = report['placements'].single['note'] as String;
          final proposal = jsonDecode(
            note.split('\n').first.substring('W2-LOT/1 '.length),
          );
          expect(proposal['invoice'], _invoice);
          expect(proposal['stock'], _stock);
          expect(proposal['before'], ['', targetDate, 0, 4000000]);
          expect(proposal['after'], [
            targetLot,
            targetDate,
            targetNet,
            targetGross,
          ]);
        }
        await tap(key('review-count-invoices'));
        await tap(key('count-report-33'));
        if (opening) {
          // The other report may have changed this stock on another device.
          store.quantity = 1;
          await tap(key('approve-count'));
          expect(find.textContaining('balance has changed'), findsOneWidget);
          expect(key('confirm-count-decision'), findsNothing);
          expect(store.writes, [_counts]);
          store.quantity = 0;
          // A matching invoice prefix alone is never enough for a correction.
          store.received = 1;
          await tap(key('approve-count'));
          expect(find.textContaining('zero units received'), findsOneWidget);
          expect(key('confirm-count-decision'), findsNothing);
          expect(store.writes, [_counts]);
          store.received = 0;
        }
        await tap(key('approve-count'));
        expect(store.writes, [_counts]);
        if (opening) {
          expect(find.textContaining('pending count #32'), findsOneWidget);
          expect(
            find.textContaining('Units received stay at 0'),
            findsOneWidget,
          );
        }
        expect(
          key('confirm-count-decision'),
          findsOneWidget,
          reason: 'A complete stock detail must pass the count preflight.',
        );
        await tap(key('confirm-count-decision'));
        expect(store.writes, [_counts, _decision, _receipt, _locations]);
        expect(store.status, 'approved');
        expect(store.received, received);
        expect(
          (store.quantity, store.net, store.gross),
          (targetQty, targetNet, targetGross),
        );
        if (opening || unnumbered) {
          final payload = store.receiptBody!;
          expect(payload['id'], _invoice);
          expect(payload['invoice_number'], opening ? _openingNumber : '');
          if (opening) {
            expect(payload.containsKey('in_invoice_date'), isFalse);
          } else {
            expect(payload['in_invoice_date'], '2024-11-20');
          }
          final group = payload['list'].single;
          final saved = group['lines'].single;
          expect(saved['stock_id'], _stock);
          expect(saved['quantity'], received);
          expect(saved['include_in_stock_report'], !opening);
          expect(saved['batch_number'], targetLot);
          expect(group['expiration_date'], '$targetDate 00:00');
          expect(group['unit_cost'], 0);
          expect(store.cost, targetNet);
        }
        expect(find.text('Count #33 approved and saved.'), findsOneWidget);
        store.reads.clear();
        await tap(key('refresh-count'));
        expect(
          store.reads,
          containsAll([
            '/order/get-available-stocks',
            _locations,
            '/in-invoice/stock-detail/list',
          ]),
        );
        final item = w.items.single;
        expect(w.remote!.stockId(item), _stock);
        expect(
          (item.qty, item.lot, item.shelf),
          (targetQty, targetLot, 'O-1-3'),
        );
        expect(item.expiry, DateTime.parse(targetDate));
        expect(w.remote!.netSalePrice(item.spec, item), targetNet);
        final receipt = w.invoices.incoming(w.branch).single;
        expect(receipt.remoteId, _invoice);
        final line = receipt.lines.single;
        expect(
          (line.stockId, line.lot, line.expiry),
          (_stock, item.lot, item.expiry),
        );
        expect(
          (line.originalQuantity, line.netUnitPrice, line.grossUnitPrice),
          (received, targetNet, targetGross),
        );
        if (opening) {
          expect(receipt.number, _openingNumber);
          expect(receipt.isNegativeStock, isTrue);
          expect(receipt.canEditReceipt, isFalse);
          expect(receipt.stockBalance, 1);
          expect(line.unitCost, 1.01);
          expect(line.includeInStockReport, isFalse);
        } else if (unnumbered) {
          expect(receipt.number, isEmpty);
          expect(receipt.time, DateTime(2024, 11, 20));
          expect(receipt.isNegativeStock, isFalse);
          expect(receipt.canEditReceipt, isFalse);
          expect(line.unitCost, 1.01);
          expect(line.includeInStockReport, isTrue);
        }
        expect(store.writes, hasLength(4));
        expect(t.takeException(), isNull);
      },
    );
  }
}
