import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart'
    show Workspace, ProductScanButton, appTheme;
import 'package:oyudent_warehouse/scanner_stub.dart';
import 'package:oyudent_warehouse/stock.dart';

final input = find.byKey(const ValueKey('product-scan-input'));
final apply = find.byKey(const ValueKey('product-scan-apply'));

Future<void> open(WidgetTester t, Workspace w, List<String> seen) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(360, 680);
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
  await t.pumpAndSettle();
  expect(t.widget<TextField>(input).focusNode!.hasFocus, isTrue);
}

// Only the in-process loopback listener is addressed by this client.
class _Loopback extends HttpOverrides {}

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

  test(
    'Desktop camera serves bundled reader only under the random local URL',
    () async {
      final ready = Completer<Uri>();
      final camera = ProductCamera(launch: (url) async => ready.complete(url));
      final result = camera.read(mn: true);
      addTearDown(camera.cancel);
      final url = await ready.future;
      expect(url.host, InternetAddress.loopbackIPv4.address);
      expect(url.path, matches(RegExp(r'^/[\w-]{32}/desktop_scan\.html$')));
      expect(url.queryParameters['lang'], 'mn');

      final client = _Loopback().createHttpClient(null)
        ..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      Future<String> request(
        String name, {
        String method = 'GET',
        String? code,
        String? origin,
        int status = 200,
      }) async {
        final req = await client.openUrl(method, url.resolve(name));
        if (code != null) {
          final bytes = utf8.encode(code);
          req.headers.set('origin', origin ?? url.origin);
          req.headers.contentType = ContentType.text;
          req.contentLength = bytes.length;
          req.add(bytes);
        }
        final response = await req.close();
        expect(response.statusCode, status, reason: name);
        final text = await utf8.decodeStream(response);
        return text;
      }

      expect(await request('desktop_scan.html'), contains('camera-dialog'));
      expect(await request('camera.css'), contains('#camera-dialog'));
      expect(await request('camera.js'), contains('BrowserMultiFormatReader'));
      expect(await request('desktop_scan.js'), contains('oyudentScanCode'));
      expect(
        await request('vendor/zxing/library-0.21.3.min.js'),
        contains('ZXing'),
      );
      await request('/desktop_scan.html', status: 404);
      await request('private', status: 404);
      await request(
        'result',
        method: 'POST',
        code: 'wrong',
        origin: 'null',
        status: 400,
      );
      await request('result', method: 'POST', code: 'X' * 4097, status: 400);
      await request('pending', method: 'HEAD', status: 204);
      await request('result', method: 'POST', code: '  001-А  ', status: 204);
      expect(await result, '001-А');
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, url.port),
        throwsA(isA<SocketException>()),
      );
    },
  );

  test('Desktop camera cancellation, expiry and launch failure release the session', () async {
    final ready = Completer<void>();
    final reader = ProductCamera(launch: (_) async => ready.complete());
    final result = reader.read(mn: false);
    await ready.future;
    reader.cancel();
    expect(await result, isNull);
    final expired = ProductCamera(launch: (_) async {}, timeout: Duration.zero);
    await expectLater(
      expired.read(mn: false),
      throwsA(isA<TimeoutException>()),
    );
    final failed = ProductCamera(
      launch: (_) async => throw StateError('Browser unavailable'),
    );
    await expectLater(failed.read(mn: false), throwsStateError);
  });
}
