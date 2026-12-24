import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

http.Response ok(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'success', 'data': data})),
  200,
);

Finder key(String name) => find.byKey(ValueKey(name));

Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder.first);
  await t.pumpAndSettle();
  await t.tap(finder.first);
  await t.pumpAndSettle();
}

class DirectoryFixture {
  final reads = <Uri>[];
  final writes = <http.Request>[];
  final groups = <String, List<Map<String, dynamic>>>{
    'COUNTRY': [
      {
        'id': 1,
        'name': 'Mongolia',
        'code': '51e96c86-dc22-420f-89e5-6362824ca44d',
        'created_at': '2025-05-24T17:41:58Z',
      },
      {'id': 2, 'name': 'Other branch', 'branch_id': '02'},
    ],
    'PRODUCT_MANUFACTURER': [
      {
        'id': 31,
        'code': 'A',
        'name': 'Same maker',
        'additional_name': 'One',
        'additional': 'x',
      },
      {
        'id': 32,
        'code': 'B',
        'name': 'Same maker',
        'additionalName': 'Two',
        'additional': 'y',
      },
      {'id': 33, 'code': 'B', 'name': 'Duplicate code'},
      {'name': 'Read-only maker'},
    ],
    'PRODUCT_CATEGORY': [
      {
        'id': 14,
        'name': 'Burs',
        'additional': 'A',
        'additional_name': 'Dental',
        'created_at': '2025-03-17',
      },
      {
        'id': 15,
        'name': 'Burs',
        'additional': 'B',
        'additionalName': 'New parent',
      },
    ],
    'PRODUCT_COLOR': [
      {'id': '0009', 'name': 'Current color', 'code': 'CR'},
    ],
    'PRODUCT_UNIT': [
      {'id': 48, 'name': 'Current unit'},
    ],
  };
  bool fail = false;
  Completer<http.Response>? waitForSize;

  Future<http.Response> reply(http.Request r) async {
    final u = r.url;
    if (r.method != 'GET') {
      writes.add(r);
      return ok(true);
    }
    final path = u.path.replaceFirst('/admin/api/v1', '');
    if (path == '/ref-data/ref/list') {
      reads.add(u);
      final field = u.queryParameters['parent_code']!;
      if (field == 'PRODUCT_SIZE' && waitForSize != null) {
        return waitForSize!.future;
      }
      if (fail) return http.Response('server-only diagnostic', 500);
      return ok(groups[field] ?? []);
    }
    return ok(switch (path) {
      '/branch/ref' => [
        {'id': '01', 'name': 'Oyudent'},
      ],
      '/product/list' => [
        {
          'id': '9',
          'name': 'Tray',
          'supplierCode': 'S',
          'supplier_name': 'Inferred maker',
        },
      ],
      '/warehouse/locations' => {'warehouses': [], 'locations': []},
      '/partner/list' => [
        {'id': 39, 'code': 'D', 'name': 'Supplier only'},
      ],
      '/ref-data/PRODUCT_COLOR' => [
        {'code': 'old', 'name': 'Catalog color'},
      ],
      '/ref-data/PRODUCT_CATEGORY' => [
        {'code': 'old', 'name': 'Catalog category'},
      ],
      '/ref-data/PRODUCT_PARENT_CATEGORY' => [
        {'code': 'A', 'name': 'Dental'},
        {'code': 'B', 'name': 'New parent'},
      ],
      _ => [],
    });
  }

  Future<void> open(WidgetTester t, {double width = 1280}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 960);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final mock = MockClient(reply);
    addTearDown(mock.close);
    final w = Workspace(StockBook.empty(), apiClient: mock)
      ..enter(
        account: const LoginSession(
          token: 'test',
          displayName: 'Test',
          accountId: '01',
        ),
      );
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    expect(w.onlineError, isEmpty);
    reads.clear();
    if (width < 600) {
      await tap(t, find.byTooltip('Menu'));
    }
    await tap(t, find.text('Reference data'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      fonts.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await fonts.load();
  });

  testWidgets(
    'Directory uses only the seven branch-scoped reference lists and preserves raw records',
    (t) async {
      final api = DirectoryFixture();
      await api.open(t);
      expect(find.text('Mongolia'), findsOneWidget);
      expect(find.text('2025-05-24'), findsOneWidget);
      expect(find.textContaining('51e96c86'), findsNothing);
      expect(find.text('Other branch'), findsNothing);
      expect(key('reference-group-weight'), findsNothing);
      await tap(t, key('reference-group-manufacturer'));
      expect(find.text('Same maker'), findsNWidgets(2));
      expect(find.text('Duplicate code'), findsOneWidget);
      expect(find.text('Read-only maker'), findsOneWidget);
      expect(find.text('Supplier only'), findsOneWidget);
      expect(find.text('Inferred maker'), findsOneWidget);
      expect(
        t
            .widget<IconButton>(
              find
                  .byWidgetPredicate(
                    (w) => w is IconButton && w.tooltip == 'Edit',
                  )
                  .last,
            )
            .onPressed,
        isNull,
      );
      await tap(t, key('reference-group-parent'));
      expect(find.text('Dental'), findsNothing);
      await tap(t, key('reference-group-category'));
      expect(find.text('Catalog category'), findsNothing);
      expect(find.text('Burs'), findsNWidgets(2));
      await t.enterText(find.byType(TextField).last, 'new parent');
      await t.pumpAndSettle();
      expect(find.text('Burs'), findsOneWidget);
      expect(find.textContaining('2025-03-17'), findsNothing);
      await tap(t, key('reference-group-color'));
      expect(find.text('Catalog color'), findsNothing);
      expect(find.text('Current color'), findsOneWidget);
      await tap(t, key('reference-group-size'));
      await tap(t, key('reference-group-unit'));
      expect(api.reads.map((r) => r.queryParameters['parent_code']), [
        'COUNTRY',
        'PRODUCT_MANUFACTURER',
        'PRODUCT_PARENT_CATEGORY',
        'PRODUCT_CATEGORY',
        'PRODUCT_COLOR',
        'PRODUCT_SIZE',
        'PRODUCT_UNIT',
      ]);
      for (final uri in api.reads) {
        expect(uri.queryParameters, {
          'branch_id': '01',
          'parent_code': uri.queryParameters['parent_code'],
          'no_paginate': '1',
        });
      }
      expect(api.writes, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Stale responses and network errors never substitute catalog choices',
    (t) async {
      final api = DirectoryFixture();
      await api.open(t);
      api.waitForSize = Completer<http.Response>();
      await t.tap(key('reference-group-size'));
      await t.pump();
      await t.tap(key('reference-group-unit'));
      await t.pumpAndSettle();
      api.waitForSize!.complete(
        ok([
          {'id': 'a', 'name': 'Slow size'},
        ]),
      );
      await t.pumpAndSettle();
      expect(find.text('Current unit'), findsOneWidget);
      expect(find.text('Slow size'), findsNothing);
      api.fail = true;
      await tap(t, key('reference-group-color'));
      expect(find.text('Catalog color'), findsNothing);
      expect(find.text('Current unit'), findsNothing);
      expect(find.text('server-only diagnostic'), findsNothing);
      api.fail = false;
      await tap(t, find.text('Retry'));
      expect(find.text('Current color'), findsOneWidget);
      api.groups['PRODUCT_COLOR']!.clear();
      await tap(t, key('reference-reload'));
      expect(find.text('Current color'), findsNothing);
      expect(find.text('No matching values.'), findsOneWidget);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets(
    'Saving duplicate-name rows preserves exact server identity and category parent code',
    (t) async {
      final api = DirectoryFixture();
      await api.open(t);
      await tap(t, key('reference-group-category'));
      await tap(t, find.byTooltip('Edit').last);
      await tap(t, key('reference-parent'));
      await tap(t, key('option-parent-A'));
      await t.enterText(
        find.descendant(
          of: key('reference-name'),
          matching: find.byType(TextField),
        ),
        'Revision',
      );
      await tap(t, key('save-reference'));
      final req = api.writes.single;
      expect(req.method, 'POST');
      expect(req.url.path, endsWith('/ref-data/save/ref'));
      expect(req.url.queryParameters, {'branch_id': '01'});
      expect(jsonDecode(utf8.decode(req.bodyBytes)), {
        'id': 15,
        'name': 'Revision',
        'parentCode': 'PRODUCT_CATEGORY',
        'additional': 'A',
      });
      expect(api.reads.last.queryParameters['parent_code'], 'PRODUCT_CATEGORY');
      expect(t.takeException(), isNull);
    },
  );
}
