import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'catalog_flow_test.dart' show key, tap;
import 'connected_home_test.dart' show fixture, success, user;

class _Products {
  Map<String, dynamic> current = {
    'id': '702',
    'name': 'Test material',
    'mnName': 'Материал',
    'categoryCode': 'dental',
    'categoryName': 'Consumables',
    'supplierCode': 'partner',
    'supplierName': 'Brand One',
    'countryCode': 'DE',
    'code': 'ORIGINAL',
    'description': 'Original description',
    'price': 123.4,
    'costPrice': 80,
    'isShowLanding': true,
    'onSale': true,
    'totalStock': 4,
    'variants': [
      {'id': '5002', 'refNumber': 'REF-12', 'barCode': 'LOT-12'},
    ],
  };
  int reads = 0;
  final writes = <Map<String, dynamic>>[];
  bool wrongId = false,
      dropReply = false,
      delayReadBack = false,
      denied = false;

  Future<http.Response> handle(http.Request r) async {
    final path = r.url.path.replaceFirst('/admin/api/v1', '');
    if (r.method != 'GET') {
      expect(r.method, 'POST');
      expect(path, '/product/');
      expect(r.url.queryParameters['branch_id'], '12');
      final fields =
          jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      writes.add(fields);
      if (!delayReadBack) current = {...current, ...fields};
      if (dropReply) throw http.ClientException('Lost after sending');
      return success('702');
    }
    if (path == '/product/list') return success([current]);
    if (path == '/product/702') {
      reads++;
      expect(r.url.queryParameters['branch_id'], '12');
      if (denied) return http.Response('forbidden', 403);
      return success({...current, if (wrongId) 'id': 'other'});
    }
    return fixture(r);
  }

  Future<Workspace> open(WidgetTester t) async {
    final w = Workspace(StockBook.empty(), apiClient: MockClient(handle));
    w.enter(account: user('edit'));
    await _render(t, w);
    await tap(t, key('edit-product-702'));
    return w;
  }
}

Future<void> _render(WidgetTester t, Workspace w) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1320, 920);
  addTearDown(t.view.reset);
  await t.pumpWidget(WarehouseApp(model: w));
  await t.pumpAndSettle();
  await tap(t, find.text('All products'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      font.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await font.load();
  });

  testWidgets(
    'Edit on mobile updates each local variant, preserving stock and lot IDs',
    (t) async {
      final b = StockBook.empty();
      final row = b.register(
        branch: Branch.oyudent,
        name: 'Old name',
        mongolianName: 'Хуучин',
        category: 'Consumables',
        manufacturer: 'Original',
        first: const VariantInput(ref: 'REF-1', barcode: 'LOT-1', lot: 'LOT-1'),
      );
      final v2 = b.addCatalogVariant(
        product: row.product,
        input: const VariantInput(ref: 'REF-2'),
      );
      b.apply(itemId: row.id, type: ActionType.receive, quantity: 7);
      final before = jsonEncode(row.toJson());
      final w = Workspace(b);
      await _render(t, w);
      w.mn = true;
      w.changedView();
      t.view.physicalSize = const Size(320, 740);
      await t.pumpAndSettle();
      await tap(t, key('edit-product-${row.product.id}'));
      await t.enterText(key('edit-product-name'), 'New name');
      await t.enterText(key('edit-product-mnName'), 'Шинэ нэр');
      await tap(t, key('edit-product-save'));
      expect(row.product.name, 'New name');
      expect(v2.product.mongolianName, 'Шинэ нэр');
      expect(v2.product, same(row.product));
      expect(jsonEncode(row.toJson()), before);
      expect(
        StockBook.fromJson(jsonDecode(jsonEncode(b))).items.single.name,
        'New name',
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Reads the current ID then edits only shared catalog fields and verifies after a lost reply',
    (t) async {
      final server = _Products()..dropReply = true;
      final w = await server.open(t);
      expect(
        t.widget<TextField>(key('edit-product-mnName')).controller!.text,
        'Материал',
      );
      await t.enterText(key('edit-product-name'), 'New material');
      await t.enterText(key('edit-product-mnName'), 'Шинэ материал');
      await tap(t, key('edit-product-save'));
      expect(server.writes.single, {
        'id': '702',
        'name': 'New material',
        'mnName': 'Шинэ материал',
        'code': 'ORIGINAL',
        'description': 'Original description',
        'categoryCode': 'dental',
        'supplierCode': 'partner',
      });
      expect(server.reads, 3);
      expect(w.book.products.single.mongolianName, 'Шинэ материал');
      expect(w.items.single.qty, 4);
      expect(w.items.single.lot, 'B-12');
      expect(key('edit-product-save'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A concurrent edit stops the save and reload retrieves the latest name',
    (t) async {
      final server = _Products();
      await server.open(t);
      await t.enterText(key('edit-product-mnName'), 'Өөрчлөлт');
      server.current['name'] = 'POS revised';
      await tap(t, key('edit-product-save'));
      expect(server.writes, isEmpty);
      expect(find.textContaining('changed on the server'), findsOneWidget);
      await tap(t, key('edit-product-save'));
      expect(
        t.widget<TextField>(key('edit-product-name')).controller!.text,
        'POS revised',
      );
    },
  );

  testWidgets(
    'An unverified response can be checked without creating another write',
    (t) async {
      final server = _Products()..delayReadBack = true;
      final w = await server.open(t);
      await t.enterText(key('edit-product-mnName'), 'Шинэ');
      await tap(t, key('edit-product-save'));
      expect(find.text('Check again'), findsOneWidget);
      expect(server.writes, hasLength(1));
      expect(w.book.products.single.mongolianName, 'Материал');
      server.current.addAll(server.writes.single);
      await tap(t, key('edit-product-save'));
      expect(server.writes, hasLength(1));
      expect(w.book.products.single.mongolianName, 'Шинэ');
    },
  );

  testWidgets('Missing permission and wrong ID never allow a write', (t) async {
    final server = _Products()..denied = true;
    await server.open(t);
    expect(find.textContaining('product permissions'), findsOneWidget);
    server.denied = false;
    server.wrongId = true;
    await tap(t, key('edit-product-save'));
    expect(key('edit-product-mnName'), findsNothing);
    expect(server.writes, isEmpty);
    expect(t.takeException(), isNull);
  });
}
