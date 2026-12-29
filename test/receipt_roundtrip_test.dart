import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/main.dart' show ConnectedActions;
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

const _site = '00000000-0000-4000-8000-000000000071';
const _warehouse = '00000000-0000-4000-8000-000000000072';
const _receipt = '00000000-0000-4000-8000-000000000073';
const _stock = '00000000-0000-4000-8000-000000000074';
const _product = '00000000-0000-4000-8000-000000000075';
const _variant = '00000000-0000-4000-8000-000000000076';
const _first = '00000000-0000-4000-8000-000000000077';
const _second = '00000000-0000-4000-8000-000000000078';
const _shelves = {_first: 'C-1-1', _second: 'C-1-2'};

// Forward only the path, query and HTTP payload. Never resolve the configured
// production host, follow redirects or use a system proxy in this test.
class _LoopbackClient extends http.BaseClient {
  _LoopbackClient(this.port);
  final int port;
  final _io = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final target = Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: port,
      path: request.url.path,
      query: request.url.hasQuery ? request.url.query : null,
    );
    final local = http.Request(request.method, target)
      ..followRedirects = false
      ..headers.addAll(request.headers)
      ..bodyBytes = await request.finalize().toBytes();
    return _io.send(local);
  }

  @override
  void close() => _io.close();
}

// Represent the Go invoice header, stock detail and shelf views separately.
// All received values come from bytes stored by the listener, never the draft.
class _ReceiptStore {
  final posts = <WarehouseApiRow>[];
  final reads = <Uri>[];
  WarehouseApiRow get header => posts.single;
  WarehouseApiRow get group => header['list'].single;
  WarehouseApiRow get lot => group['lines'].single;

  WarehouseApiRow get detail => {
    'id': _stock,
    'in_invoice_id': _receipt,
    'branch_id': group['branch_id'],
    'product_id': group['product_id'],
    'product_name': 'Dental material',
    'variant_id': group['product_variant_id'],
    'warehouse_id': lot['warehouse_id'],
    'sku': 'REF1',
    'barcode': '701',
    'batch_number': lot['batch_number'],
    'include_in_stock_report': lot['include_in_stock_report'],
    'expiration_date': '${group['expiration_date'].split(' ').first}T00:00:00Z',
    'quantity': '${lot['quantity']}.000',
    'first_quantity': '${lot['quantity']}.000',
    for (final key in ['unit_cost', 'net_unit_price', 'gross_unit_price'])
      key: (group[key] as num).toStringAsFixed(4),
  };

  Object get(String path) => switch (path) {
    '/branch/ref' => [
      {'id': _site, 'name': 'Centech'},
    ],
    '/product/list' => [
      {
        'id': _product,
        'name': 'Dental material',
        'variants': [
          {
            'id': _variant,
            'refNumber': 'REF1',
            'barCode': '701',
            'includeInStockReport': true,
          },
        ],
      },
    ],
    '/in-invoice/list' => [
      if (posts.isNotEmpty)
        {
          'id': _receipt,
          'branch_id': header['branchId'],
          'invoice_number': header['invoice_number'],
          'invoice_date': header['in_invoice_date'],
          'product_line_count': 1,
          'total_quantity': '${lot['quantity']}',
        },
    ],
    '/in-invoice/stock-detail/list' => [if (posts.isNotEmpty) detail],
    '/order/get-available-stocks' => [
      if (posts.isNotEmpty)
        {
            ...detail,
            'stock_id': _stock,
            'base_unit_price': detail['net_unit_price'],
            'base_price': detail['gross_unit_price'],
          }
          ..remove('net_unit_price')
          ..remove('gross_unit_price'),
    ],
    '/warehouse/locations' => {
      'warehouses': [
        {'id': _warehouse, 'name': 'Store'},
      ],
      'locations': [
        for (final e in _shelves.entries)
          {'id': e.key, 'warehouse_id': _warehouse, 'code': e.value},
      ],
      'rows': [
        if (posts.isNotEmpty)
          for (final p in lot['placements'])
            {
              'stock_id': _stock,
              'warehouse_id': lot['warehouse_id'],
              'branch_id': group['branch_id'],
              'location_id': p['location_id'],
              'code': _shelves[p['location_id']],
              'quantity': '${lot['quantity']}',
              'lot_quantity': '${lot['quantity']}',
              'qty': p['quantity'],
              'location_quantity': p['quantity'],
            },
      ],
    },
    _ => [],
  };

  Future<void> handle(HttpRequest request) async {
    final path = request.uri.path.replaceFirst('/admin/api/v1', '');
    final response = request.response;
    response.headers.contentType = ContentType.json;
    try {
      if (request.headers.value('Authorization') != 'Bearer fixture') {
        response.statusCode = 401;
        return;
      }
      final Object data;
      if (request.method == 'GET') {
        reads.add(request.uri);
        data = get(path);
      } else if (request.method == 'POST' &&
          path == '/in-invoice/' &&
          !request.uri.hasQuery &&
          request.headers.contentType?.mimeType == 'application/json') {
        posts.add(
          jsonDecode(await utf8.decoder.bind(request).join())
              as WarehouseApiRow,
        );
        data = _receipt;
      } else {
        response.statusCode = 405;
        return;
      }
      response.write(jsonEncode({'status': 'success', 'data': data}));
    } finally {
      await response.close();
    }
  }
}

void main() {
  test(
    'A single receipt POST round-trips one lot and both shelves over HTTP',
    () async {
      final store = _ReceiptStore();
      final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => listener.close(force: true));
      listener.listen(store.handle);
      final client = _LoopbackClient(listener.port);
      addTearDown(client.close);
      final api = WarehouseApi('fixture', client: client);
      const branch = Branch.centech;
      final source = await ConnectedWarehouse(api).load(branch, _site);
      expect(source.book.items, isEmpty);
      final draft = ReceiptDraft()
        ..number = 'IN-HTTP-12'
        ..supplier = 'Brand';
      for (final (index, shelf) in _shelves.values.indexed) {
        draft.rows.add(
          ReceiptRow()
            ..ref = 'REF1'
            ..lot = 'LOT-123'
            ..expiry = '2031-05-06'
            ..quantity = (index + 2).toString()
            ..price = '500'
            ..salePrice = '750'
            ..shelf = shelf,
        );
      }
      final (preview, receipt) = draft.post(
        source.book,
        InvoiceBook(),
        branch,
        invoiceDate: DateTime(2026, 12, 29),
      );
      store.reads.clear();
      final id = await ConnectedActions(source).receive(preview, receipt);
      expect(id, _receipt);
      expect(store.header['branchId'], _site);
      expect(store.group['branch_id'], _site);
      expect(store.group['expiration_date'], '2031-05-06 00:00');
      expect(
        store.lot['placements'],
        unorderedEquals([
          {'location_id': _first, 'quantity': '2'},
          {'location_id': _second, 'quantity': '3'},
        ]),
      );
      expect(source.book.items, isEmpty);

      final fresh = await ConnectedWarehouse(api).load(branch, _site);
      final invoices = InvoiceBook();
      await invoices.refresh(
        baseUrl: InvoiceBook.defaultBaseUrl,
        token: 'fixture',
        client: client,
        branchIds: {branch: _site},
        catalogs: {branch: fresh.book},
        receiptsOnly: true,
      );
      final doc = await invoices.loadReceiptDetails(
        invoices.incoming(branch).single,
        api: api,
        branchId: _site,
        catalog: fresh.book,
      );
      expect(doc.remoteId, id);
      expect(doc.branchId, _site);
      expect(doc.number, 'IN-HTTP-12');
      expect(doc.time.toIso8601String().split('T').first, '2026-12-29');
      final line = doc.lines.single;
      expect(line.stockId, _stock);
      expect(line.productId, _product);
      expect(line.variantId, _variant);
      expect(line.warehouseId, _warehouse);
      expect(line.lot, 'LOT-123');
      expect(line.expiry, DateTime(2031, 5, 6));
      expect(line.originalQuantity, 5);
      expect(line.quantity, 5);
      expect(line.unitCost, 500);
      expect(line.netUnitPrice, 750);
      expect(line.grossUnitPrice, 825);
      expect(line.includeInStockReport, isTrue);
      expect(fresh.book.items, hasLength(2));
      expect(
        {for (final i in fresh.book.items) i.shelf: i.qty},
        {'C-1-1': 2, 'C-1-2': 3},
      );
      for (final i in fresh.book.items) {
        expect(fresh.stockId(i), line.stockId);
        expect(fresh.netSalePrice(i.spec, i), line.netUnitPrice);
        expect(i.lot, line.lot);
        expect(i.expiry, line.expiry);
        expect(i.branch, branch);
      }
      expect(
        store.reads.any(
          (uri) =>
              uri.path.endsWith('/in-invoice/stock-detail/list') &&
              uri.queryParameters['branch_id'] == _site &&
              uri.queryParameters['in_invoice_id'] == id,
        ),
        isTrue,
      );
      expect(store.posts, hasLength(1));
    },
  );
}
