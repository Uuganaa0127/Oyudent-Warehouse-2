import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/stock.dart';

const _raw = '''Invoice : INV-4058
Supplier : Oyudent Demo
ASA-0601 ASA Dental Explorer 6 A971 2028-05-11 15000
VM9-A2-12 VITA VM 9 Base Dentine 8 A974 2028-08-20 28000''';

const _header = '''Invoice: INV-4058
Supplier: Oyudent Demo
REF | PRODUCT | QTY | LOT | EXPIRY | UNIT PRICE''';
const _explorer =
    'ASA-0601 | ASA Dental Explorer | 6 | A971 | 2028-05-11 | 15000';
const _dentine =
    'VM9-A2-12 | VITA VM 9 Base Dentine | 8 | A974 | 2028-08-20 | 28000';
const _misread = 'REF | VMT9-A2-12 | 1 | A974 | 2028-08-20 | 28000';

void main() {
  const branch = Branch.oyudent;
  late StockBook stock;
  late InvoiceBook invoices;
  late Variant explorer, dentine;

  setUp(() {
    stock = StockBook.demo(now: DateTime(2026, 12, 23));
    invoices = InvoiceBook.demo(stock);
    explorer = stock.variants.singleWhere((v) => v.ref == 'ASA-0601');
    dentine = stock.variants.singleWhere((v) => v.ref == 'VM9-A2-12');
  });

  ReceiptDraft parse(String lines, {String raw = ''}) =>
      ReceiptDraft.parse('$_header\n$lines', stock, branch, raw: raw);

  void expectBlocked(ReceiptDraft draft) {
    final before = stock.toJson();
    final history = invoices.toJson();
    expect(() => draft.post(stock, invoices, branch), throwsArgumentError);
    expect(stock.toJson(), before);
    expect(invoices.toJson(), history);
  }

  group('Invoice import review', () {
    test(
      'one OCR conflict replaces one model line and requires confirmation',
      () {
        final draft = parse('$_explorer\n$_misread', raw: _raw);
        expect(draft.number, 'INV-4058');
        expect(draft.supplier, 'Oyudent Demo');
        expect(draft.rows, hasLength(2));
        expect(draft.rows.first.ref, explorer.ref);
        expect(draft.rows.first.needsReview, isFalse);
        final row = draft.rows.last;
        expect(row.ref, dentine.ref);
        expect(row.quantity, '8');
        expect(row.lot, 'A974');
        expect(row.expiry, '2028-08-20');
        expect(row.price, '28000');
        expect(row.conflict, contains('VMT9-A2-12'));
        expect(row.needsReview, isTrue);
        expectBlocked(draft);

        row.confirmed = true;
        final (posted, receipt) = draft.post(stock, invoices, branch);
        expect(receipt.lines.map((line) => line.ref), [
          explorer.ref,
          dentine.ref,
        ]);
        expect(receipt.lines.map((line) => line.quantity), [6, 8]);
        expect(receipt.total, 314000);
        expect(posted.items.singleWhere((i) => i.lot == 'A974').qty, 8);
        expect(invoices.incoming(branch, query: draft.number), hasLength(1));
      },
    );

    test('agreed rows match across order and price formatting differences', () {
      final draft = parse(
        '$_dentine\n$_explorer'.replaceFirst('28000', '28,000'),
        raw: _raw,
      );
      expect(
        draft.rows.map((row) => row.ref),
        unorderedEquals([explorer.ref, dentine.ref]),
      );
      expect(draft.rows.any((row) => row.needsReview), isFalse);
      expect(draft.total, 314000);
    });

    test('an omitted printed line is recovered and requires review', () {
      final draft = parse(_explorer, raw: _raw);
      expect(draft.rows, hasLength(2));
      final omitted = draft.rows.singleWhere((row) => row.ref == dentine.ref);
      expect(omitted.quantity, '8');
      expect(omitted.needsReview, isTrue);
      expectBlocked(draft);
    });

    test(
      'a model-only line still needs review when both printed lines match',
      () {
        final surplus = _dentine.replaceFirst('A974', 'A980');
        final draft = parse('$_explorer\n$surplus\n$_dentine', raw: _raw);
        expect(draft.rows, hasLength(3));
        final extra = draft.rows.singleWhere((row) => row.lot == 'A980');
        expect(extra.needsReview, isTrue);
        expectBlocked(draft);
        draft.rows.remove(extra);
        final (_, receipt) = draft.post(stock, invoices, branch);
        expect(receipt.lines.map((line) => line.lot), ['A971', 'A974']);
      },
    );

    test(
      'variant suggestions trim separators and preserve a leading lowercase s',
      () {
        for (final suffix in ['small', '· small', '/ small', '- small']) {
          final draft = parse('VM9-S | VITA VM 9 Base Dentine $suffix | 2');
          final row = draft.rows.single;
          expect(row.parent, same(dentine.product));
          expect(row.variantSuggestion, 'small', reason: suffix);
        }
      },
    );

    test('a known product with a new variant is distinct from an unknown product', () {
      final draft = parse(
        '''VM9-B4-12 | VITA VM 9 Base Dentine B4 | 8 | A974 | 2028-08-20 | 28000
Q-99 | New dental resin | 2 | B127 | 2028-03-11 | 7000''',
      );
      final shade = draft.rows.first;
      expect(shade.printedRef, 'VM9-B4-12');
      expect(shade.ref, isEmpty);
      expect(shade.parent, same(dentine.product));
      expect(shade.variantSuggestion, 'B4');
      expect(shade.ambiguous, isFalse);
      final unknown = draft.rows.last;
      expect(unknown.printedRef, 'Q-99');
      expect(unknown.ref, isEmpty);
      expect(unknown.parent, isNull);
      expect(unknown.ambiguous, isFalse);
      expectBlocked(draft);
    });

    test('a conflicting product name prevents automatic code selection', () {
      final draft = parse(
        _explorer.replaceFirst('ASA Dental Explorer', dentine.product.name),
      );
      final row = draft.rows.single;
      expect(row.ref, isEmpty);
      expect(row.ambiguous, isTrue);
      expectBlocked(draft);
    });
  });

  group('Scanning into a selected receipt line', () {
    test('a targeted lot scan uses that lot’s price even with older stock', () {
      final batch = stock.addLot(
        branch: branch,
        spec: dentine,
        shelf: 'B-09',
        lot: 'NEW-883',
        price: 27600,
        minimum: 3,
        expiry: DateTime(2029, 4, 2),
      );
      final target = ReceiptRow();
      final draft = ReceiptDraft()..rows.addAll([ReceiptRow(), target]);
      draft.scan(batch.lot, stock, branch, target: target);
      expect(draft.rows.first.ref, isEmpty);
      expect(target.ref, dentine.ref);
      expect(target.price, '27600');
      expect(target.quantity, '1');
      expect(target.lot, batch.lot);
      expect(target.shelf, batch.shelf);
      expect(target.minimum, '3');
      expect(target.expiry, '2029-04-02');
    });

    test(
      'resolves an unmatched line without incrementing the imported quantity',
      () {
        final line = _misread.replaceFirst(' | 1 | ', ' | 5 | ');
        final draft = parse('$_explorer\n$line');
        final target = draft.rows.last;
        final scanned = draft.scan(
          dentine.barcode,
          stock,
          branch,
          target: target,
        );
        expect(scanned, same(target));
        expect(draft.rows, hasLength(2));
        expect(draft.rows.first.quantity, '6');
        expect(target.ref, dentine.ref);
        expect(target.source, line);
        expect(target.quantity, '5');
        expect(target.price, '28000');
        expect(target.lot, 'A974');
        expect(target.expiry, '2028-08-20');
      },
    );

    test('a repeated barcode increments only the selected matching row', () {
      final draft = parse('$_explorer\n$_explorer');
      final target = draft.rows.last;
      final result = draft.scan(
        explorer.barcode,
        stock,
        branch,
        target: target,
      );
      expect(result, same(target));
      expect(draft.rows.map((row) => row.quantity), ['6', '7']);
      expect(target.lot, 'A971');
      expect(target.price, '15000');
    });

    test('a different variant, mismatched lot or stale target cannot redirect a scan', () {
      final draft = parse('$_explorer\n$_dentine');
      final target = draft.rows.last;
      final batch = stock.items.firstWhere(
        (item) =>
            item.branch == branch &&
            item.spec == dentine &&
            item.lot.isNotEmpty,
      );
      for (final code in [explorer.barcode, batch.lot]) {
        expect(
          () => draft.scan(code, stock, branch, target: target),
          throwsArgumentError,
        );
      }
      expect(
        () => draft.scan(dentine.barcode, stock, branch, target: ReceiptRow()),
        throwsArgumentError,
      );
      expect(draft.rows.map((row) => row.quantity), ['6', '8']);
      expect(target.ref, dentine.ref);
      expect(target.lot, 'A974');
    });
  });
}
