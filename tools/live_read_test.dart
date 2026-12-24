import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

void main() {
  test('Read live warehouse balances without posting stock', () async {
    final session = await loginOyudent(
      Platform.environment['W2_USER']!,
      Platform.environment['W2_PASSWORD']!,
    );
    final api = WarehouseApi(session.token);
    final directory = ConnectedWarehouse(api);
    final branches = await directory.branchChoices();
    expect(branches, isNotEmpty);
    for (final branch in branches) {
      final data = await directory.load(branch.branch, branch.id);
      final receipts = await api.receipts(branch.id);
      final counts = await api.counts(branch.id);
      final items = data.book.items;
      final expected = await api.stocks(branch.id);
      final grouped = <String, int>{};
      for (final i in items) {
        final key = data.stockId(i);
        grouped[key] = (grouped[key] ?? 0) + i.qty;
      }
      final mismatches = expected
          .where(
            (r) =>
                grouped[(r['stock_id'] ?? r['id']).toString()] !=
                num.tryParse("${r['quantity']}"),
          )
          .length;
      stdout.writeln(
        '${branch.name} stock=${expected.length} mapped=${grouped.length} differences=$mismatches receipts=${receipts.length} counts=${counts.length} warnings=${data.warnings}',
      );
      expect(data.stockAvailable && data.catalogAvailable, isTrue);
      expect(mismatches, 0);
      expect(grouped.length, expected.length);
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
