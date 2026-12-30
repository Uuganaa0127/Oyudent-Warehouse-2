// The HTML video dialog is only used inside the web app. Windows uses
// ScanCamera directly, with no server or external browser.
const cameraSupported = false;

class ProductCamera {
  Future<String?> read({required bool mn}) async => null;
  void cancel() {}
}
