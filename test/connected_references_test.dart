import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/catalog_options.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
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
  late MockClient client;
  late List<Uri> requests;
  setUp(() {
    requests = [];
    client = MockClient((request) async {
      if (request.method != 'GET') throw StateError('unexpected write');
      final uri = request.url;
      requests.add(uri);
      final path = uri.path.replaceFirst('/admin/api/v1', '');
      final data = switch (path) {
        '/branch/ref' => [
          {'id': '001', 'name': 'Oyudent'},
        ],
        '/ref-data/PRODUCT_PARENT_CATEGORY' => [
          {'code': 'LAB', 'name': 'Laboratory'},
        ],
        '/ref-data/PRODUCT_CATEGORY' => [],
        '/ref-data/ref/list' => switch (uri.queryParameters['parent_code']) {
          'PRODUCT_CATEGORY' => {
            'items': [
              {
                'id': '1',
                'code': 'CL',
                'name': 'Clinical',
                'additional': 'retired-parent',
              },
              {
                'id': '2',
                'code': '02',
                'mnName': 'Керамик',
                'english_name': 'Ceramic',
                'additional': 'LAB',
              },
              {'id': '3', 'branch_id': '9', 'code': 'private', 'name': 'Other'},
            ],
          },
          'PRODUCT_MANUFACTURER' => [
            {'id': '12', 'name': 'Medesy', 'code': 'ref-12'},
            {'id': '15', 'name': 'Unlinked', 'code': 'ref-15'},
            {'id': '16', 'name': 'Renfert', 'code': 'RF'},
          ],
          _ => [],
        },
        '/partner/list' => {
          'rows': [
            {'id': '999', 'code': 'S-6', 'english_name': 'Medesy'},
            {'id': '998', 'code': 'S-7', 'partnerName': 'ASA Dental'},
          ],
        },
        '/product/list' => [
          {
            'id': 'p1',
            'name': 'Glaze',
            'category': {'code': '02'},
            'supplier': {'code': 'RF'},
          },
          {
            'id': 'p2',
            'name': 'Pliers',
            'categoryCode': 'CL',
            'supplierCode': 'S-6',
          },
          {
            'id': 'p3',
            'name': 'Sterilizer',
            'categoryCode': 'CL',
            'supplierCode': 'S-9',
            'supplier_name': 'Medesy',
          },
        ],
        '/warehouse/locations' => {'warehouses': [], 'locations': []},
        _ => [],
      };
      return http.Response.bytes(
        utf8.encode(jsonEncode({'status': 'success', 'data': data})),
        200,
      );
    });
    addTearDown(client.close);
  });

  test('Reference lists recover missing categories and keep partner codes separate from manufacturer IDs', () async {
    final data = await ConnectedWarehouse(WarehouseApi('test', client: client))
        .load(Branch.oyudent, '001');
    expect(data.warnings, isEmpty);
    final categories = data.refs.options('category', Branch.oyudent, data.book);
    expect(
      requests.any(
        (uri) =>
            uri.path.endsWith('/ref-data/ref/list') &&
            uri.queryParameters['no_paginate'] == '1' &&
            uri.queryParameters['parent_code'] == 'PRODUCT_CATEGORY',
      ),
      isTrue,
    );
    expect(categories, hasLength(2));
    for (final query in ['laboratory', 'ceram', 'Керам', '02']) {
      final option = searchOptions(categories, query).single;
      expect(option.title(false), 'Ceramic');
      expect(option.title(true), 'Керамик');
      expect(data.code('category', option.value), '02');
      expect(data.refs.parent(option.value, Branch.oyudent), 'Laboratory');
    }
    expect(data.book.products.first.category, 'Керамик');
    expect(data.book.products.first.manufacturer, 'Renfert');
    expect(data.code('manufacturer', 'Renfert'), 'RF');
    expect(data.code('manufacturer', 'Medesy'), 'S-6');
    expect(data.code('manufacturer', 'ASA Dental'), 'S-7');
    expect(
      data.code('manufacturer', data.book.products.last.manufacturer),
      'S-9',
    );
    expect(data.referenceData('manufacturer', 'Medesy')?['id'], '12');
    expect(data.editorChoices('manufacturer').map((v) => v.value), [
      'Medesy',
      'Unlinked',
      'Renfert',
    ]);
    expect(data.referenceData('manufacturer', 'Unlinked')?['id'], '15');
    expect(data.code('manufacturer', 'Unlinked'), isEmpty);
    expect(
      data.refs
          .options('manufacturer', Branch.oyudent, data.book)
          .map((option) => option.value),
      isNot(contains('Unlinked')),
    );
  });

  testWidgets(
    'Online registration searches by parent and supplier code. A missing parent stays editable.',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 940);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = Workspace(StockBook.empty(), apiClient: client)
        ..enter(
          account: const LoginSession(
            token: 'test',
            displayName: 'Test',
            accountId: '1',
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
      expect(model.onlineError, isEmpty, reason: requests.toString());
      expect(model.remote, isNotNull);
      await tap(find.text('All products'));
      expect(
        requests
            .where((uri) => !uri.path.endsWith('/branch/ref'))
            .map((uri) => uri.queryParameters['branch_id']),
        everyElement('001'),
      );
      await tap(find.text('Add product'));
      await tap(key('add-category'));
      await tester.enterText(key('search-category'), 'Laboratory');
      await tester.pumpAndSettle();
      await tap(key('option-category-Керамик'));
      expect(
        find.descendant(
          of: key('add-category'),
          matching: find.text('Ceramic'),
        ),
        findsOneWidget,
      );
      await tap(key('add-manufacturer'));
      await tester.enterText(key('search-manufacturer'), 'S-6');
      await tester.pumpAndSettle();
      await tap(key('option-manufacturer-Medesy'));
      expect(
        find.descendant(
          of: key('add-manufacturer'),
          matching: find.text('Medesy'),
        ),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(find.text('Reference data'));
      await tap(find.text('Category'));
      await tap(find.byTooltip('Edit'));
      expect(key('reference-parent'), findsOneWidget);
      expect(find.text('retired-parent'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
