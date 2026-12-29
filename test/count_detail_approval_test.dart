import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'connected_home_test.dart' show fixture, success;

const _submit = '/warehouse/counts';
const _decision = '/warehouse/counts/decision';
const _receipt = '/in-invoice/';
const _locations = '/warehouse/locations';
Finder _key(String id) => find.byKey(ValueKey(id));

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target.first);
  await t.pumpAndSettle();
  await t.tap(target.first);
  await t.pumpAndSettle();
}

// The server only knows about the proposed edits through the count request.
// A decision changes on-hand quantity independently of the receipt quantity.
class _Server {
  _Server({this.receipts = 1});
  final int receipts;
  final writes = <String>[];
  final invoices = <Map<String, dynamic>>[];
  final preflightReads = <Uri>[];
  var status = 'pending';
  var goStock = false;
  var legacyStock = false;
  var flatDetailIds = false;
  var moveShelf = false;
  var duplicateShelf = false;
  var destinationCode = 'O-1-3';
  var moved = false;
  var loseMoveResponse = false;
  final shelfReads = <(String, bool)>[];
  var omitUnrelated = false;
  var hideReceipt = false;
  var failReceipt = false;
  var loseReceiptResponse = false;
  var ignoreReceiptUpdate = false;
  var failDecision = false;
  bool loseReplacementReply = false;
  var readBacks = 0;
  var activeDetailReads = 0;
  var peakPreflight = 0;
  final reportLines = <Map<String, dynamic>>[];
  final replacementLines = <Map<String, dynamic>>[];
  final decisions = <Map<String, dynamic>>[];
  var replacementRead = false;
  Map<String, dynamic>? get report => reportLines.singleOrNull;
  final stock = <String, dynamic>{
    'id': '101',
    'stock_id': '101',
    'in_invoice_id': 'R1',
    'branch_id': '12',
    'warehouse_id': '2',
    'product_id': '702',
    'variant_id': '5002',
    'product_name': 'Medical 12',
    'quantity': 4,
    'first_quantity': 8,
    'unit_cost': 250,
    'net_unit_price': 500,
    'gross_unit_price': 550,
    'batch_number': 'LOT-101',
    'expiration_date': '2030-10-20',
    'include_in_stock_report': true,
  };
  late final lots = [
    stock,
    for (var i = 2; i <= receipts; i++)
      {
        ...stock,
        'id': '20$i',
        'stock_id': '20$i',
        'in_invoice_id': 'R$i',
        'batch_number': 'LOT-20$i',
      },
  ];

  Future<http.Response> call(http.Request req) async {
    final path = req.url.path.replaceFirst('/admin/api/v1', '');
    final query = req.url.queryParameters;
    if (req.method == 'GET' && writes.isNotEmpty && invoices.isEmpty) {
      preflightReads.add(req.url);
    }
    if (path.startsWith(_submit)) expectSync(query['branch_id'], '12');
    if (req.method != 'GET') {
      expectSync(activeDetailReads, 0);
      writes.add(path);
      final payload = jsonDecode(utf8.decode(req.bodyBytes));
      expectSync(req.method, 'POST');
      switch (path) {
        case _submit:
          if (reportLines.isNotEmpty) {
            expectSync(status, 'rejected');
            if (loseReplacementReply && replacementLines.isNotEmpty) {
              expectSync(payload, replacementLines);
              return success({'id': 34});
            }
            expectSync(replacementLines, isEmpty);
            replacementLines.addAll(
              (payload as List).cast<Map<String, dynamic>>(),
            );
            if (loseReplacementReply) return http.Response('', 503);
            return success({'id': 34});
          }
          reportLines.addAll((payload as List).cast<Map<String, dynamic>>());
          return success({'id': 33});
        case _decision:
          expectSync(payload['id'], 33);
          expectSync(status, 'pending');
          decisions.add(payload);
          if (failDecision) return http.Response('', 409);
          status = payload['action'];
          if (status == 'approved') {
            for (final line in reportLines) {
              lots.singleWhere(
                (s) => s['stock_id'] == line['stock_id'],
              )['quantity'] = line['counted'];
            }
          }
          return success(true);
        case _receipt:
          expectSync(status, 'approved');
          final updated = lots.singleWhere(
            (s) => s['in_invoice_id'] == payload['id'],
          );
          invoices.add(payload);
          if (failReceipt) return http.Response('', 503);
          if (ignoreReceiptUpdate) return success({'id': 'R1'});
          for (final group in payload['list']) {
            for (final row in group['lines']) {
              if (row['stock_id'] != updated['stock_id']) continue;
              updated['batch_number'] = row['batch_number'];
              updated['first_quantity'] = row['quantity'];
              for (final field in [
                'unit_cost',
                'net_unit_price',
                'gross_unit_price',
                'expiration_date',
              ]) {
                updated[field] = group[field];
              }
            }
          }
          if (loseReceiptResponse) return http.Response('', 503);
          return success({'id': payload['id']});
        case _locations:
          expectSync(query['branch_id'], '12');
          expectSync(status, 'approved');
          expectSync(moveShelf, isTrue);
          expectSync(moved, isFalse);
          expectSync(stock['quantity'], 6);
          expectSync(stock['batch_number'], 'LOT-CHAT');
          expectSync(stock['expiration_date'], '2031-11-21 00:00');
          expectSync(payload, {
            'kind': 'move',
            'stock_id': '101',
            'from_id': null,
            'to_id': 'l3',
            'quantity': 6,
            'expected': 6,
          });
          moved = true;
          if (loseMoveResponse) return http.Response('', 503);
          return success(true);
        default:
          fail('Unexpected write to $path');
      }
    }
    switch (path) {
      case '/branch/ref':
        return success([
          {'id': 12, 'name': 'Oyudent'},
        ]);
      case '/order/get-available-stocks':
        final available = Map.of(stock);
        if (legacyStock) available.remove('in_invoice_id');
        if (goStock) {
          available['base_unit_price'] = available
              .remove('net_unit_price')
              .toString();
          available['base_price'] = available
              .remove('gross_unit_price')
              .toString();
          available['unit_price'] = 300;
          available['price'] = 330;
        }
        return success([available, ...lots.skip(1)]);
      case _locations:
        if (moveShelf) {
          expectSync(query['branch_id'], '12');
          shelfReads.add((status, moved));
        }
        return success({
          'warehouses': [
            if (duplicateShelf) {'id': '1', 'name': 'Other site'},
            {'id': '2', 'name': 'Site 12'},
          ],
          'locations': [
            if (duplicateShelf)
              {'id': 'l1', 'warehouse_id': '1', 'code': 'O-1-3'},
            if (moveShelf)
              {'id': 'l3', 'warehouse_id': '2', 'code': destinationCode},
          ],
          'rows': [
            if (moveShelf)
              {
                'stock_id': '101',
                'branch_id': '12',
                'warehouse_id': '2',
                'location_id': moved ? 'l3' : null,
                'code': moved ? destinationCode : null,
                'batch_number': stock['batch_number'],
                'expiration_date': stock['expiration_date'],
                'quantity': stock['quantity'],
                'lot_quantity': stock['quantity'],
                'qty': stock['quantity'].toString(),
                'location_quantity': stock['quantity'].toString(),
              },
          ],
        });
      case '/in-invoice/list':
        if (hideReceipt) return success([]);
        return success([
          for (var i = 1; i <= receipts; i++)
            {
              'id': 'R$i',
              'invoice_number': 'IN-$i',
              'in_invoice_date': '2026-03-03',
              'branch_id': '12',
            },
        ]);
      case '/in-invoice/stock-detail/list':
        final receipt = query['in_invoice_id'];
        if (receipt != null) {
          expectSync(lots.any((s) => s['in_invoice_id'] == receipt), isTrue);
          if (invoices.isNotEmpty) readBacks++;
          if (receipts > 1) {
            activeDetailReads++;
            if (status == 'pending' && activeDetailReads > peakPreflight) {
              peakPreflight = activeDetailReads;
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
            if (status == 'approved') expectSync(activeDetailReads, 1);
            activeDetailReads--;
          }
        }
        final details = [
          for (final lot in lots)
            if (receipt == null || lot['in_invoice_id'] == receipt) lot,
          if (!omitUnrelated && (receipt == null || receipt == 'R1'))
            {
              ...stock,
              'id': '102',
              'stock_id': '102',
              'batch_number': 'LOT-102',
              'expiration_date': '2030-11-19',
              'quantity': 2,
              'first_quantity': 12,
              'unit_cost': 120.5,
              'net_unit_price': 400,
              'gross_unit_price': 440,
              'include_in_stock_report': false,
            },
        ];
        return success(
          flatDetailIds
              ? [for (final row in details) Map.of(row)..remove('stock_id')]
              : details,
        );
      case _submit:
      case '/warehouse/counts/review':
        if (reportLines.isEmpty) return success([]);
        if (query['id'] == '34') {
          expectSync(replacementLines, isNotEmpty);
          replacementRead = true;
          return success([
            for (final line in replacementLines)
              {
                ...line,
                'report_id': 34,
                'product': 'Medical 12',
                'branch_id': '12',
                'status': 'pending',
                'batch': stock['batch_number'],
                'variant_id': stock['variant_id'],
                'warehouse_id': stock['warehouse_id'],
                'expected': line['expected'].toString(),
                'counted': line['counted'].toString(),
              },
          ]);
        }
        return success([
          if (query['id'] == null && replacementLines.isNotEmpty)
            {
              'id': 34,
              'branch_id': '12',
              'status': 'pending',
              'n': replacementLines.length,
            },
          if (query['id'] != null)
            for (final line in reportLines)
              {
                ...line,
                'report_id': 33,
                'product': 'Medical 12',
                'branch_id': '12',
                'status': status,
                if (status == 'rejected') 'reason': decisions.last['reason'],
                if (goStock) ...{
                  'batch': 'LOT-101',
                  'shelf': 'A-1',
                  'variant_id': '5002',
                  'warehouse_id': '2',
                },
              }
          else
            {
              'id': 33,
              'branch_id': '12',
              'status': status,
              if (status == 'rejected') 'reason': decisions.last['reason'],
              'n': reportLines.length,
            },
        ]);
      default:
        return fixture(req);
    }
  }

  Future<Workspace> submitAndReview(
    WidgetTester t, {
    bool stripStockId = false,
    bool approvedInAdmin = false,
    String lot = 'LOT-CHAT',
    String expiry = '2031-11-21',
    bool refreshDraft = false,
    String net = '700',
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1360, 980);
    addTearDown(t.view.reset);
    final client = MockClient(call);
    addTearDown(client.close);
    final w = Workspace(StockBook.empty(), apiClient: client)
      ..enter(
        account: LoginSession(
          token: 'test-session',
          displayName: 'Reviewer',
          accountId: 'fixture',
          access: const {'roleCode': 'SUPER_ADMIN'},
        ),
      );
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    expect(w.onlineError, isEmpty);
    expect(w.invoiceError, isEmpty);
    await _tap(t, find.text('Stock count'));
    expect(w.items, hasLength(receipts));
    for (final (i, item) in w.items.indexed) {
      await _tap(t, _key('count-item-${item.id}'));
      if (moveShelf) {
        expect(item.shelf, isEmpty);
        await _tap(t, _key('count-shelf'));
        final label = duplicateShelf ? 'O-1-3 · Site 12' : 'O-1-3';
        await _tap(t, _key('option-count-shelf-$label'));
      }
      await t.enterText(_key('count-lot'), receipts == 1 ? lot : '$lot-$i');
      await t.enterText(_key('count-expiry'), expiry);
      await t.enterText(_key('count-sale-net'), net);
      await t.enterText(_key('amount'), '6');
      await t.pumpAndSettle();
      await _tap(t, _key('confirm-operation'));
    }
    expect(writes, isEmpty);
    if (refreshDraft) {
      final before = w.counts.draft(w.branch).single;
      await _tap(t, _key('refresh-count'));
      expect(find.text('Stock refreshed.'), findsOneWidget);
      expect(w.counts.draft(w.branch).single, same(before));
      expect(writes, isEmpty);
    }
    await _tap(t, _key('finish-count'));
    await _tap(t, _key('submit-count'));
    expect(writes, [_submit]);
    expect(w.counts.draft(w.branch), isEmpty);
    expect(
      reportLines.map((line) => line['stock_id']),
      unorderedEquals(lots.map((s) => s['stock_id'])),
    );
    expect(reportLines.map((line) => line['counted']), everyElement(6));
    expect(stock['quantity'], 4);
    if (stripStockId) report!.remove('stock_id');
    if (approvedInAdmin) {
      status = 'approved';
      stock['quantity'] = report!['counted'];
    }
    await _tap(t, _key('count-history'));
    await _tap(t, _key('count-reviews'));
    await _tap(t, _key('count-report-33'));
    return w;
  }

  Future<void> approve(WidgetTester t) async {
    final oldLot = stock['batch_number'];
    preflightReads.clear();
    await _tap(t, _key('approve-count'));
    expect(writes, [_submit]);
    expect(stock['batch_number'], oldLot);
    expect(find.textContaining('IN-1 · Medical 12'), findsOneWidget);
    await _tap(t, _key('confirm-count-decision'));
  }

  Future<void> editPending(WidgetTester t) async {
    // A missing receipt must mark the actual failing line without deciding it.
    hideReceipt = true;
    await _tap(t, _key('approve-count'));
    expect(_key('count-error-101'), findsOneWidget);
    expect(_key('confirm-count-decision'), findsNothing);
    expect(writes, [_submit]);
    await _tap(t, _key('edit-count-line-101'));
    await _tap(t, _key('count-keep-receipt'));
    await t.enterText(_key('amount'), '7');
    await t.pumpAndSettle();
    await _tap(t, _key('confirm-operation'));
    expect(_key('count-keep-receipt'), findsNothing);
    expect(status, 'pending');
    expect(report!['counted'], 6);
    expect(report!['expiration_date'], '2031-11-21');
    await _tap(t, _key('replace-count'));
    expect(_key('confirm-count-replacement'), findsOneWidget);
    expect(writes, [_submit]);
    await _tap(t, _key('confirm-count-replacement'));
    expect(decisions.single['id'], 33);
    expect(decisions.single['action'], 'rejected');
    expect(decisions.single['reason'], isNotEmpty);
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
    'Approval corrects the existing receipt and refreshes the counted lot',
    (t) async {
      final server = _Server();
      final w = await server.submitAndReview(t);
      await server.approve(t);
      expect(server.writes, [_submit, _decision, _receipt]);
      expect(find.text('Oyudent  ·  Approved'), findsOneWidget);
      expect(find.textContaining('Sent for approval'), findsNothing);
      Iterable<String?> reads(String path, String key) => server.preflightReads
          .where((url) => url.path.endsWith(path))
          .map((url) => url.queryParameters[key]);
      expect(reads('/warehouse/counts/review', 'id'), ['33']);
      expect(reads('/order/list', 'id'), isEmpty);
      expect(reads('/in-invoice/list', 'id'), ['R1', 'R1']);
      expect(reads('/in-invoice/stock-detail/list', 'in_invoice_id'), [
        'R1',
        'R1',
      ]);
      expect(server.preflightReads.length, lessThanOrEqualTo(7));
      final invoice = server.invoices.single;
      expect(invoice['id'], 'R1');
      expect(invoice['branchId'], '12');
      expect(invoice['invoice_number'], 'IN-1');
      expect(invoice['in_invoice_date'], '2026-03-03');
      final groups = invoice['list'] as List;
      expect(groups, hasLength(2));
      Map group(String id) =>
          groups.singleWhere((g) => g['lines'].single['stock_id'] == id);
      final changed = group('101');
      expect(changed['unit_cost'], 250);
      expect(changed['expiration_date'], '2031-11-21 00:00');
      expect(changed['net_unit_price'], 700);
      expect(changed['gross_unit_price'], 770);
      expect(changed['lines'].single, {
        'stock_id': '101',
        'warehouse_id': '2',
        'quantity': 8,
        'batch_number': 'LOT-CHAT',
        'include_in_stock_report': true,
      });
      final other = group('102');
      expect(other['unit_cost'], 120.5);
      expect(other['expiration_date'], '2030-11-19 00:00');
      expect(other['net_unit_price'], 400);
      expect(other['gross_unit_price'], 440);
      expect(other['lines'].single, {
        'stock_id': '102',
        'warehouse_id': '2',
        'quantity': 12,
        'batch_number': 'LOT-102',
        'include_in_stock_report': false,
      });
      expect(server.readBacks, greaterThan(0));
      final refreshed = w.items.single;
      expect(refreshed.qty, 6);
      expect(refreshed.lot, 'LOT-CHAT');
      expect(refreshed.expiry, DateTime(2031, 11, 21));
      expect(w.remote!.netSalePrice(refreshed.spec, refreshed), 700);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Go stock discounts never replace the original receipt prices', (
    t,
  ) async {
    final server = _Server()..goStock = true;
    await server.submitAndReview(t);
    final note = server.report!['placements'].single['note'] as String;
    final proposal = jsonDecode(
      note.split('\n').first.substring('W2-LOT/1 '.length),
    );
    expect(proposal['before'], ['LOT-101', '2030-10-20', 500, 550]);
    await server.approve(t);
    expect(server.writes, [_submit, _decision, _receipt]);
    expect(server.stock['net_unit_price'], 700);
    expect(server.stock['gross_unit_price'], 770);
    expect(t.takeException(), isNull);
  });

  testWidgets('A missing known receipt line blocks approval before any write', (
    t,
  ) async {
    final server = _Server();
    final w = await server.submitAndReview(t);
    expect(w.invoices.incoming(w.branch).single.lines, hasLength(2));
    server.omitUnrelated = true;
    await _tap(t, _key('approve-count'));
    expect(_key('confirm-count-decision'), findsNothing);
    expect(server.writes, [_submit]);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Edit request replaces only the pending count and keeps the original receipt',
    (t) async {
      final server = _Server()..moveShelf = true;
      final w = await server.submitAndReview(t);
      final originalStock = Map.of(server.stock);
      final originalReport = jsonEncode(server.reportLines);
      w.saveDraft('count:${w.branch.name}:unrelated', {'amount': '99'});
      w.saveDraft('count:${w.branch.name}:101', {'amount': '40'});
      final drafts = jsonEncode(w.drafts);
      final counts = jsonEncode(w.counts.toJson());

      await server.editPending(t);

      expect(server.writes, [_submit, _decision, _submit]);
      expect(server.status, 'rejected');
      expect(jsonEncode(server.reportLines), originalReport);
      expect(server.replacementRead, isTrue);
      final replacement = server.replacementLines.single;
      expect(replacement['stock_id'], '101');
      expect(replacement['expected'], 4);
      expect(replacement['counted'], 7);
      expect(replacement['expiration_date'], '2030-10-20');
      final placement = replacement['placements'].single;
      expect(placement['location_id'], isNull);
      expect(placement['expected'], 4);
      expect(placement['counted'], 7);
      expect(placement['note'] ?? '', isNot(contains('W2-LOT/')));
      final moveNote = replacement['note'] as String;
      expect(moveNote, startsWith('W2-SHELF/1 '));
      final move = jsonDecode(moveNote.substring('W2-SHELF/1 '.length));
      expect(move['branch'], '12');
      expect(move['warehouse'], '2');
      expect(move['stock'], '101');
      expect(move['moves'].single['to'], 'l3');
      expect(move['moves'].single['quantity'], 7);
      expect(server.stock, originalStock);
      expect(server.invoices, isEmpty);
      expect(server.moved, isFalse);
      expect(w.items.single.qty, 4);
      expect(w.items.single.shelf, isEmpty);
      expect(jsonEncode(w.drafts), drafts);
      expect(jsonEncode(w.counts.toJson()), counts);
      expect(_key('edit-count-line-101'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Keep original price retains a zero net and the actual gross while changing the lot',
    (t) async {
      final server = _Server()..moveShelf = true;
      server.stock['net_unit_price'] = 0;
      server.stock['gross_unit_price'] = 4000000;
      server.stock['batch_number'] = '';
      final w = await server.submitAndReview(t, net: '1.01', lot: '1111');
      expect(find.textContaining('Check the price decrease'), findsOneWidget);
      await _tap(t, _key('edit-count-line-101'));
      await _tap(t, _key('count-keep-price'));
      expect(t.widget<TextField>(_key('count-sale-net')).controller!.text, '0');
      expect(
        t.widget<TextField>(_key('count-sale-gross')).controller!.text,
        '4000000',
      );
      expect(t.widget<TextField>(_key('count-lot')).controller!.text, '1111');
      await _tap(t, _key('confirm-operation'));
      expect(_key('approve-count'), findsNothing);
      await _tap(t, _key('replace-count'));
      await _tap(t, _key('confirm-count-replacement'));
      expect(server.writes, [_submit, _decision, _submit]);
      final updated = server.replacementLines.single;
      final note = updated['placements'].single['note'] as String;
      final change = jsonDecode(
        note.split('\n').first.substring('W2-LOT/1 '.length),
      );
      expect(change['after'], ['1111', '2031-11-21', null, null]);
      expect(change['before'], ['', '2030-10-20', 0, 4000000]);
      expect(note, isNot(contains('Sale excl. VAT:')));
      expect(updated['note'], startsWith('W2-SHELF/1 '));
      expect(
        w.drafts.keys.where((s) => s.startsWith('count-revision:')),
        isEmpty,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Cancelling the replacement and discarding edits makes no decision',
    (t) async {
      final server = _Server();
      final w = await server.submitAndReview(t);
      await _tap(t, _key('edit-count-line-101'));
      await t.enterText(_key('amount'), '7');
      await _tap(t, _key('confirm-operation'));
      await _tap(t, _key('replace-count'));
      await _tap(t, find.text('Cancel').last);
      await _tap(t, find.text('Discard edits'));
      expect(server.writes, [_submit]);
      expect(server.status, 'pending');
      expect(server.report!['counted'], 6);
      expect(_key('approve-count'), findsOneWidget);
      expect(
        w.drafts.keys.where((s) => s.startsWith('count-revision:')),
        isEmpty,
      );
    },
  );

  testWidgets(
    'A lost correction reply retries the exact payload with no second rejection',
    (t) async {
      final server = _Server()..loseReplacementReply = true;
      final w = await server.submitAndReview(t);
      await server.editPending(t);
      expect(server.status, 'rejected');
      expect(_key('approve-count'), findsNothing);
      expect(_key('edit-count-line-101'), findsNothing);
      expect(
        w.drafts.keys.where((s) => s.startsWith('count-revision:')),
        isNotEmpty,
      );
      await _tap(t, _key('replace-count'));
      await _tap(t, _key('confirm-count-replacement'));
      expect(server.writes, [_submit, _decision, _submit, _submit]);
      expect(server.decisions, hasLength(1));
      expect(server.replacementRead, isTrue);
      expect(
        w.drafts.keys.where((s) => s.startsWith('count-revision:')),
        isEmpty,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Exclude a previously counted lot, preserve the remaining count and its ID',
    (t) async {
      final server = _Server(receipts: 2);
      await server.submitAndReview(t);
      final original = jsonEncode(server.reportLines);
      await _tap(t, _key('exclude-count-line-101'));
      expect(_key('exclude-count-line-202'), findsNothing);
      expect(_key('edit-count-line-101'), findsNothing);
      expect(_key('edit-count-line-202'), findsOneWidget);
      await _tap(t, find.text('Undo'));
      expect(_key('approve-count'), findsOneWidget);
      await _tap(t, _key('exclude-count-line-101'));
      await _tap(t, _key('refresh-count-report'));
      expect(_key('edit-count-line-101'), findsNothing);
      await _tap(t, _key('replace-count'));
      expect(server.writes, [_submit]);
      await _tap(t, _key('confirm-count-replacement'));
      expect(server.writes, [_submit, _decision, _submit]);
      expect(jsonEncode(server.reportLines), original);
      expect(server.replacementLines.single['stock_id'], '202');
      expect(server.replacementLines.single['counted'], 6);
      expect(
        server.replacementLines.single['placements'],
        server.reportLines.singleWhere(
          (r) => r['stock_id'] == '202',
        )['placements'],
      );
      expect(server.replacementRead, isTrue);
      expect(server.lots.map((lot) => lot['quantity']), everyElement(4));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('A failed rejection never submits a replacement count', (
    t,
  ) async {
    final server = _Server()..failDecision = true;
    final w = await server.submitAndReview(t);
    final originalStock = Map.of(server.stock);
    final originalReport = jsonEncode(server.reportLines);

    await server.editPending(t);

    expect(server.writes, [_submit, _decision]);
    expect(server.status, 'pending');
    expect(server.replacementLines, isEmpty);
    expect(jsonEncode(server.reportLines), originalReport);
    expect(server.stock, originalStock);
    expect(server.invoices, isEmpty);
    expect(server.moved, isFalse);
    expect(w.counts.draft(w.branch), isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('Refresh keeps drafts and detects approval on another PC', (
    t,
  ) async {
    final server = _Server();
    final w = await server.submitAndReview(t, refreshDraft: true);
    expect(_key('approve-count'), findsOneWidget);
    server.status = 'approved';
    server.stock['quantity'] = server.report!['counted'];
    await _tap(t, _key('refresh-count-report'));
    expect(_key('approve-count'), findsNothing);
    await _tap(t, _key('sync-count-details'));
    await _tap(t, _key('confirm-count-decision'));
    expect(server.writes, [_submit, _receipt]);
    expect(w.items.single.lot, 'LOT-CHAT');
    expect(find.text('Count #33 synced.'), findsOneWidget);
  });

  testWidgets('Legacy stock without invoice links resolves the receipt once', (
    t,
  ) async {
    final server = _Server()..legacyStock = true;
    await server.submitAndReview(t);
    await server.approve(t);
    expect(server.writes, [_submit, _decision, _receipt]);
    final lookups = server.preflightReads.where(
      (url) =>
          url.path.endsWith('/in-invoice/stock-detail/list') &&
          url.queryParameters['in_invoice_id'] == null,
    );
    expect(lookups, hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Legacy stock resolves flat Go detail IDs and preserves other lots',
    (t) async {
      final server = _Server()
        ..legacyStock = true
        ..flatDetailIds = true;
      final w = await server.submitAndReview(t);
      final cached = w.invoices.incoming(w.branch).single;
      expect(cached.lines.map((line) => line.stockId), ['101', '102']);
      await server.approve(t);
      expect(server.writes, [_submit, _decision, _receipt]);
      final invoice = server.invoices.single;
      expect(invoice['id'], 'R1');
      expect(
        {
          for (final group in invoice['list'])
            for (final line in group['lines'])
              line['stock_id']: line['batch_number'],
        },
        {'101': 'LOT-CHAT', '102': 'LOT-102'},
      );
      expect(server.readBacks, greaterThan(0));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A count corrects the receipt before moving the approved unassigned balance',
    (t) async {
      final server = _Server()..moveShelf = true;
      final w = await server.submitAndReview(t);
      final line = server.report!;
      expect(line['note'], startsWith('W2-SHELF/1 '));
      final placement = line['placements'].single;
      expect(placement['note'], startsWith('W2-LOT/1 '));
      expect(placement, {
        'location_id': null,
        'expected': 4,
        'counted': 6,
        'note': placement['note'],
      });
      expect(server.moved, isFalse);
      expect(w.items.single.shelf, isEmpty);
      server.shelfReads.clear();
      await server.approve(t);
      expect(server.writes, [_submit, _decision, _receipt, _locations]);
      expect(
        server.shelfReads,
        containsAllInOrder([('approved', false), ('approved', true)]),
      );
      expect(server.stock['first_quantity'], 8);
      expect(server.stock['net_unit_price'], 700);
      expect(server.stock['gross_unit_price'], 770);
      final item = w.items.single;
      expect(item.qty, 6);
      expect(item.shelf, 'O-1-3');
      expect(item.lot, 'LOT-CHAT');
      expect(item.expiry, DateTime(2031, 11, 21));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Duplicate shelf codes use the destination in the stock warehouse',
    (t) async {
      final server = _Server()
        ..moveShelf = true
        ..duplicateShelf = true;
      final w = await server.submitAndReview(t);
      await server.approve(t);
      expect(server.writes, [_submit, _decision, _receipt, _locations]);
      expect(server.moved, isTrue);
      expect(w.items.single.shelf, 'O-1-3 · Site 12');
      expect(w.remote!.locationIdForItem(w.items.single), 'l3');
      expect(t.takeException(), isNull);
    },
  );

  for (final duplicateAtSubmission in [false, true]) {
    testWidgets(
      'Approval keeps the shelf ID when a duplicate code ${duplicateAtSubmission ? 'disappears' : 'appears'}',
      (t) async {
        final server = _Server()
          ..moveShelf = true
          ..duplicateShelf = duplicateAtSubmission;
        final w = await server.submitAndReview(t);
        server.duplicateShelf = !duplicateAtSubmission;
        await w.refreshOnline();
        await t.pumpAndSettle();
        final source = w.remote!;
        final oldLabel = duplicateAtSubmission ? 'O-1-3 · Site 12' : 'O-1-3';
        final newLabel = duplicateAtSubmission ? 'O-1-3' : 'O-1-3 · Site 12';
        expect(source.countShelfLabel('l3', '2', oldLabel), newLabel);
        expect(source.countShelfLabel('l3', '1', oldLabel), isNull);
        expect(source.countShelfLabel('l3', '2', 'O-1-4'), isNull);
        await server.approve(t);
        expect(server.writes, [_submit, _decision, _receipt, _locations]);
        expect(w.items.single.shelf, newLabel);
        expect(w.remote!.locationIdForItem(w.items.single), 'l3');
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('A previous move explains the conflict before approval', (
    t,
  ) async {
    final server = _Server()..moveShelf = true;
    final w = await server.submitAndReview(t);
    server.moved = true;
    await w.refreshOnline();
    await t.pumpAndSettle();
    await _tap(t, _key('approve-count'));
    expect(find.textContaining('already on O-1-3'), findsWidgets);
    expect(_key('confirm-count-decision'), findsNothing);
    expect(server.writes, [_submit]);
    expect(t.takeException(), isNull);
  });

  testWidgets('Renaming a duplicate shelf after review prevents a stale move', (
    t,
  ) async {
    final server = _Server()
      ..moveShelf = true
      ..duplicateShelf = true;
    await server.submitAndReview(t);
    server.destinationCode = 'O-1-4';
    await server.approve(t);
    expect(server.writes, [_submit, _decision, _receipt]);
    expect(server.moved, isFalse);
    expect(_key('sync-count-details'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Retry after a lost shelf response never repeats the decision, receipt or move',
    (t) async {
      final server = _Server()
        ..moveShelf = true
        ..loseMoveResponse = true;
      await server.submitAndReview(t);
      await server.approve(t);
      expect(server.moved, isTrue);
      expect(server.writes, [_submit, _decision, _receipt, _locations]);
      server.loseMoveResponse = false;
      server.shelfReads.clear();
      await _tap(t, _key('sync-count-details'));
      expect(server.shelfReads, contains(('approved', true)));
      expect(_key('confirm-count-decision'), findsNothing);
      expect(find.textContaining('already saved'), findsOneWidget);
      expect(server.writes, [_submit, _decision, _receipt, _locations]);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Five receipts overlap four preflight reads, then save serially after one decision',
    (t) async {
      final server = _Server(receipts: 5);
      await server.submitAndReview(t);
      await _tap(t, _key('approve-count'));
      expect(server.writes, [_submit]);
      expect(server.peakPreflight, 4);
      await _tap(t, _key('confirm-count-decision'));
      expect(server.writes, [_submit, _decision, ...List.filled(5, _receipt)]);
      expect(
        server.invoices.map((doc) => doc['id']),
        unorderedEquals(['R1', 'R2', 'R3', 'R4', 'R5']),
      );
      expect(
        server.lots.map((lot) => lot['batch_number']),
        everyElement(startsWith('LOT-CHAT-')),
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('An Admin-approved count syncs without a second decision', (
    t,
  ) async {
    final server = _Server();
    final w = await server.submitAndReview(t, approvedInAdmin: true);
    expect(_key('approve-count'), findsNothing);
    await _tap(t, _key('sync-count-details'));
    expect(server.writes, [_submit]);
    await _tap(t, _key('confirm-count-decision'));
    expect(server.writes, [_submit, _receipt]);
    expect(w.items.single.qty, 6);
    expect(w.items.single.lot, 'LOT-CHAT');
    expect(w.items.single.expiry, DateTime(2031, 11, 21));
    expect(server.stock['net_unit_price'], 700);
    expect(server.stock['gross_unit_price'], 770);
    expect(t.takeException(), isNull);
  });

  testWidgets('Zero sale price and cleared expiry survive approval', (t) async {
    final server = _Server();
    final w = await server.submitAndReview(t, expiry: '', net: '0');
    await server.approve(t);
    expect(server.writes, [_submit, _decision, _receipt]);
    expect(server.stock['net_unit_price'], 0);
    expect(server.stock['gross_unit_price'], 0);
    expect(server.stock['expiration_date'], isNull);
    expect(w.items.single.expiry, isNull);
    expect(w.remote!.netSalePrice(w.items.single.spec, w.items.single), 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('An empty lot receives a barcode only on approval', (t) async {
    final server = _Server();
    server.stock['batch_number'] = '';
    final w = await server.submitAndReview(
      t,
      lot: '',
      expiry: '2030-10-20',
      net: '500',
    );
    const code = 'LOT-12-101';
    expect(server.stock['batch_number'], isEmpty);
    expect(find.textContaining(code), findsWidgets);
    await server.approve(t);
    expect(server.writes, [_submit, _decision, _receipt]);
    expect(server.stock['batch_number'], code);
    expect(w.items.single.lot, code);
    expect(server.stock['unit_cost'], 250);
    expect(server.stock['net_unit_price'], 500);
    expect(server.stock['gross_unit_price'], 550);
    expect(t.takeException(), isNull);
  });

  testWidgets('Rejecting a count never edits the receipt', (t) async {
    final server = _Server();
    await server.submitAndReview(t);
    await _tap(t, _key('reject-count'));
    await t.enterText(_key('count-review-reason'), 'Please recount');
    await t.pumpAndSettle();
    await _tap(t, _key('confirm-count-decision'));
    expect(server.status, 'rejected');
    expect(server.writes, [_submit, _decision]);
    expect(server.stock['quantity'], 4);
    expect(server.stock['batch_number'], 'LOT-101');
    expect(t.takeException(), isNull);
  });

  testWidgets('A failed approval cannot write receipt changes', (t) async {
    final server = _Server()..failDecision = true;
    await server.submitAndReview(t);
    await server.approve(t);
    expect(server.status, 'pending');
    expect(server.writes, [_submit, _decision]);
    expect(server.stock['quantity'], 4);
    expect(t.takeException(), isNull);
  });

  testWidgets('A stale receipt blocks approval before any decision', (t) async {
    final server = _Server();
    await server.submitAndReview(t);
    server.stock['batch_number'] = 'CHANGED-ELSEWHERE';
    await _tap(t, _key('approve-count'));
    expect(_key('confirm-count-decision'), findsNothing);
    expect(find.textContaining('The original receipt changed'), findsOneWidget);
    expect(server.writes, [_submit]);
    expect(server.status, 'pending');
    expect(server.stock['batch_number'], 'CHANGED-ELSEWHERE');
    expect(t.takeException(), isNull);
  });

  testWidgets('A note cannot replace a missing report stock ID', (t) async {
    final server = _Server();
    await server.submitAndReview(t, stripStockId: true);
    expect(t.widget<FilledButton>(_key('approve-count')).onPressed, isNull);
    expect(_key('reject-count'), findsOneWidget);
    expect(_key('confirm-count-decision'), findsNothing);
    expect(server.writes, [_submit]);
    expect(server.status, 'pending');
    expect(t.takeException(), isNull);
  });

  testWidgets('An edited report invalidates the open confirmation', (t) async {
    final server = _Server();
    await server.submitAndReview(t);
    await _tap(t, _key('approve-count'));
    server.report!['counted'] = 15;
    await _tap(t, _key('confirm-count-decision'));
    expect(server.writes, [_submit]);
    expect(server.status, 'pending');
    expect(server.stock['quantity'], 4);
    expect(t.takeException(), isNull);
  });

  testWidgets('A success response must match the saved receipt', (t) async {
    final server = _Server()..ignoreReceiptUpdate = true;
    await server.submitAndReview(t);
    await server.approve(t);
    expect(server.writes, [_submit, _decision, _receipt]);
    expect(server.status, 'approved');
    expect(server.readBacks, greaterThan(0));
    expect(server.stock['batch_number'], 'LOT-101');
    expect(_key('sync-count-details'), findsOneWidget);
    expect(_key('approve-count'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'A lost receipt response does not cause a duplicate invoice write',
    (t) async {
      final server = _Server()..loseReceiptResponse = true;
      await server.submitAndReview(t);
      await server.approve(t);
      expect(server.status, 'approved');
      expect(server.stock['batch_number'], 'LOT-CHAT');
      server.loseReceiptResponse = false;
      await _tap(t, _key('sync-count-details'));
      expect(_key('confirm-count-decision'), findsNothing);
      expect(find.textContaining('already saved'), findsOneWidget);
      expect(server.readBacks, greaterThan(0));
      expect(server.writes, [_submit, _decision, _receipt]);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A failed receipt write can be retried without a second approval',
    (t) async {
      final server = _Server()..failReceipt = true;
      final w = await server.submitAndReview(t);
      await server.approve(t);
      expect(server.writes, [_submit, _decision, _receipt]);
      expect(server.status, 'approved');
      expect(server.stock['quantity'], 6);
      expect(server.stock['batch_number'], 'LOT-101');
      expect(_key('approve-count'), findsNothing);
      server.failReceipt = false;
      await _tap(t, _key('sync-count-details'));
      await _tap(t, _key('confirm-count-decision'));
      expect(server.writes, [_submit, _decision, _receipt, _receipt]);
      expect(server.invoices.first, server.invoices.last);
      expect(w.items.single.lot, 'LOT-CHAT');
      expect(w.items.single.qty, 6);
      expect(t.takeException(), isNull);
    },
  );
}
