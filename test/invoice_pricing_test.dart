import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/invoice_pricing.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  const b = Branch.oyudent;
  const input = """Invoice: PRICE-12
Supplier: VITA
Currency: USD
REF | PRODUCT | QTY | LOT | EXPIRY | UNIT PRICE
VM9-A2-12 | Ceramic powder | 2 | PRICE-A | 2030-05-12 | 12.50
VM9-A2-12 | Ceramic powder | 3 | PRICE-B | 2030-06-14 | 25.00""";
  test('Foreign invoice prices, four shared charges and manual selling prices survive posting', () {
    final book = StockBook.demo();
    final draft = ReceiptDraft.parse(input, book, b);
    expect(draft.pricing.currency, 'USD');
    expect(draft.rows.map((r) => r.invoicePrice), ['12.50', '25.00']);
    expect(draft.quote(), isNull);
    draft.pricing.enabled = true;
    expect(draft.quote, throwsA(isA<PricingIssue>()));
    draft.pricing.rate = '3500';
    draft.pricing.charges.setAll(0, ['9000', '1800', '700', '500']);
    final q = draft.quote()!;
    expect(q.goods, 350000);
    expect(q.extras, 12000);
    expect(q.lines.map((l) => l.allocated), [3000, 9000]);
    expect(q.lines.map((l) => l.total), [90500, 271500]);
    expect(q.lines.map((l) => l.unit), [45250, 90500]);
    expect(draft.rows.every((r) => r.salePrice.isEmpty), isTrue);
    expect(() => draft.post(book, InvoiceBook(), b), throwsArgumentError);
    draft.rows.first.salePrice = '53000';
    draft.rows.last.salePrice = '97000';
    draft.pricing = InvoicePricing.fromJson(
      jsonDecode(jsonEncode(draft.pricing)),
    );
    expect(draft.quote()!.lines, q.lines);
    final (stock, bill) = draft.post(book, InvoiceBook(), b);
    expect(bill.total, 362000);
    expect(bill.lines.map((l) => stock.item(l.itemId).lotSaleNet), [
      53000,
      97000,
    ]);
    expect(book.items.any((i) => i.lot.startsWith('PRICE-')), isFalse);
  });
  test('Unit rounding never loses charges from the saved invoice', () {
    final book = StockBook.demo(), invoices = InvoiceBook();
    final draft = ReceiptDraft.parse(
      'Invoice: A1\nVM9-A2-12 | Powder | 1000 | L1 | 2030-01-01 | 100',
      book,
      b,
    );
    draft.pricing.enabled = true;
    draft.pricing.charges[0] = '400';
    draft.rows.single.salePrice = '125';
    final (_, bill) = draft.post(book, invoices, b);
    expect(bill.total, 100400);
    expect(bill.lines.single.receiptUnitCost, 100.4);
    final saved = InvoiceBook.fromJson(jsonDecode(jsonEncode(invoices)));
    expect(saved.incoming(b).single.total, 100400);
  });
  test('One manually priced lot does not change an unpriced sibling', () {
    final book = StockBook.demo();
    final draft = ReceiptDraft.parse(
      'Invoice: A2\nVM9-A2-12 | Powder | 1 | L1 | 2030-01-01 | 100\n'
      'VM9-A2-12 | Powder | 1 | L2 | 2030-01-01 | 200',
      book,
      b,
    );
    final prior = book.variants
        .singleWhere((v) => v.ref == 'VM9-A2-12')
        .salePrice;
    draft.rows.first.salePrice = '345';
    final (stock, bill) = draft.post(book, InvoiceBook(), b);
    expect(stock.item(bill.lines.first.itemId).lotSaleNet, 345);
    final sibling = stock.item(bill.lines.last.itemId);
    expect(sibling.lotSaleNet ?? sibling.spec.salePrice, prior);
  });
  test('Remainder is allocated once and an unpriced line has no share', () {
    final p = InvoicePricing()..enabled = true;
    p.charges[0] = '101';
    final q = p.calculate([
      for (final n in ['1', '1', '1', '0']) (quantity: '1', price: n),
    ]);
    expect(q.lines.map((l) => l.allocated), [34, 34, 33, 0]);
    expect(q.lines.fold<int>(0, (s, l) => s + l.total), q.goods + q.extras);
    expect(
      () => p.calculate([(quantity: '2', price: '0')]),
      throwsA(isA<PricingIssue>()),
    );
  });
  test('Currency from the invoice line and OCR is retained for review', () {
    final book = StockBook.demo();
    final d = ReceiptDraft.parse(
      'VM9-A2-12 | Powder | 3 | XX | 2030-01-01 | €3,50',
      book,
      b,
    );
    expect(d.pricing.currency, 'EUR');
    expect(d.rows.single.invoicePrice, '3.50');
    expect(d.rows.single.price, isEmpty);
    final missingCurrency = ReceiptDraft.parse(
      'VM9-A2-12 | Powder | 3 | XX | 2030-01-01 | 350',
      book,
      b,
      raw: 'VM9-A2-12 Powder 3 XX 2030-01-01 €350',
    );
    expect(missingCurrency.pricing.currency, 'EUR');
    expect(missingCurrency.rows.single.price, isEmpty);
    final conflict = ReceiptDraft.parse(
      input.replaceFirst('25.00', 'EUR 25.00'),
      book,
      b,
    );
    expect(conflict.rows.every((r) => r.needsReview), isTrue);
    expect(conflict.pricing.currency, isEmpty);
    expect(conflict.rows.every((r) => r.price.isEmpty), isTrue);
  });
  test(
    'Rejects invalid costs and quantities without relabelling foreign prices',
    () {
      final p = InvoicePricing()..enabled = true;
      for (final wrong in ['', '-1', '1e4', '1.99.5', '99999999999', 'NaN']) {
        expect(
          () => p.calculate([(quantity: '1', price: wrong)]),
          throwsA(isA<PricingIssue>()),
        );
      }
      expect(
        () => p.calculate([(quantity: '0', price: '25')]),
        throwsA(isA<PricingIssue>()),
      );
      p.charges[1] = '-50';
      expect(
        () => p.calculate([(quantity: '2', price: '100')]),
        throwsA(isA<PricingIssue>()),
      );
    },
  );
}
