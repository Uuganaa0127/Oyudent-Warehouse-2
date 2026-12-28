import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

// Invoked only by the Go integration fixture. Never use the production host.
void main() {
  final transport = http.Client();
  testWidgets('Warehouse 2 sends shelf counts from the submit button', (
    tester,
  ) async {
    final env = Platform.environment;
    final base = Uri.parse(env['W2_LOCAL']!);
    expect(base.host, '127.0.0.1');
    final branch = env['W2_BRANCH']!;
    final expected = jsonDecode(env['W2_BEFORE']!) as Map;
    final target = jsonDecode(env['W2_TARGET']!) as Map;
    final sent = Completer<http.Response>();
    Future<http.Response> Function()? forward;
    addTearDown(transport.close);
    final client = MockClient((request) async {
      final path = request.url.path.replaceFirst(
        Uri.parse(InvoiceBook.defaultBaseUrl).path,
        '',
      );
      final url = base.replace(path: path, query: request.url.query);
      final headers = {
        'Content-Type': 'application/json',
        'X-Fixture': 'counter',
      };
      if (request.method == 'POST') {
        expect(path, '/warehouse/counts');
        expect(forward, isNull);
        forward = () =>
            transport.post(url, headers: headers, body: request.bodyBytes);
        return sent.future;
      }
      return transport.get(url, headers: headers);
    });
    addTearDown(client.close);
    final api = WarehouseApi('fixture', client: client);
    final stock = (await tester.runAsync(
      () => ConnectedWarehouse(api).load(Branch.oyudent, branch),
    ))!;
    final w = Workspace(stock.book, apiClient: client)
      ..session = LoginSession(
        token: 'fixture',
        displayName: 'Fixture',
        accountId: 'user',
        access: const {},
      )
      ..branchIds = {Branch.oyudent: branch}
      ..api = api
      ..remote = stock
      ..refs = stock.refs
      ..locations = stock.locations;

    void stage(Item i) {
      w.counts.stage(
        w,
        CountEntry(
          id: 'line-${i.id}',
          itemId: i.id,
          variantId: i.spec.id,
          name: i.name,
          ref: i.ref,
          shelf: i.shelf,
          lot: i.lot,
          expiry: i.expiry,
          price: i.price,
          minimum: i.minimum,
          previousMinimum: i.minimum,
          before: i.qty,
          movements: w.log.where((m) => m.itemId == i.id).length,
          quantity: target[i.shelf],
          note: '',
          time: DateTime.utc(2026, 12, 23),
        ),
      );
    }

    final items = w.items.where((i) => i.lot == 'LOT-A').toList();
    expect({
      for (final i in items) i.shelf: i.qty,
    }, expected..removeWhere((_, qty) => qty == 0));
    expect(w.items.singleWhere((i) => i.lot == 'LOT-B').qty, 50);
    if (target.isNotEmpty) {
      items.forEach(stage);
      final rows = w.counts.serverRows(w);
      expect(rows.single['placements'], hasLength(2));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: StockCountPage(w: w)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('submit-count'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      // Pause Flutter's fake clock while delivering the widget's HTTP request.
      expect(forward, isNotNull);
      final response = (await tester.runAsync(forward!))!;
      expect(response.statusCode, 200, reason: response.body);
      expect(jsonDecode(response.body)['data']['id'], isPositive);
      sent.complete(response);
      await tester.pumpAndSettle();
      expect(w.counts.draft(w.branch), isEmpty);
    }
  });
}
