import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

import 'connected_home_test.dart' show fixture, success;

Finder _key(String id) => find.byKey(ValueKey(id));

Future<void> _tap(WidgetTester tester, String id) async {
  await tester.ensureVisible(_key(id));
  await tester.pumpAndSettle();
  await tester.tap(_key(id));
  await tester.pumpAndSettle();
}

Future<List<http.Request>> _open(
  WidgetTester tester, {
  String? missing,
  bool mn = false,
  bool stale = false,
  bool stamped = false,
  bool staleLot = false,
  List<String>? readLog,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 740);
  addTearDown(tester.view.reset);
  final writes = <http.Request>[];
  var reads = 0;
  final client = MockClient((r) async {
    if (r.method != 'GET') {
      writes.add(r);
      return success(true);
    }
    if (!r.url.path.endsWith('/warehouse/counts/review')) return fixture(r);
    final query = r.url.queryParameters;
    expect(query['branch_id'], '12');
    readLog?.add(query['id'] ?? 'all');
    if (query['id'] == null) {
      return success([
        {
          'id': 81,
          'branch_id': 12,
          'status': 'pending',
          'n': 26,
          'author': 'Saraa',
        },
      ]);
    }
    expect(query['id'], '81');
    reads++;
    final lastCount = stale && reads > 1 ? 5 : 4;
    return success([
      for (var i = 1; i <= 26; i++)
        {
          'stock_id': i,
          'report_id': 81,
          'product': 'Product $i',
          if (stamped) ...{
            'branch_id': 12,
            'status': 'pending',
            'batch': staleLot && i == 26 && reads > 1 ? 'CHANGED' : 'BATCH-$i',
            'shelf': 'A-1',
          } else
            'batch_number': 'BATCH-$i',
          if (i != 26 || missing != 'expected') 'expected': 7,
          if (i != 26 || missing != 'counted')
            'counted': i == 26 ? lastCount : 9,
          'placements': [
            {'code': 'A-1', 'expected': 3, 'counted': 4},
            {
              'code': 'A-2',
              'expected': 4,
              'counted': i == 26 ? lastCount - 4 : 5,
            },
          ],
        },
    ]);
  });
  addTearDown(client.close);
  final api = WarehouseApi('fixture', client: client);
  final stock = await ConnectedWarehouse(api).load(Branch.oyudent, '12');
  final w = Workspace(stock.book, apiClient: client)
    ..mn = mn
    ..session = LoginSession(
      token: 'fixture',
      displayName: 'Reviewer',
      accountId: 'reviewer',
      access: const {'roleCode': 'SUPER_ADMIN'},
    )
    ..branchIds = {Branch.oyudent: '12'}
    ..api = api
    ..remote = stock
    ..refs = stock.refs
    ..locations = stock.locations;
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      home: Scaffold(
        body: SingleChildScrollView(child: StockCountPage(w: w)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await _tap(tester, 'review-count-invoices');
  expect(_key('count-report-81'), findsOneWidget);
  await _tap(tester, 'count-report-81');
  return writes;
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
    'A phone reviewer approves every page of a count with one decision',
    (t) async {
      final log = <String>[];
      final writes = await _open(t, mn: true, readLog: log);
      expect(find.text('Тооллогын падаан #81'), findsOneWidget);
      expect(find.text('182'), findsOneWidget);
      expect(find.text('229'), findsOneWidget);
      expect(find.text('+47'), findsOneWidget);
      expect(find.text('Product 26'), findsNothing);
      await _tap(t, 'page-server-count-lines-81-next');
      expect(find.text('Product 26'), findsOneWidget);
      expect(find.textContaining('LOT BATCH-26'), findsOneWidget);
      expect(find.textContaining('A-2 · 4 → 0'), findsOneWidget);
      expect(find.text('Падаан батлах'), findsOneWidget);
      await _tap(t, 'approve-count');
      expect(find.text('+47'), findsNWidgets(2));
      expect(writes, isEmpty);
      await _tap(t, 'confirm-count-decision');
      expect(log, ['all', '81', '81', 'all']);
      expect(writes.single.url.path, endsWith('/warehouse/counts/decision'));
      expect(jsonDecode(writes.single.body), {
        'id': 81,
        'action': 'approved',
        'reason': '',
      });
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Go report status allows one scoped recheck for every page', (
    t,
  ) async {
    final log = <String>[];
    final writes = await _open(t, stamped: true, readLog: log);
    expect(find.textContaining('LOT BATCH-1'), findsWidgets);
    await _tap(t, 'approve-count');
    await _tap(t, 'confirm-count-decision');
    expect(log, ['all', '81', '81']);
    expect(writes.single.url.path, endsWith('/warehouse/counts/decision'));
    expect(t.takeException(), isNull);
  });

  testWidgets('Go batch changes on page two invalidate the decision', (
    t,
  ) async {
    final writes = await _open(t, stamped: true, staleLot: true);
    await _tap(t, 'approve-count');
    await _tap(t, 'confirm-count-decision');
    expect(writes, isEmpty);
    expect(_key('count-report-81'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('A change on page two cancels approval from page one', (t) async {
    final writes = await _open(t, stale: true);
    await _tap(t, 'approve-count');
    await _tap(t, 'confirm-count-decision');
    expect(writes, isEmpty);
    expect(_key('count-report-81'), findsOneWidget);
    expect(_key('approve-count'), findsNothing);
  });

  for (final field in ['expected', 'counted']) {
    testWidgets('Missing $field on page two blocks the entire count', (
      t,
    ) async {
      final writes = await _open(t, missing: field);
      expect(find.textContaining('Incomplete count report'), findsOneWidget);
      expect(_key('approve-count'), findsNothing);
      expect(_key('reject-count'), findsNothing);
      expect(writes, isEmpty);
    });
  }
}
