import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      fonts.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await fonts.load();
  });
  late ConnectedStock source;
  late ConnectedActions actions;
  late List<http.Request> writes;
  late List<String> lotLookups;
  late List<WarehouseApiRow> sharedVariants;
  late http.Response? firstVariantError;
  late String reject;
  late List<Map<String, String>> received;
  late List<WarehouseApiRow> receiptLines, placements;
  late MockClient client;
  setUp(() async {
    reject = '';
    received = [];
    receiptLines = [];
    placements = [];
    writes = [];
    lotLookups = [];
    sharedVariants = [];
    firstVariantError = null;
    client = MockClient((request) async {
      final path = request.url.path.substring(
        Uri.parse(InvoiceBook.defaultBaseUrl).path.length,
      );
      if (request.method == 'POST') {
        writes.add(request);
        if (path == reject) return http.Response('{}', 409);
        if (path == '/product/variant/' && firstVariantError != null) {
          final error = firstVariantError!;
          firstVariantError = null;
          return error;
        }
      } else if (path == reject) {
        return http.Response('{}', 503);
      }
      if (path == '/product/variant/list' &&
          request.url.queryParameters.containsKey('barcode')) {
        expect(request.url.queryParameters, isNot(contains('branch_id')));
        expect(request.headers['Authorization'], 'Bearer fixture');
        lotLookups.add(request.url.queryParameters['barcode']!);
        return http.Response(jsonEncode({'items': sharedVariants}), 200);
      }
      final data = switch (path) {
        '/branch/ref' => [
          {'id': 71, 'name': 'Centech'},
        ],
        '/product/list' => [
          {
            'id': 'p1',
            'name': 'Existing',
            'supplierCode': 'M',
            'categoryCode': 'CAT',
            'variants': [
              {
                'id': 'v1',
                'refNumber': 'REF1',
                'barCode': '701',
                'includeInStockReport': true,
              },
            ],
          },
        ],
        '/warehouse/locations' => {
          'warehouses': [
            {'id': 'w', 'name': 'Store'},
          ],
          'locations': [
            for (final i in [1, 2])
              {'id': 's$i', 'warehouse_id': 'w', 'code': 'C-1-$i'},
          ],
          'rows': placements,
        },
        '/partner/list' => [
          {'id': 6, 'code': 'M', 'name': 'Brand'},
        ],
        '/ref-data/PRODUCT_CATEGORY' => [
          {'code': 'CAT', 'name': 'Dental'},
        ],
        '/ref-data/PRODUCT_UNIT' => [
          {'code': 'PCS', 'name': 'Pieces'},
        ],
        '/product/variant/barcode/generate' => {'barcode': '702'},
        '/product/' => {'id': 'p2'},
        '/product/variant/' => {
          'id': jsonDecode(request.body)['id'] == 'v1' ? 'v1' : 'v2',
        },
        '/in-invoice/' => 'receipt',
        '/in-invoice/list' => received,
        '/in-invoice/stock-detail/list' => receiptLines,
        '/order/get-available-stocks' => [
          for (final line in receiptLines)
            {
              ...line,
              'stock_id': line['id'],
              'base_unit_price': line['net_unit_price'],
            },
        ],
        _ => [],
      };
      return http.Response.bytes(
        utf8.encode(jsonEncode({'status': 'success', 'data': data})),
        200,
      );
    });
    source = await ConnectedWarehouse(WarehouseApi('fixture', client: client))
        .load(Branch.centech, '71');
    actions = ConnectedActions(source);
    expect(writes, isEmpty);
  });

  test('Restrict nested warehouse images to anonymous HTTPS paths', () {
    expect(
      catalogImageUri({
        'images': [
          {'url': 'http://admin.oyudent.com/insecure.jpg'},
          {'image_path': '/files/product.jpg'},
        ],
      }).toString(),
      'https://admin.oyudent.com/files/product.jpg',
    );
    expect(
      catalogImageUri({
        'main_image': {'src': '//api.oyudent.com/image.png'},
      }).toString(),
      'https://api.oyudent.com/image.png',
    );
    for (final url in [
      'https://admin.oyudent.com.example.com/1',
      'http://admin.oyudent.com/1',
      '//third-party.test/image',
      'https://user@admin.oyudent.com/1',
      'https://api.oyudent.com:8000/image',
      'image.png?token=private',
      'data:image/png;base64,ABC',
      'file:///image.png',
    ]) {
      expect(catalogImageUri({'image': url}), isNull, reason: url);
    }
  });

  for (final fullRefresh in [true, false]) {
    testWidgets(
      'Receipt stays pending until verified without replay (full refresh $fullRefresh)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final model = Workspace(StockBook.empty(), apiClient: client)
          ..enter(
            account: const LoginSession(
              token: 'fixture',
              displayName: 'Test',
              accountId: 'account',
            ),
          );
        await tester.pumpWidget(WarehouseApp(model: model));
        await tester.pumpAndSettle();
        expect(model.connected, isTrue);
        expect(model.branch, Branch.centech);
        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder.first);
          await tester.pumpAndSettle();
          await tester.tap(finder.first);
          await tester.pumpAndSettle();
        }

        Finder key(String name) => find.byKey(ValueKey(name));
        await tap(find.text('Incoming invoices'));
        await tap(key('new-incoming'));
        await tester.enterText(key('invoice-number'), 'ARR');
        await tap(key('invoice-manufacturer'));
        await tap(key('option-manufacturer-Brand'));
        await tester.ensureVisible(key('receipt-scanner'));
        await tester.enterText(key('receipt-scanner'), '701');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(key('receipt-cost-0'), findsNothing);
        await tap(key('invoice-pricing-switch'));
        await tester.enterText(
          find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == 'Quantity',
          ),
          '8',
        );
        await tester.enterText(key('pricing-unit-0'), '800');
        await tester.enterText(key('pricing-freight'), '110');
        await tester.enterText(key('pricing-customs'), '40');
        await tester.enterText(key('pricing-other-1'), '10');
        await tester.enterText(key('pricing-other-2'), '20');
        await tester.enterText(key('receipt-sale-cost-0'), '1300');
        await tap(key('shelf-0'));
        await tap(key('option-shelf-C-1-1'));
        await tester.enterText(key('invoice-date'), '2025-02-29');
        await tap(key('save-incoming'));
        expect(find.textContaining('valid invoice date'), findsOneWidget);
        expect(model.incomingPending, isEmpty);
        await tester.enterText(key('invoice-date'), '2024-02-29');
        await tap(key('save-incoming'));
        expect(writes, isEmpty);
        expect(model.incomingPending.single['number'], 'ARR');
        expect(model.incomingPending.single['invoiceDate'], '2024-02-29');
        await tap(key('open-ARR'));
        reject = '/in-invoice/';
        await tap(key('post-invoice'));
        expect(writes, hasLength(1));
        expect(model.incomingPending, hasLength(1));
        expect(model.book.items, isEmpty);
        reject = '/branch/ref';
        await tap(key('post-invoice'));
        expect(writes, hasLength(2));
        expect(jsonDecode(writes.last.body)['in_invoice_date'], '2024-02-29');
        final group = jsonDecode(writes.last.body)['list'].single;
        expect(group['unit_cost'], 822.5);
        expect(group['net_unit_price'], 1300);
        expect(group['gross_unit_price'], 1430);
        expect(model.incomingPending, isEmpty);
        expect(model.drafts, isEmpty);
        expect(model.onlineError, isNotEmpty);
        expect(key('post-invoice'), findsNothing);
        expect(model.book.items, isEmpty);
        expect(model.awaitingReceiptNumbers, ['ARR']);
        reject = '';
        received = [
          {
            'id': 'another',
            'branch_id': '71',
            'invoice_number': 'ARR',
            'invoice_date': '2024-02-29',
          },
        ];
        await model.refreshInvoices();
        expect(model.awaitingReceiptNumbers, ['ARR']);
        received.single['id'] = 'receipt';
        await model.refreshInvoices();
        expect(model.awaitingReceiptNumbers, ['ARR'], reason: 'Header only');
        receiptLines = [
          {
            'id': 'ST-1',
            'in_invoice_id': 'receipt',
            'branch_id': '71',
            'product_id': 'p1',
            'variant_id': 'v1',
            'warehouse_id': 'w',
            'batch_number': group['lines'].single['batch_number'],
            'first_quantity': '8',
            'quantity': '8',
            'unit_cost': '822.5',
            'net_unit_price': '1300',
            'gross_unit_price': '1430',
            'include_in_stock_report': true,
            'expiration_date': '0001-01-01T00:00:00Z',
          },
        ];
        placements = [
          {
            'stock_id': 'ST-1',
            'location_id': 's1',
            'warehouse_id': 'w',
            'branch_id': '71',
            'location_quantity': '7',
            'quantity': '8',
          },
        ];
        await model.refreshInvoices();
        expect(model.awaitingReceiptNumbers, [
          'ARR',
        ], reason: 'Missing shelf unit');
        placements.single['location_quantity'] = '8';
        for (final change in {
          'batch_number': 'wrong',
          'first_quantity': '7',
          'net_unit_price': '0',
          'gross_unit_price': '1431',
          'unit_cost': '823',
          'expiration_date': '2028-02-28',
        }.entries) {
          final previous = receiptLines.single[change.key];
          receiptLines.single[change.key] = change.value;
          await model.refreshInvoices();
          expect(model.awaitingReceiptNumbers, ['ARR'], reason: change.key);
          receiptLines.single[change.key] = previous;
        }
        received.single['id'] = 'another';
        receiptLines.single['in_invoice_id'] = 'another';
        await model.refreshInvoices();
        expect(model.awaitingReceiptNumbers, [
          'ARR',
        ], reason: 'Same details on the wrong invoice');
        received.single['id'] = 'receipt';
        receiptLines.single['in_invoice_id'] = 'receipt';
        if (fullRefresh) {
          await model.refreshOnline();
          await tester.pumpAndSettle();
          expect(model.book.items.single.qty, 8);
        } else {
          await model.refreshInvoices();
        }
        expect(model.awaitingReceiptNumbers, isEmpty);
        expect(writes, hasLength(2));
      },
    );
  }

  testWidgets(
    'Online Auto requests one barcode on tap and submits that value',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = Workspace(StockBook.empty(), apiClient: client)
        ..enter(
          account: const LoginSession(
            token: 'fixture',
            displayName: 'Test',
            accountId: 'account',
          ),
        );
      await tester.pumpWidget(WarehouseApp(model: model));
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder.first);
        await tester.pumpAndSettle();
        await tester.tap(finder.first);
        await tester.pumpAndSettle();
      }

      Finder key(String name) => find.byKey(ValueKey(name));
      await tap(find.text('Inventory'));
      await tap(find.text('Add product'));
      await tester.enterText(key('add-name'), 'New product');
      await tap(key('add-manufacturer'));
      await tap(key('option-manufacturer-Brand'));
      await tap(key('auto-ref'));
      await tap(key('auto-barcode'));
      expect(writes, hasLength(1));
      expect(
        writes.single.url.path,
        endsWith('/product/variant/barcode/generate'),
      );
      expect(jsonDecode(writes.single.body)['supplierCode'], 'M');
      expect(jsonDecode(writes.single.body)['categoryCode'], 'CAT');
      expect(
        tester.widget<TextField>(key('add-barcode')).controller!.text,
        '702',
      );
      await tap(key('save-product'));
      expect(writes, hasLength(3));
      expect(jsonDecode(writes.last.body)['barCode'], '702');
      expect(lotLookups, ['702', '702']);
      expect(tester.takeException(), isNull);
    },
  );

  Variant sample({String unit = 'Pieces'}) => StockBook.empty().registerCatalog(
    name: 'New',
    manufacturer: 'Brand',
    category: 'Dental',
    descriptionEn: 'Test',
    descriptionMn: 'Тест',
    first: VariantInput(
      ref: 'R2',
      label: 'Blue',
      unit: unit,
      includeHealth: true,
      photos: [
        base64Encode([1, 2]),
      ],
    ),
  );

  test(
    'Register with a server barcode and upload after both IDs are confirmed',
    () async {
      expect(await actions.saveCatalog([sample()], automaticBarcodes: {0}), [
        ('p2', 'v2'),
      ]);
      expect(writes, hasLength(4));
      for (final request in writes) {
        expect(request.url.queryParameters['branch_id'], '71');
      }
      final parent = jsonDecode(writes[1].body);
      expect(parent['supplierCode'], 'M');
      expect(parent['categoryCode'], 'CAT');
      expect(parent['description'], 'MN: Тест\n\nEN: Test');
      final variant = jsonDecode(writes[2].body);
      expect(variant['barCode'], '702');
      expect(variant['refNumber'], 'R2');
      expect(variant['productId'], 'p2');
      expect(variant['unitCode'], 'PCS');
      expect(variant['includeInStockReport'], isTrue);
      expect(writes.last.url.path, endsWith('/product/variant/image'));
      expect(writes.last.body, contains('v2'));
      expect(source.book.products, hasLength(1));
    },
  );

  test('Check global lots and replace a repeated server number', () async {
    sharedVariants.add({'id': 'other', 'branch_id': '99', 'barCode': '702'});
    await actions.saveCatalog([sample()], automaticBarcodes: {0});
    final saved = writes.singleWhere(
      (r) => r.url.path.endsWith('/product/variant/'),
    );
    final lot = jsonDecode(saved.body)['barCode'] as String;
    expect(RegExp(r'^702[0-9]{8}$').hasMatch(lot), isTrue);
    expect(lotLookups, ['702', lot]);
    expect(writes.where((r) => r.url.path.endsWith('/product/')), hasLength(1));
  });

  test('Reject manual duplicates before creating a parent product', () async {
    final variant = sample();
    sharedVariants.add({'bar_code': variant.barcode.toLowerCase()});
    await expectLater(
      actions.saveCatalog([variant], automaticBarcodes: {}),
      throwsA(isA<DuplicateLotNumber>()),
    );
    expect(lotLookups, [variant.barcode]);
    expect(writes, isEmpty);
  });

  test('A lookup failure cannot leave an unpaired product', () async {
    reject = '/product/variant/list';
    await expectLater(
      actions.saveCatalog([sample()], automaticBarcodes: {0}),
      throwsA(isA<WarehouseApiException>()),
    );
    expect(writes.single.url.path, endsWith('/barcode/generate'));
  });

  test('A stale Auto preview is replaced before saving', () async {
    final variant = sample();
    sharedVariants.add({'barcode': variant.barcode});
    await actions.saveCatalog(
      [variant],
      automaticBarcodes: {},
      generatedBarcodes: {0},
    );
    expect(lotLookups, [variant.barcode, '702']);
    expect(jsonDecode(writes[2].body)['barCode'], '702');
  });

  test('A blank sibling never takes the lot shown on another tab', () async {
    final book = StockBook.empty();
    final first = book.registerCatalog(
      name: 'New',
      manufacturer: 'Brand',
      category: 'Dental',
      first: const VariantInput(ref: 'R2'),
    );
    final second = book.addCatalogVariant(
      product: first.product,
      input: const VariantInput(ref: 'R3', barcode: '702'),
    );
    await actions.saveCatalog(
      [first, second],
      automaticBarcodes: {0},
      generatedBarcodes: {1},
    );
    final variants = writes.where(
      (r) => r.url.path.endsWith('/product/variant/'),
    );
    expect(variants, hasLength(2));
    expect(jsonDecode(variants.first.body)['barCode'], isNot('702'));
    expect(jsonDecode(variants.last.body)['barCode'], '702');
  });

  test('Only an explicit lot collision retries a generated variant', () async {
    firstVariantError = http.Response(
      '{"status":"error","message":"barcode already exists"}',
      400,
    );
    await actions.saveCatalog([sample()], automaticBarcodes: {0});
    final variants = writes.where(
      (r) => r.url.path.endsWith('/product/variant/'),
    );
    expect(variants, hasLength(2));
    expect(jsonDecode(variants.first.body)['barCode'], '702');
    expect(jsonDecode(variants.last.body)['barCode'], isNot('702'));
    expect(writes.where((r) => r.url.path.endsWith('/product/')), hasLength(1));
    expect(writes.where((r) => r.url.path.endsWith('/image')), hasLength(1));
  });

  test('A generic conflict never resends a generated variant', () async {
    reject = '/product/variant/';
    await expectLater(
      actions.saveCatalog([sample()], automaticBarcodes: {0}),
      throwsA(
        isA<WarehouseApiException>().having(
          (e) => e.uncertain,
          'partial',
          true,
        ),
      ),
    );
    expect(
      writes.where((r) => r.url.path.endsWith('/product/variant/')),
      hasLength(1),
    );
  });

  test(
    'Edit a variant without resubmitting stock or creating another parent',
    () async {
      final original = source.book.variants.single;
      final copy = StockBook.fromJson(source.book.toJson());
      final v = copy.updateCatalogVariant(
        spec: copy.variants.single,
        input: const VariantInput(ref: 'Updated', barcode: '812', weight: '5g'),
      );
      expect(
        await actions.saveCatalog(
          [v],
          automaticBarcodes: {},
          existing: original.product,
          editing: original,
        ),
        [('p1', 'v1')],
      );
      final data = jsonDecode(writes.single.body);
      expect(data['productId'], 'p1');
      expect(data['id'], 'v1');
      expect(data['refNumber'], 'Updated');
      expect(data.containsKey('warehouseStock'), isFalse);
      expect(original.ref, 'REF1');
    },
  );

  test('Validate all codes first and report a partial catalog write', () async {
    await expectLater(
      actions.saveCatalog([sample(unit: 'Missing')], automaticBarcodes: {0}),
      throwsA(isA<WarehouseApiException>()),
    );
    expect(writes, isEmpty);
    reject = '/product/variant/';
    await expectLater(
      actions.saveCatalog([sample()], automaticBarcodes: {}),
      throwsA(
        isA<WarehouseApiException>().having(
          (e) => e.uncertain,
          'partial save',
          true,
        ),
      ),
    );
    expect(writes, hasLength(2));
  });

  test(
    'One tögrög of freight survives rounding across two shelves of a lot',
    () async {
      final draft = ReceiptDraft()
        ..number = 'SPLIT'
        ..supplier = 'Brand';
      draft.pricing.enabled = true;
      draft.pricing.charges[0] = '1';
      for (final shelf in ['C-1-1', 'C-1-2']) {
        draft.rows.add(
          ReceiptRow()
            ..ref = 'REF1'
            ..quantity = '1'
            ..invoicePrice = '100'
            ..salePrice = '900'
            ..lot = 'B'
            ..expiry = '2028-01-01'
            ..shelf = shelf,
        );
      }
      final (book, invoice) = draft.post(
        source.book,
        InvoiceBook(),
        Branch.centech,
      );
      expect(await actions.receive(book, invoice), 'receipt');
      final item = jsonDecode(writes.single.body)['list'].single;
      expect(item['unit_cost'], 100.5);
      expect(item['lines'].single['quantity'], 2);
      expect(item['lines'].single['placements'], hasLength(2));
    },
  );

  (StockBook, WarehouseInvoice) prepare({String shelf = 'C-1-2'}) {
    final draft = ReceiptDraft()
      ..number = 'ARR'
      ..supplier = 'Brand';
    for (final s in ['C-1-1', shelf]) {
      draft.rows.add(
        ReceiptRow()
          ..ref = 'REF1'
          ..quantity = '2'
          ..price = '500'
          ..salePrice = '900'
          ..lot = 'B'
          ..expiry = '2028-01-01'
          ..shelf = s,
      );
    }
    return draft.post(source.book, InvoiceBook(), Branch.centech);
  }

  test(
    'Confirm a split lot with one server invoice, MNT VAT and both shelf IDs',
    () async {
      final (book, invoice) = prepare();
      expect(writes, isEmpty);
      expect(await actions.receive(book, invoice), 'receipt');
      final data = jsonDecode(writes.single.body);
      expect(data['branchId'], '71');
      expect(data['invoice_number'], 'ARR');
      final item = data['list'].single;
      expect(item['product_id'], 'p1');
      expect(item['product_variant_id'], 'v1');
      expect(item['unit_cost'], 500);
      expect(item['net_unit_price'], 900);
      expect(item['gross_unit_price'], 990);
      expect(item['expiration_date'], '2028-01-01 00:00');
      final lot = item['lines'].single;
      expect(lot['warehouse_id'], 'w');
      expect(lot['batch_number'], 'B');
      expect(lot['quantity'], 4);
      expect(lot['include_in_stock_report'], true);
      expect(lot['placements'], [
        {'location_id': 's1', 'quantity': '2'},
        {'location_id': 's2', 'quantity': '2'},
      ]);
      expect(source.book.items, isEmpty);
    },
  );

  test(
    'Block unknown shelves before posting and preserve stock after rejection',
    () async {
      final (missing, invalid) = prepare(shelf: 'R-01');
      await expectLater(
        actions.receive(missing, invalid),
        throwsA(isA<WarehouseApiException>()),
      );
      expect(writes, isEmpty);
      reject = '/in-invoice/';
      final (book, invoice) = prepare();
      await expectLater(
        actions.receive(book, invoice),
        throwsA(isA<WarehouseApiException>()),
      );
      expect(writes, hasLength(1));
      expect(source.book.items, isEmpty);
    },
  );
}
