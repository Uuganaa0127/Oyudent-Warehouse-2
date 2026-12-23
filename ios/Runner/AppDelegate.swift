import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let photoPicker = WarehousePhotoPicker()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    photoPicker.register(with: engineBridge.applicationRegistrar.messenger())
  }
}

private final class WarehousePhotoPicker: NSObject, UIDocumentPickerDelegate {
  private var pending: FlutterResult?
  private var maxCount = 4
  private var maxBytes = 12 * 1024 * 1024

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "oyudent/warehouse/photos", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, reply in
      guard call.method == "pickPhotos", let self = self else {
        reply(FlutterMethodNotImplemented)
        return
      }
      guard self.pending == nil else {
        reply(FlutterError(code: "busy", message: "A picker is already open.", details: nil))
        return
      }
      let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }
      guard let presenter = scene?.keyWindow?.rootViewController,
            presenter.presentedViewController == nil else {
        reply(FlutterError(code: "picker_error", message: "Could not open the image picker.", details: nil))
        return
      }
      if let limits = call.arguments as? [String: Int] {
        self.maxCount = limits["maxCount"] ?? 4
        self.maxBytes = limits["maxBytes"] ?? (12 * 1024 * 1024)
      }
      self.pending = reply
      let picker = UIDocumentPickerViewController(
        forOpeningContentTypes: [.jpeg, .png, .webP], asCopy: false)
      picker.allowsMultipleSelection = true
      picker.modalPresentationStyle = .fullScreen
      picker.delegate = self
      presenter.present(picker, animated: true)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let reply = pending
    pending = nil
    reply?([FlutterStandardTypedData]())
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let reply = pending else { return }
    pending = nil
    guard urls.count <= maxCount else {
      reply(FlutterError(code: "too_many", message: "Choose up to four images.", details: nil))
      return
    }
    let limit = maxBytes
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let data = try urls.map { try readWarehousePhoto(at: $0, limit: limit) }
        DispatchQueue.main.async { reply(data.map { FlutterStandardTypedData(bytes: $0) }) }
      } catch PhotoReadError.tooLarge {
        DispatchQueue.main.async {
          reply(FlutterError(code: "too_large", message: "Each image must be 12 MiB or smaller.", details: nil))
        }
      } catch {
        DispatchQueue.main.async {
          reply(FlutterError(code: "read_error", message: "Could not read the selected image.", details: nil))
        }
      }
    }
  }
}

private enum PhotoReadError: Error { case tooLarge, unavailable }

// A document provider can return a security-scoped URL outside the sandbox.
// Keep the grant only for the duration of a bounded, coordinated read.
private func readWarehousePhoto(at url: URL, limit: Int) throws -> Data {
  let scoped = url.startAccessingSecurityScopedResource()
  defer { if scoped { url.stopAccessingSecurityScopedResource() } }
  var result: Result<Data, Error> = .failure(PhotoReadError.unavailable)
  var providerError: NSError?
  NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &providerError) { location in
    result = Result {
      let file = try FileHandle(forReadingFrom: location)
      defer { try? file.close() }
      var data = Data()
      while let chunk = try file.read(upToCount: 65536), !chunk.isEmpty {
        if data.count + chunk.count > limit { throw PhotoReadError.tooLarge }
        data.append(chunk)
      }
      return data
    }
  }
  if let error = providerError { throw error }
  return try result.get()
}
