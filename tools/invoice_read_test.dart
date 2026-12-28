import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

void main() {
  test('Check live invoices and count history without posting stock', () async {
    final session = await loginOyudent(
      Platform.environment['W2_USER']!,
      Platform.environment['W2_PASSWORD']!,
    );
    final api = WarehouseApi(session.token);
    final directory = ConnectedWarehouse(api);
    final branches = await directory.branchChoices();
    final book = InvoiceBook();
    final catalogs = {
      for (final b in branches)
        b.branch: (await directory.load(b.branch, b.id)).book,
    };
    await book.refresh(
      catalogs: catalogs,
      baseUrl: InvoiceBook.defaultBaseUrl,
      token: session.token,
      branchIds: {for (final b in branches) b.branch: b.id},
    );
    stdout.writeln('listPartial ${book.listPartial}');
    stdout.writeln('partial ${book.partial}');
    if (branches.length == 2) {
      final report = await api.internalTransfers(
        centech: branches.singleWhere((b) => b.branch.name == 'centech').name,
        oyudent: branches.singleWhere((b) => b.branch.name == 'oyudent').name,
      );
      final transfers = book.transfers(branches.first.branch);
      final seen = <String>{};
      for (final row in report) {
        final id = row['order_id'].toString();
        if (!seen.add(id)) continue;
        final detail = await api.orderDetails(row['branch_id'].toString(), id);
        final matches = transfers.where((d) => d.remoteId == id);
        stdout.writeln(
          '${detail['invoice_number']} ${detail['status_code']} matches=${matches.length}',
        );
        if (const {
          'ORDER_STATUS_RETURNED',
          'ORDER_STATUS_CANCELLED',
          'ORDER_STATUS_CANCELED',
          'ORDER_STATUS_REJECTED',
          'ORDER_STATUS_VOID',
          'ORDER_STATUS_FAILED_DELIVERY',
        }.contains(detail['status_code'])) {
          expect(matches, isEmpty);
          continue;
        }
        expect(matches, hasLength(1));
        expect(matches.single.number, detail['invoice_number']);
        final qty = (detail['items'] as List).fold<num>(
          0,
          (sum, r) => sum + num.parse(r['quantity'].toString()),
        );
        expect(matches.single.quantity, closeTo(qty, 0.00001));
      }
    }
    for (final b in branches) {
      final docs = book.incoming(b.branch);
      stdout.writeln(
        'partial docs ${docs.where((d) => d.partial).length} empty ${docs.where((d) => d.lines.isEmpty).length} transfers ${book.transfers(b.branch).map((d) => [d.number, d.quantity, d.partial])}',
      );
      final receipts = await api.receipts(b.id);
      final counts = await api.reviewCounts(b.id);
      stdout.writeln(
        '${b.name} incoming ${docs.length}/${receipts.length} transfers ${book.transfers(b.branch).length} review ${counts.length}',
      );
      for (final d in docs.where(
        (d) => ['7878', '4747', '4545'].contains(d.number),
      )) {
        stdout.writeln(
          '${d.number} ${d.supplier} ${d.lines.map((l) => [l.name, l.brand, l.quantity])}',
        );
      }
      final rows = await api.stockDetails(b.id);
      expect(
        docs.map((d) => d.remoteId).toSet(),
        receipts.map((r) => r['id']).toSet(),
      );
      stdout.writeln('count statuses ${counts.map((r) => r['status'])}');
      for (final doc in docs) {
        final header = receipts.singleWhere((r) => r['id'] == doc.remoteId);
        final number = header['in_invoice_number'] ?? header['invoice_number'];
        if (number != null) expect(doc.number, number.toString().trim());
        final original = rows
            .where((r) => r['in_invoice_id'] == doc.remoteId)
            .fold<num>(
              0,
              (sum, r) => sum + num.parse(r['first_quantity'].toString()),
            );
        expect(doc.quantity, closeTo(original, 0.00001), reason: doc.number);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
