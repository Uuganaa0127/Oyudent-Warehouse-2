import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_art.dart';

import 'connected_home_test.dart' show fixture, success, user;

void main() {
  test('Directory orders shelf and section numbers numerically', () {
    final directory = Locations();
    final book = StockBook.empty();
    for (final code in ['O-10-2-1', 'O-2-10-1', 'O-2-2-1']) {
      directory.addShelf(Branch.oyudent, book, Locations.main, code);
    }
    expect(directory.shelves(Branch.oyudent, book), [
      'O-2-2-1',
      'O-2-10-1',
      'O-10-2-1',
    ]);
  });

  test('A rack groups levels by branch, warehouse and shelf', () {
    final names = [
      'C-1-1-2',
      'C-1-1-1',
      'C-1-2-1',
      'C-2-1-1',
      'O-1-1-1',
      'C-1-1',
      'BOX',
    ];
    final plan = WarehousePlan.arranged(names);
    expect(plan.positions, hasLength(6));
    final scene = WarehousePlan.fromJson(plan.toJson()).columnView();
    expect(scene.codes, unorderedEquals(names));
    expect(scene.rackFor('C-1-1-2'), 'C-1-1-1');
    expect(scene.rackTitle('C-1-1-1'), 'C-1-1');
    expect(scene.hasColumns('C-1-1-1'), isFalse);
    expect(scene.hasColumns('C-1-1'), isTrue);
    expect(scene.levelCodes('C-1-1-1'), ['C-1-1-1', 'C-1-1-2']);
    for (final name in names.skip(2)) {
      expect(scene.rackFor(name), name);
    }
    expect(ShelfAddress.parse('o-12-23-4')?.code, 'O-12-23-4');
    expect(ShelfAddress.parse('C-1-0-1'), isNull);
    expect(ShelfAddress.parse('C-1-1'), isNull);
  });

  test('Gaps in existing levels stay empty and do not move saved cells', () {
    final plan = WarehousePlan.arranged(['O-1-7-1', 'O-1-7-2', 'O-1-7-3'])
      ..sync(['O-1-7-1', 'O-1-7-3']);
    final saved = jsonEncode(plan.toJson());
    final scene = plan.columnView();
    expect(scene.positions, hasLength(1));
    expect(scene.tiers('O-1-7-1'), 3);
    expect(scene.addressAt('O-1-7-1', 2), isNull);
    expect(scene.addressAt('O-1-7-1', 3), 'O-1-7-3');
    expect(scene.codes, ['O-1-7-1', 'O-1-7-3']);
    expect(plan.codes, unorderedEquals(scene.codes));
    expect(jsonEncode(plan.toJson()), saved);
  });

  testWidgets('Printed numbers never replace API warehouse or shelf IDs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1360, 970);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final posts = <http.Request>[];
    final puts = <http.Request>[];
    final w = Workspace(
      StockBook.empty(),
      apiClient: MockClient((r) async {
        if (r.method == 'POST') {
          posts.add(r);
          return success(true);
        }
        if (r.method == 'PUT') {
          puts.add(r);
          return success({'version': 1});
        }
        final response = fixture(r);
        if (!r.url.path.endsWith('/warehouse/locations')) return response;
        final data = jsonDecode(response.body)['data'];
        final site = data['warehouses'].single;
        site['layout_version'] = puts.length;
        if (puts.isNotEmpty) {
          site['layout'] = jsonDecode(puts.single.body)['layout'];
        }
        for (var i = 0; i < posts.length; i++) {
          data['locations'].add({
            'id': 100 + i,
            'warehouse_id': 2,
            'code': jsonDecode(posts[i].body)['code'],
          });
        }
        return success(data);
      }),
    )..enter(account: user('numbered-shelf'));
    await tester.pumpWidget(WarehouseApp(model: w));
    await tester.pumpAndSettle();
    Finder key(String name) => find.byKey(ValueKey(name));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Warehouses'));
    await tap(key('shelf-code-guide'));
    expect(find.text('C · Centech'), findsOneWidget);
    expect(find.text('O · Oyudent'), findsOneWidget);
    await tap(find.text('Close'));
    await tap(find.text('Add shelf'));
    await tester.enterText(key('warehouse-number'), '7');
    await tester.enterText(key('location-name'), '12');
    await tester.pumpAndSettle();
    expect(find.text('O-7-12-3'), findsOneWidget);
    await tap(key('location-save'));
    expect(posts, hasLength(3));
    for (var i = 0; i < posts.length; i++) {
      expect(posts[i].url.queryParameters['branch_id'], '12');
      expect(jsonDecode(posts[i].body), {
        'kind': 'save',
        'warehouse_id': '2',
        'code': 'O-7-12-${i + 1}',
      });
    }
    expect(puts.single.url.path, endsWith('/warehouse/2/layout'));
    final layout = jsonDecode(puts.single.body)['layout'];
    expect(layout['shelf_ids'], {
      'O-1-1': '31',
      'O-7-12-1': '100',
      'O-7-12-2': '101',
      'O-7-12-3': '102',
    });
    expect(w.items.single.shelf, 'O-1-1');
    await tap(find.text('Add shelf'));
    expect(find.text('O-7-1-1'), findsOneWidget);
    await tester.enterText(key('location-name'), '12');
    await tap(key('location-save'));
    expect(find.text('Shelf code already used in this branch'), findsOneWidget);
    expect(posts, hasLength(3));
    expect(tester.takeException(), isNull);
  });
}
