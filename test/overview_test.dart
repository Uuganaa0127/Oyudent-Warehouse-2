import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

Finder key(String id) => find.byKey(ValueKey(id));

Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder.first);
  await t.pumpAndSettle();
  await t.tap(finder.first);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

void tileHas(String id, String text) {
  expect(
    find.descendant(of: key('dash-$id'), matching: find.text(text)),
    findsOneWidget,
  );
}

Future<Workspace> open(WidgetTester t) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1360, 970);
  addTearDown(t.view.reset);
  final book = StockBook.empty();
  final now = DateTime.now();
  DateTime day(int delta) => DateTime(now.year, now.month, now.day + delta);
  void add(
    String name,
    String category,
    String brand,
    int quantity,
    int days, {
    Branch branch = Branch.oyudent,
  }) {
    final item = book.register(
      name: name,
      category: category,
      manufacturer: brand,
      branch: branch,
      first: VariantInput(ref: name, expiry: day(days), minimum: 5),
    );
    if (quantity > 0) {
      book.apply(
        itemId: item.id,
        type: ActionType.receive,
        quantity: quantity,
        now: day(days == 31 ? -8 : 0),
      );
    }
  }

  add('Old', 'Ceramics', 'Acme', 4, -1);
  add('Fresh', 'Instruments', ' ACME ', 8, 31);
  add('Today', 'Ceramics', 'Dent', 2, 0);
  add('Soon', 'Ceramics', 'Dent', 1, 30);
  add('Zero', 'Instruments', 'Dent', 0, -2);
  add('Other', 'Equipment', 'Centech', 56, -2, branch: Branch.centech);
  final w = Workspace(book);
  for (final id in ['open', 'closed', 'other']) {
    w.arrivals.add({
      'id': id,
      'number': id,
      'supplier': 'Supplier',
      'branch': id == 'other' ? 'centech' : 'oyudent',
      'updated': now.toIso8601String(),
      if (id == 'closed') 'closed': true,
      'rows': [
        {'description': 'Box', 'ref': '1', 'qty': id == 'open' ? '6' : '9'},
        {'description': 'Kit', 'ref': '2', 'qty': '3'},
      ],
    });
  }
  await t.pumpWidget(WarehouseApp(model: w));
  await t.pumpAndSettle();
  return w;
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
  testWidgets('Overview follows branch, delivery status and period', (t) async {
    final w = await open(t);
    tileHas('on-hand', '15');
    tileHas('on-hand', '4 products in stock');
    tileHas('low', '4');
    tileHas('expiry', '3');
    tileHas('expiry', '30 days · 1 expired');
    tileHas('incoming', '1');
    tileHas('incoming', '9 units expected');
    expect(t.widget<Text>(key('period-received')).data, '7');
    await tap(t, find.text('7 days'));
    await tap(t, find.text('14 days'));
    expect(t.widget<Text>(key('period-received')).data, '15');
    w.chooseBranch(Branch.centech);
    await t.pumpAndSettle();
    tileHas('on-hand', '56');
    tileHas('low', '0');
    tileHas('expiry', '1');
    tileHas('incoming', '12 units expected');
    expect(find.text('Old'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('Expired and zero shortcuts lead to distinct inventory subsets', (
    t,
  ) async {
    await open(t);
    await tap(t, key('dash-expired'));
    expect(find.text('Old'), findsWidgets);
    for (final name in ['Today', 'Zero', 'Soon', 'Fresh']) {
      expect(find.text(name), findsNothing);
    }
    await tap(t, find.text('Overview'));
    await tap(t, key('dash-empty'));
    expect(find.text('Zero'), findsWidgets);
    expect(find.text('Old'), findsNothing);
    await tap(t, find.text('Overview'));
    await tap(t, key('dash-expiry'));
    expect(find.textContaining('3 matching products'), findsOneWidget);
    await tap(t, find.text('Overview'));
    await tap(t, key('dash-low'));
    expect(find.textContaining('4 matching products'), findsOneWidget);
  });

  testWidgets('Stock groups filter by category or normalized manufacturer', (
    t,
  ) async {
    await open(t);
    expect(
      find.descendant(
        of: key('dash-group-0'),
        matching: find.text('Instruments'),
      ),
      findsOneWidget,
    );
    await tap(t, key('dash-group-0'));
    expect(find.text('Fresh'), findsWidgets);
    expect(find.text('Old'), findsNothing);
    expect(find.text('Zero'), findsNothing);
    await tap(t, find.text('Overview'));
    await tap(t, key('dash-group'));
    await tap(t, find.text('Brand'));
    expect(
      find.descendant(of: key('dash-group-0'), matching: find.text('80%')),
      findsOneWidget,
    );
    await tap(t, key('dash-group-0'));
    expect(find.text('Fresh'), findsWidgets);
    expect(find.text('Old'), findsWidgets);
    expect(find.text('Soon'), findsNothing);
  });

  testWidgets('Collapsing the menu preserves filters and works across widths', (
    t,
  ) async {
    await open(t);
    await tap(t, key('dash-group-0'));
    expect(find.text('Fresh'), findsWidgets);
    await tap(t, key('toggle-navigation'));
    expect(find.text('Fresh'), findsWidgets);
    expect(find.text('Old'), findsNothing);
    expect(find.text('Overview'), findsNothing);
    await tap(t, find.byTooltip('Overview'));
    tileHas('on-hand', '15');
    for (final width in [930.0, 1000.0, 1120.0, 1280.0]) {
      t.view.physicalSize = Size(width, 780);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await tap(t, key('toggle-navigation'));
      expect(find.text('Overview'), findsOneWidget);
      await tap(t, key('toggle-navigation'));
    }
    t.view.physicalSize = const Size(390, 830);
    await t.pumpAndSettle();
    expect(key('toggle-navigation'), findsNothing);
    await tap(t, find.byTooltip('Menu'));
    expect(find.text('Warehouses'), findsOneWidget);
  });

  testWidgets('The stock ring includes groups outside the first four', (
    t,
  ) async {
    final w = await open(t);
    for (final brand in ['A', 'B', 'C', 'D']) {
      final item = w.book.register(
        name: 'Test $brand',
        category: 'Instruments',
        manufacturer: brand,
        branch: w.branch,
        first: VariantInput(ref: brand),
      );
      w.book.apply(itemId: item.id, type: ActionType.receive, quantity: 1);
    }
    w.commit();
    await t.pumpAndSettle();
    await tap(t, key('dash-group'));
    await tap(t, find.text('Brand'));
    tileHas('on-hand', '19');
    tileHas('group-4', 'Other');
    tileHas('group-4', '2');
    tileHas('group-4', '11%');
    await tap(t, key('dash-group-4'));
    expect(find.text('Warehouse overview'), findsOneWidget);
  });

  testWidgets('Overview actions open invoice pricing and the count session', (
    t,
  ) async {
    await open(t);
    await tap(t, find.text('Count stock'));
    expect(find.text('Count session'), findsOneWidget);
    await tap(t, find.text('Overview'));
    await tap(t, find.text('Add incoming invoice'));
    expect(key('invoice-pricing-switch'), findsOneWidget);
  });
}
