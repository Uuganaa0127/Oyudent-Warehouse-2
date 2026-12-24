import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  const o = Branch.oyudent, c = Branch.centech;
  for (final capped in [false, true]) {
    test(
      'Go receipt pages retain the first page and original quantity capped=$capped',
      () async {
        final docs = List.generate(
          21,
          (n) => {
            'id': 'r$n',
            'branch_id': '22',
            'invoice_number': 'IN-$n',
            'invoice_date': '2026-01-01',
          },
        );
        final pages = <String?>[];
        final client = MockClient((req) async {
          final q = req.url.queryParameters;
          final page = q['page'];
          Object data = [];
          switch (req.url.path) {
            case '/branch/ref':
              data = [
                {'id': '22', 'name': 'Centech'},
                {'id': '10', 'name': 'Oyudent'},
              ];
            case '/in-invoice/list' when q['branch_id'] == '22':
              pages.add(page);
              data = {
                'items': !capped
                    ? docs
                    : page == '1'
                    ? docs.skip(20).toList()
                    : docs.take(20).toList(),
                'page': int.parse(page ?? '0'),
                'size': 20,
                'total': 21,
                'total_pages': 2,
              };
            case '/in-invoice/stock-detail/list':
              data = [
                {
                  'branch_id': '22',
                  'in_invoice_id': 'r0',
                  'quantity': 1,
                  'first_quantity': 7,
                  'product_name': 'A',
                  'unit_cost': 5,
                },
              ];
            case '/order/internal-transfer/list':
              expect(q['entity_a_name'], 'Centech');
              expect(q['entity_b_name'], 'Oyudent');
              data = [
                {
                  'id': 'item',
                  'order_id': 'order',
                  'branch_id': '10',
                  'company_name': 'Centech',
                  'invoice_number': 'OUT',
                  'quantity': 3,
                  'gross_unit_price': 4,
                  'product_name': 'A',
                },
              ];
          }
          return http.Response(jsonEncode({'data': data}), 200);
        });
        final book = InvoiceBook();
        await book.refresh(
          baseUrl: 'https://example.invalid',
          token: 'test',
          client: client,
        );
        expect(pages, capped ? [null, '0', '1'] : [null]);
        expect(book.incoming(c), hasLength(21));
        expect(
          book.incoming(c).singleWhere((d) => d.number == 'IN-0').quantity,
          7,
        );
        expect(book.transfers(o).single.quantity, 3);
        expect(book.transfers(c).single.number, 'OUT');
      },
    );
  }
  final now = DateTime(2026, 12, 23, 15);
  late StockBook stock;
  late InvoiceBook book;
  setUp(() {
    stock = StockBook.demo(now: now);
    book = InvoiceBook.demo(stock);
  });

  test('Demo receipts have searchable lines, and each transfer is visible once per branch', () {
    for (final branch in Branch.values) {
      final rows = book.incoming(branch);
      expect(rows.every((r) => r.to == branch), isTrue);
      expect(rows.any((r) => r.lines.length > 1), isTrue);
      for (final query in [
        'vita',
        'YZ-ST-A2-18',
        'YZ-2418',
        'A2',
        'Multicolor',
        'Renfert',
      ]) {
        expect(book.incoming(branch, query: query), isNotEmpty);
      }
      expect(book.incoming(branch, query: 'unknown string'), isEmpty);
      expect(
        book.incoming(branch, query: rows.first.number),
        contains(rows.first),
      );
    }
    final n = stock.movements
        .where((m) => m.type == ActionType.transfer && m.delta > 0)
        .length;
    expect(book.transfers(o), hasLength(n));
    expect(book.transfers(c), hasLength(n));
    expect(
      book
          .transfers(o)
          .every((r) => r.from != r.to && r.movementIds.length == 2),
      isTrue,
    );
  });

  test(
    'Transfer number, day and unit prices survive history and projection',
    () {
      final items = stock.items
          .where((i) => i.branch == o && i.qty >= 2)
          .take(2);
      final a = items.first, b = items.last;
      final before = jsonEncode(stock);
      final result = book.prepareTransfer(
        stock: stock,
        from: o,
        number: '  MY TR 42  ',
        invoiceDate: DateTime(2025, 9, 7),
        unitPrices: {a.id: 1234, b.id: 2001},
        quantities: {a.id: 2, b.id: 1},
        now: now,
      );
      expect(jsonEncode(stock), before);
      expect(result.stock.item(a.id).price, a.price);
      expect(
        result.stock.movements.take(4).every((m) => m.time == now),
        isTrue,
      );
      final saved = InvoiceBook.fromJson(
        jsonDecode(jsonEncode(result.invoices)),
      );
      saved.sync(result.stock);
      final outgoing = saved.transfers(o, query: 'my tr 42').single;
      expect(saved.incoming(c, query: 'MY TR 42').single, same(outgoing));
      expect(outgoing.number, 'MY TR 42');
      expect(outgoing.time, DateTime(2025, 9, 7, now.hour));
      expect(outgoing.total, 4469);
      expect(outgoing.lines.map((l) => l.price), [1234, 2001]);
      expect(outgoing.id, isNot(contains(outgoing.number)));
      expect(
        () => saved.prepareTransfer(
          stock: result.stock,
          from: c,
          number: 'my    tr 42',
          quantities: {outgoing.lines.first.itemId: 1},
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'duplicate',
            InvoiceBook.duplicateTransfer,
          ),
        ),
      );
    },
  );

  test(
    'Transfer auto-numbers skip manual numbers and prices are validated',
    () {
      final item = stock.items.firstWhere((i) => i.branch == c && i.qty > 2);
      for (final prices in [
        {item.id: -1},
        {item.id: StockBook.maxPrice + 1},
        {'not-selected': 400},
      ]) {
        expect(
          () => book.prepareTransfer(
            stock: stock,
            from: c,
            quantities: {item.id: 1},
            unitPrices: prices,
          ),
          throwsArgumentError,
        );
      }
      final serial = int.parse(book.nextTransferNumber(stock).split('-').last);
      final result = book.prepareTransfer(
        stock: stock,
        from: c,
        quantities: {item.id: 1},
        number: 'tr-${serial + 2}',
      );
      final next = result.invoices.prepareTransfer(
        stock: result.stock,
        from: c,
        quantities: {item.id: 1},
        number: ' ',
      );
      expect(
        next.invoice.number,
        result.invoices.nextTransferNumber(result.stock),
      );
      expect(next.invoice.number, 'TR-${serial + 3}');
      expect(next.invoice.id, 'transfer-TR-${serial + 2}');
      expect(next.invoice.lines.single.price, item.price);
    },
  );

  test('Movement projection is idempotent across reloads and never adds stock twice', () {
    final row = stock.items.firstWhere((r) => r.branch == c && r.qty > 0);
    final before = book.transfers(o).length;
    stock.apply(
      itemId: row.id,
      type: ActionType.transfer,
      quantity: 1,
      now: now,
    );
    final snapshot = jsonEncode(stock);
    book.sync(stock);
    book.sync(stock);
    final copy = InvoiceBook.fromJson(jsonDecode(jsonEncode(book)));
    copy.sync(stock);
    expect(copy.transfers(c), hasLength(before + 1));
    final invoice = copy.transfers(o).first;
    expect(invoice.from, c);
    expect(invoice.to, o);
    expect(invoice.quantity, 1);
    expect(copy.incoming(o), contains(invoice));
    expect(copy.incoming(c), isNot(contains(invoice)));
    expect(jsonEncode(stock), snapshot);
    expect(jsonEncode(copy), jsonEncode(book));
  });

  test('A reviewed receipt uses line costs, branch and supplier uniqueness, and exact movement links', () {
    final draft = StockBook.fromJson(stock.toJson());
    final ids = <String>[];
    final rows = draft.items.where((r) => r.branch == o).take(2).toList();
    for (final row in rows) {
      draft.apply(
        itemId: row.id,
        type: ActionType.receive,
        quantity: 3,
        now: now,
      );
      ids.add(draft.movements.first.id);
    }
    final before = book.incoming(o).length;
    expect(
      () => book.recordReceipt(
        stock: draft,
        branch: c,
        number: 'P-42',
        supplier: 'Test',
        movementIds: ids,
      ),
      throwsArgumentError,
    );
    expect(
      () => book.recordReceipt(
        stock: draft,
        branch: o,
        number: 'P-42',
        supplier: 'Test',
        movementIds: [ids.first, ids.first],
      ),
      throwsArgumentError,
    );
    expect(
      () => book.recordReceipt(
        stock: draft,
        branch: o,
        number: 'P-42',
        supplier: 'Test',
        movementIds: ids,
        unitPrices: {ids.first: -1},
      ),
      throwsArgumentError,
    );
    final receipt = book.recordReceipt(
      stock: draft,
      branch: o,
      number: 'P-42',
      supplier: 'Test',
      movementIds: ids,
      unitPrices: {ids.first: 15000},
    );
    expect(receipt.total, 3 * (15000 + rows.last.price));
    expect(receipt.lines.first.price, 15000);
    expect(rows.first.price, isNot(15000));
    final copy = InvoiceBook.fromJson(jsonDecode(jsonEncode(book)));
    copy.sync(draft);
    expect(copy.incoming(o), hasLength(before + 1));
    expect(copy.incoming(o, query: 'p-42').single.total, receipt.total);
    final saved = jsonEncode(copy);
    draft.apply(
      itemId: rows.first.id,
      type: ActionType.receive,
      quantity: 4,
      now: now,
    );
    expect(
      () => copy.recordReceipt(
        stock: draft,
        branch: o,
        number: ' p-42 ',
        supplier: 'TEST',
        movementIds: [draft.movements.first.id],
      ),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          InvoiceBook.duplicateReceipt,
        ),
      ),
    );
    expect(jsonEncode(copy), saved);
    expect(
      () => copy.recordReceipt(
        stock: draft,
        branch: o,
        number: 'P-43',
        supplier: 'Test',
        movementIds: ids,
      ),
      throwsArgumentError,
    );
  });

  test('Read-only fixture joins receipts by ID, rejects unrelated buyers and duplicate/canceled dispatches', () async {
    final snapshot = jsonEncode(book);
    final local = book.incoming(o).firstWhere((i) => !i.transfer);
    final balances = jsonEncode(stock);
    final client = MockClient((req) async {
      expect(req.method, 'GET');
      expect(req.headers['authorization'], 'Bearer test-only');
      expect(req.url.host, 'example.invalid');
      final branch = req.url.queryParameters['branch_id'];
      final path = req.url.path;
      if (const [
        '/api/order/list',
        '/api/in-invoice/list',
        '/api/in-invoice/stock-detail/list',
      ].contains(path)) {
        expect(branch, anyOf('10', '22'));
      }
      const dispatch = {
        'id': 18,
        'branch_id': 10,
        'company_name': 'Centech LLC',
        'out_invoice_number': 'OUT-18',
        'status_code': 'DONE',
        'created_at': '2026-12-23',
      };
      final List data = switch (path) {
        '/api/branch/ref' => [
          {'id': 10, 'name': 'Оюудент ХХК'},
          {'id': 22, 'name': 'Centech'},
        ],
        '/api/in-invoice/list' when branch == '22' => [
          {
            'id': 7,
            'branch_id': 22,
            'company_name': 'Oyudent',
            'in_invoice_number': 'IN-7',
            'source_branch_id': 10,
            'source_order_id': 18,
            'in_invoice_date': '2026-12-23',
          },
          {'id': 9, 'branch_id': 10, 'invoice_number': 'Wrong branch'},
        ],
        '/api/in-invoice/stock-detail/list' => [
          {
            'branch_id': 22,
            'in_invoice_id': 7,
            'first_quantity': 4,
            'quantity': 1,
            'unit_cost': 250,
            'product_name': 'Zirconia',
            'manufacturer_name': 'VITA',
            'ref_number': 'REF-7',
            'variant_name': 'A2',
            'batch_number': 'LOT-A',
            'expiration_date': '2028-02-15',
          },
          {
            'branch_id': 10,
            'in_invoice_id': 7,
            'first_quantity': 99,
            'product_name': 'Other',
          },
        ],
        '/api/order/list' when branch == '10' => [
          dispatch,
          {...dispatch, 'id': 19, 'company_name': 'Centech Dental Clinic'},
          {...dispatch, 'id': 20, 'status_code': 'ORDER_STATUS_CANCELLED'},
          {...dispatch, 'id': 21, 'receiving_branch_id': 10},
        ],
        '/api/order/internal-transfer/list' => [
          {'order_id': 18, 'source_branch_id': 10, 'receiving_branch_id': 22},
          {'order_id': 20, 'source_branch_id': 10, 'receiving_branch_id': 22},
        ],
        _ => [],
      };
      final Object payload = path == '/api/order/detail/18'
          ? {
              ...dispatch,
              'items': [
                {
                  'product': {'name': 'Zirconia'},
                  'variant': {'color_name': 'A2', 'sku': 'REF-7'},
                  'quantity': 4,
                  'gross_line_total': 1000,
                  'note': '[Падааны лот: LOT-A]',
                },
              ],
            }
          : {'items': data};
      return http.Response.bytes(
        utf8.encode(jsonEncode({'status': 'success', 'data': payload})),
        200,
      );
    });
    await book.refresh(
      baseUrl: 'https://example.invalid/api/',
      token: 'test-only',
      client: client,
    );
    expect(book.hasRemote, isTrue);
    expect(book.incoming(o), isEmpty);
    expect(
      book.hasReceipt(o, ' ${local.number.toLowerCase()} ', local.supplier),
      isTrue,
    );
    expect(book.hasReceipt(c, local.number, local.supplier), isFalse);
    expect(book.hasReceipt(o, local.number, 'Unrelated manufacturer'), isFalse);
    final receipt = book.incoming(c, query: 'VITA LOT-A').single;
    expect(receipt.number, 'IN-7');
    expect(receipt.quantity, 4);
    expect(receipt.total, 1000);
    expect(receipt.lines.single.expiry, DateTime(2028, 2, 15));
    expect(book.transfers(c), hasLength(1));
    final outgoing = book.transfers(o, query: 'REF-7').single;
    expect(outgoing.number, 'OUT-18');
    expect(outgoing.lines.single.lot, 'LOT-A');
    expect(outgoing.lines.single.name, 'Zirconia');
    expect(outgoing.total, 1000);
    expect(jsonEncode(book), snapshot);
    expect(jsonEncode(stock), balances);
    book.clearRemote();
    expect(book.hasRemote, isFalse);
    expect(book.incoming(o), isNotEmpty);
  });

  test('An unsuccessful login never changes cached local invoices', () async {
    final before = jsonEncode(book);
    final client = MockClient(
      (req) async => http.Response('not authorized', 401),
    );
    await expectLater(
      book.refresh(
        baseUrl: 'https://example.invalid',
        token: 'invalid',
        client: client,
      ),
      throwsA(isA<InvoiceSignInExpired>()),
    );
    await expectLater(
      book.refresh(
        baseUrl: 'http://example.invalid',
        token: 'invalid',
        client: client,
      ),
      throwsArgumentError,
    );
    expect(book.hasRemote, isFalse);
    expect(jsonEncode(book), before);
  });
}
