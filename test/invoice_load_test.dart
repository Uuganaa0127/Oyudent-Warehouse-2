import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';
import 'package:oyudent_warehouse/warehouse_api_branches.dart';

// This fixture counts scans instead of asserting machine-dependent timings.
class _Catalog extends StockBook {
  _Catalog() : super.empty();

  int productReads = 0, variantReads = 0;
  @override
  List<Product> get products {
    productReads++;
    return super.products;
  }

  @override
  List<Variant> get variants {
    variantReads++;
    return super.variants;
  }
}

http.Response _ok(Object rows) =>
    http.Response.bytes(utf8.encode(jsonEncode({'data': rows})), 200);

void main() {
  const branch = Branch.oyudent;
  const directory = [
    {'id': 'a', 'name': 'Oyudent'},
  ];
  const base = 'https://mock.invalid';
  const header = {
    'id': 'r1',
    'branch_id': 'a',
    'invoice_number': 'REF-1',
    'invoice_date': '2027-02-01',
  };

  test(
    'Targeted receipt checks use a verified branch and skip unrelated lists',
    () async {
      final calls = <Uri>[];
      final client = MockClient((request) async {
        calls.add(request.url);
        // Older servers can ignore the ID filter.
        return _ok([
          header,
          {...header, 'id': 'r2'},
        ]);
      });
      addTearDown(client.close);
      final book = InvoiceBook();
      Future<int> refresh(String site) => book.refresh(
        baseUrl: base,
        token: 'demo',
        client: client,
        verifiedDirectory: connectedBranches(directory),
        branchIds: {branch: site},
        receiptsOnly: true,
        receiptIds: {'r1'},
      );
      await expectLater(refresh('unauthorized'), throwsFormatException);
      expect(calls, isEmpty);
      expect(await refresh('a'), 1);
      final request = calls.single;
      expect(request.path, '/in-invoice/list');
      expect(request.queryParameters['branch_id'], 'a');
      expect(request.queryParameters['id'], 'r1');
      expect(book.incoming(branch).single.remoteId, 'r1');
      expect(book.receiptsIncomplete('a'), isFalse);
    },
  );

  test(
    'Only an unsupported ID filter retries with the full branch list',
    () async {
      final calls = <String?>[];
      var status = 400;
      final client = MockClient((request) async {
        final id = request.url.queryParameters['id'];
        calls.add(id);
        return id == null
            ? _ok([
                header,
                {...header, 'id': 'other'},
              ])
            : http.Response('', status);
      });
      addTearDown(client.close);
      Future<int> load() => InvoiceBook().refresh(
        baseUrl: base,
        token: 'demo',
        client: client,
        verifiedDirectory: connectedBranches(directory),
        receiptIds: {'r1'},
      );
      expect(await load(), 1);
      expect(calls, ['r1', null]);
      calls.clear();
      status = 403;
      await expectLater(load(), throwsFormatException);
      expect(calls, ['r1']);
    },
  );

  test('A receipt batch reads only its own details, sharing catalog work until it completes', () async {
    final catalog = _Catalog();
    final book = InvoiceBook();
    final calls = <String>[];
    final client = MockClient((request) async {
      final query = request.url.queryParameters;
      if (request.url.path.endsWith('/in-invoice/list')) {
        expect(query.containsKey('id'), isFalse);
        return _ok([
          header,
          {...header, 'id': 'r2'},
          {...header, 'id': 'r3'},
        ]);
      }
      expect(request.url.path, endsWith('/in-invoice/stock-detail/list'));
      final id = query['in_invoice_id']!;
      calls.add(id);
      return _ok([
        {
          'in_invoice_id': id,
          'stock_id': 'stock-$id',
          'branch_id': 'a',
          'first_quantity': 1,
          'unit_cost': '123',
        },
      ]);
    });
    addTearDown(client.close);
    final api = WarehouseApi('demo', client: client);
    await book.refresh(
      baseUrl: base,
      token: 'demo',
      client: client,
      verifiedDirectory: connectedBranches(directory),
      receiptIds: {'r1', 'r3'},
    );
    Future<WarehouseInvoice> open(WarehouseInvoice doc) =>
        book.loadReceiptDetails(doc, api: api, branchId: 'a', catalog: catalog);
    final docs = await Future.wait(book.incoming(branch).map(open));
    expect(calls, unorderedEquals(['r1', 'r3']));
    expect(catalog.productReads, 1);
    expect(catalog.variantReads, 1);
    await open(docs.first);
    expect(calls, hasLength(3));
    expect(catalog.productReads, 2);
    expect(catalog.variantReads, 2);
  });

  test('Dispatch detail reads overlap with four workers and preserve original expiry', () async {
    final orders = [
      for (int i = 0; i < 10; i++)
        {
          'id': 'o$i',
          'branch_id': 'a',
          'company_name': 'Centech',
          'invoice_number': 'TR-$i',
          'invoice_date': '2027-02-01',
        },
    ];
    final calls = <String>[];
    int active = 0, peak = 0;
    final client = MockClient((request) async {
      final uri = request.url;
      final site = uri.queryParameters['branch_id'];
      if (uri.path == '/branch/ref') {
        return _ok([
          ...directory,
          {'id': 'b', 'name': 'Centech'},
        ]);
      }
      if (uri.path == '/order/list' && site == 'a') return _ok(orders);
      if (uri.path.startsWith('/order/detail/')) {
        expect(site, 'a');
        final id = uri.pathSegments.last;
        calls.add(id);
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(Duration.zero);
        active--;
        return _ok({
          ...orders.singleWhere((doc) => doc['id'] == id),
          'items': [
            {
              'quantity': 2,
              'gross_unit_price': 10,
              'expiration_date': '2030-02-01',
            },
          ],
        });
      }
      return _ok([]);
    });
    addTearDown(client.close);
    final book = InvoiceBook();
    await book.refresh(baseUrl: base, token: 'demo', client: client);
    expect(calls, unorderedEquals(orders.map((o) => o['id'])));
    expect(peak, inInclusiveRange(2, 4));
    final docs = book.transfers(branch);
    expect(docs, hasLength(10));
    expect(docs.first.lines.single.expiry, DateTime(2030, 2, 1));
  });

  test(
    'Repeated Go transfer rows retain distinct items and read the order once',
    () async {
      final reportLine = {
        'id': 'i1',
        'order_id': 'o1',
        'branch_id': 'a',
        'company_name': 'Centech',
        'invoice_number': 'TR-1',
        'invoice_date': '2027-02-02',
        'quantity': 1,
        'gross_unit_price': 10,
      };
      int reads = 0;
      final client = MockClient((request) async {
        switch (request.url.path) {
          case '/branch/ref':
            return _ok([
              ...directory,
              {'id': 'b', 'name': 'Centech'},
            ]);
          case '/order/internal-transfer/list':
            return _ok([
              reportLine,
              reportLine,
              {...reportLine, 'id': 'i2'},
            ]);
          case '/order/detail/o1':
            reads++;
            return http.Response('', 404);
          default:
            return _ok([]);
        }
      });
      addTearDown(client.close);
      final book = InvoiceBook();
      await book.refresh(baseUrl: base, token: 'demo', client: client);
      expect(book.transfers(branch).single.quantity, 2);
      expect(reads, 1);
      expect(book.partial, isTrue);
    },
  );

  test('A refresh indexes the catalog once for all invoice lines', () async {
    final benchmark = Platform.environment['OYUDENT_INVOICE_BENCH'] == '1';
    final products = benchmark ? 5000 : 20;
    final receipts = benchmark ? 400 : 12;
    final book = StockBook.fromJson({
      'products': [
        for (var i = 0; i < products; i++)
          {'id': 'p$i', 'name': 'Product $i', 'category': 'Equipment'},
      ],
      'variants': [
        for (var i = 0; i < products; i++)
          {
            'id': 'v$i',
            'productId': 'p$i',
            'ref': 'SKU$i',
            'label': 'Label $i',
            'barcode': 'B$i',
          },
      ],
      'items': [],
      'movements': [],
    });
    final catalog = _Catalog();
    catalog.products.addAll(book.products);
    catalog.variants.addAll(book.variants);
    final headers = [
      for (var i = 0; i < receipts; i++)
        {
          'id': 'r$i',
          'branch_id': 'a',
          'invoice_number': 'REF-$i',
          'invoice_date': '2027-02-01',
        },
    ];
    final lines = [
      for (var i = 0; i < receipts; i++)
        {
          'in_invoice_id': 'r$i',
          'branch_id': 'a',
          'product_id': 'p$i',
          'variant_id': 'v$i',
          'first_quantity': 5,
          'unit_cost': '200',
        },
    ];
    final client = MockClient(
      (request) async => _ok(switch (request.url.path) {
        '/branch/ref' => directory,
        '/in-invoice/list' => headers,
        '/in-invoice/stock-detail/list' => lines,
        '/order/list' => [],
        _ => throw StateError(request.url.path),
      }),
    );
    addTearDown(client.close);
    for (var run = 0; run < (benchmark ? 4 : 1); run++) {
      catalog.productReads = catalog.variantReads = 0;
      final invoices = InvoiceBook();
      final elapsed = Stopwatch()..start();
      await invoices.refresh(
        baseUrl: 'https://mock.invalid',
        token: 'demo',
        client: client,
        catalogs: {branch: catalog},
      );
      elapsed.stop();
      final docs = invoices.incoming(branch);
      expect(docs, hasLength(receipts));
      final sample = docs.singleWhere((d) => d.remoteId == 'r7').lines.single;
      expect(sample.name, 'Product 7');
      expect(sample.ref, 'SKU7');
      if (benchmark) {
        // ignore: avoid_print
        print(
          'invoice read ${elapsed.elapsedMilliseconds} ms, scans ${catalog.productReads}/${catalog.variantReads}',
        );
      }
      if (!benchmark) {
        expect(catalog.productReads, 1);
        expect(catalog.variantReads, 1);
      }
    }
  });
}
