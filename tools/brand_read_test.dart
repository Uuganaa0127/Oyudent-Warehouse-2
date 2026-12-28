import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

void main() {
  test('Read production brand coverage', () async {
    final session = await loginOyudent(
      Platform.environment['W2_USER']!,
      Platform.environment['W2_PASSWORD']!,
    );
    final api = WarehouseApi(session.token);
    final directory = ConnectedWarehouse(api);
    for (final b in await directory.branchChoices()) {
      final refs = await api.referenceList(b.id, 'PRODUCT_MANUFACTURER');
      final partners = await api.partners(b.id);
      final products = await api.products(b.id);
      Set<String> names(List<WarehouseApiRow> rows, String field) => rows
          .map((r) => r[field]?.toString().trim().toLowerCase() ?? '')
          .where((s) => s.isNotEmpty)
          .toSet();
      final r = names(refs, 'name'),
          p = names(partners, 'name'),
          s = names(products, 'supplier_name');
      final units = await api.referenceList(b.id, 'PRODUCT_UNIT');
      final short = await api.refs(b.id, 'PRODUCT_UNIT');
      final variants = await api.variants(b.id);
      final counts = await api.counts(b.id);
      final live = await directory.load(b.branch, b.id);
      final brands = live.directoryRows('manufacturer', refs);
      final measures = live.directoryRows('unit', units);
      expect(names(brands, 'name'), {...r, ...p, ...s});
      expect(
        names(measures, 'name'),
        containsAll(names(variants, 'unit_name')),
      );
      for (final warehouse in live.locations.warehouses(b.branch)) {
        final plan = live.locations.layout(b.branch, live.book, warehouse);
        final scene = plan.columnView();
        expect(scene.codes, unorderedEquals(plan.codes));
        if (plan.codes.contains('C-1-1') && plan.codes.contains('C-1-3')) {
          expect(scene.rackFor('C-1-3'), 'C-1-1');
          stdout.writeln('3D C-1 columns=${scene.levelCodes("C-1-1")}');
        }
      }
      stdout.writeln(
        'Displayed brands/suppliers=${brands.length} units=${measures.length}',
      );
      stdout.writeln(
        'units=${units.length}, dropdown=${short.length}, variants=${names(variants, "unit_name").length}, missing=${names(variants, "unit_name").difference(names(units, "name")).length}, counts=${counts.length}, access=${session.access["roleCode"] == "SUPER_ADMIN"}',
      );
      final loc = await api.locations(b.id);
      stdout.writeln(
        '${b.name} records=${refs.length} unique=${r.length} partners=${partners.length} distinct=${p.length} products=${products.length} suppliers=${s.length} overlap=${r.intersection(p).length} union=${{...r, ...p, ...s}.length} supplierOnly=${s.difference(p).length} codes=${names(loc, "code").where((x) => x.startsWith("c-1-")).take(12).toList()}',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
