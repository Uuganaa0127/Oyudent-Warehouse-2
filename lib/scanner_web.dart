import 'dart:js_interop';

const cameraSupported = true;

@JS('oyudentScanCode')
external JSPromise<JSString?> _readCode(JSBoolean mn);

@JS('oyudentCancelScan')
external void _cancel();

class ProductCamera {
  Future<String?> read({required bool mn}) async =>
      (await _readCode(mn.toJS).toDart)?.toDart;
  void cancel() => _cancel();
}
