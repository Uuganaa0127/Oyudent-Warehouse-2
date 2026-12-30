import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart'
    show Workspace, ProductScanButton, appTheme;
import 'package:oyudent_warehouse/barcode128.dart' show QrLabel;
import 'package:oyudent_warehouse/stock.dart';

final input = find.byKey(const ValueKey('product-scan-input'));
final apply = find.byKey(const ValueKey('product-scan-apply'));

Future<void> open(
  WidgetTester t,
  Workspace w,
  List<String> seen, {
  bool live = false,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = live ? const Size(1100, 820) : const Size(360, 680);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      home: Scaffold(
        body: ProductScanButton(w: w, onCode: seen.add),
      ),
    ),
  );
  await t.tap(find.byType(ProductScanButton));
  if (live) {
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
  } else {
    await t.pumpAndSettle();
  }
  expect(t.widget<TextField>(input).focusNode!.hasFocus, isTrue);
}

const _camera = {'id': 'usb-camera', 'name': 'USB camera'};
const _scanner = MethodChannel('oyudent/scanner');

void _mockScanner(
  WidgetTester t,
  Future<Object?> Function(MethodCall) handler,
) {
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_scanner, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(_scanner, null));
}

// Draw the same QR modules that Warehouse prints, directly into a camera frame.
Map<String, Object> _frame(String value) {
  const w = 640, h = 360, pitch = 7;
  final qr = QrLabel(value);
  final left = (w - qr.modules * pitch) ~/ 2;
  final top = (h - qr.modules * pitch) ~/ 2;
  final bytes = Uint8List(w * h)..fillRange(0, w * h, 240);
  for (final (x, y) in qr.dark) {
    for (var dy = 0; dy < pitch; dy++) {
      final offset = (top + y * pitch + dy) * w + left + x * pitch;
      bytes.fillRange(offset, offset + pitch, 16);
    }
  }
  return {'width': w, 'height': h, 'bytes': bytes};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('USB reader + Enter preserves leading zeroes and submits once', (
    t,
  ) async {
    final codes = <String>[];
    await open(t, Workspace(StockBook.empty()), codes);
    expect(find.text('Scan QR or lot number'), findsOneWidget);
    await t.enterText(input, '  0012345  ');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(codes, ['0012345']);
    expect(input, findsNothing);
  });

  testWidgets('Mongolian scan dialog validates input and cancels safely', (
    t,
  ) async {
    final codes = <String>[];
    await open(t, Workspace(StockBook.empty())..mn = true, codes);
    expect(find.text('QR эсвэл цувралын дугаар уншуулах'), findsOneWidget);
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(find.text('Нэг код оруулна уу.'), findsOneWidget);
    await t.enterText(input, 'LOT-12');
    await t.tap(find.byKey(const ValueKey('product-scan-cancel')));
    await t.pumpAndSettle();
    expect(codes, isEmpty);
    expect(input, findsNothing);
  });

  testWidgets('A scan cannot leak into another branch', (t) async {
    final codes = <String>[];
    final w = Workspace(StockBook.empty());
    await open(t, w, codes);
    w.branchIds[w.branch] = 'another-site';
    await t.enterText(input, 'REF-123');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(codes, isEmpty);
    expect(input, findsNothing);
  });

  testWidgets(
    'Two matching Warehouse QR frames submit one code and release the camera',
    (t) async {
      final codes = <String>[];
      final methods = <String>[];
      final frames = [_frame('LOT-12'), _frame('0012345'), _frame('0012345')];
      int? session;
      _mockScanner(t, (call) async {
        methods.add(call.method);
        if (call.method == 'devices') {
          return {
            'cameras': [_camera],
          };
        }
        final args = call.arguments as Map;
        if (call.method == 'start') {
          expect(args['cameraId'], 'usb-camera');
          session = args['session'] as int;
        }
        expect(args['session'], session);
        return call.method == 'frame' && frames.isNotEmpty
            ? frames.removeAt(0)
            : null;
      });
      await open(t, Workspace(StockBook.empty()), codes, live: true);
      for (var i = 0; i < 200 && !methods.contains('stop'); i++) {
        // Let the image codec and decoder isolate finish between UI pumps.
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(methods, ['devices', 'start', 'frame', 'frame', 'frame', 'stop']);
      await t.pumpAndSettle();
      expect(codes, ['0012345']);
      expect(input, findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('USB reader with Tab works while a camera is active', (t) async {
    final codes = <String>[];
    final methods = <String>[];
    _mockScanner(t, (call) async {
      methods.add(call.method);
      if (call.method == 'devices') {
        return {
          'readers': ['Scanner'],
          'cameras': [_camera],
        };
      }
      return null;
    });
    await open(t, Workspace(StockBook.empty()), codes, live: true);
    expect(methods, ['devices']);
    expect(find.text('Scanner'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('product-scan-camera')));
    await t.pump();
    expect(methods, contains('start'));
    expect(t.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    await t.enterText(input, '001-LOT');
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect(codes, ['001-LOT']);
    expect(methods.where((m) => m == 'stop'), hasLength(1));
    expect(input, findsNothing);
  });

  testWidgets(
    'Switching to the reader stops video and keeps the current input',
    (t) async {
      final codes = <String>[];
      final methods = <String>[];
      final pending = Completer<Object?>();
      _mockScanner(t, (call) async {
        methods.add(call.method);
        if (call.method == 'devices') {
          return {
            'cameras': [_camera],
          };
        }
        if (call.method == 'frame') return pending.future;
        return null;
      });
      await open(t, Workspace(StockBook.empty()), codes, live: true);
      expect(find.text('USB camera'), findsOneWidget);
      await t.enterText(input, '0004');
      await t.tap(find.byKey(const ValueKey('product-scan-stop')));
      await t.pumpAndSettle();
      expect(methods, ['devices', 'start', 'frame', 'stop']);
      // A frame in flight must not take over the keyboard field after stopping.
      pending.complete(_frame('LOT-12'));
      await t.pumpAndSettle();
      expect(find.text('USB camera'), findsNothing);
      expect(find.byKey(const ValueKey('product-scan-camera')), findsOneWidget);
      expect(t.widget<TextField>(input).focusNode!.hasFocus, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(codes, ['0004']);
      expect(methods.last, 'stop');
      expect(input, findsNothing);
    },
  );

  testWidgets('Camera permission denial leaves manual entry usable', (t) async {
    final codes = <String>[];
    final methods = <String>[];
    _mockScanner(t, (call) async {
      methods.add(call.method);
      if (call.method == 'devices') {
        return {
          'cameras': [_camera],
        };
      }
      if (call.method == 'start') throw PlatformException(code: 'permission');
      return null;
    });
    await open(t, Workspace(StockBook.empty()), codes);
    expect(methods, ['devices', 'start', 'stop']);
    expect(find.textContaining('Allow camera access'), findsOneWidget);
    await t.enterText(input, 'A-171');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(codes, ['A-171']);
    expect(t.takeException(), isNull);
  });

  testWidgets('Switch and cancel discard late camera starts', (t) async {
    final codes = <String>[];
    final pending = Completer<void>();
    final opened = <int>[], closed = <int>[];
    final cameras = <String>[];
    _mockScanner(t, (call) async {
      if (call.method == 'devices') {
        return {
          'cameras': [
            _camera,
            {'id': 'rear', 'name': 'Back camera'},
          ],
        };
      }
      final args = call.arguments as Map;
      if (call.method == 'start') {
        opened.add(args['session'] as int);
        cameras.add(args['cameraId'] as String);
        await pending.future;
      }
      if (call.method == 'stop') closed.add(args['session'] as int);
      return null;
    });
    await open(t, Workspace(StockBook.empty()), codes, live: true);
    await t.tap(find.byKey(const ValueKey('product-scan-switch')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('product-scan-cancel')));
    await t.pumpAndSettle();
    pending.complete();
    await t.pumpAndSettle();
    expect(cameras, ['usb-camera', 'rear']);
    expect(opened.toSet(), hasLength(2));
    expect(closed, opened);
    expect(codes, isEmpty);
    expect(t.takeException(), isNull);
  });
}
