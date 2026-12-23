import 'dart:js_interop';

const hasWebScanner = true;

@JS('oyudentScanCode')
external JSPromise<JSString?> _readCode();

Future<String?> readBrowserCode() async => (await _readCode().toDart)?.toDart;
