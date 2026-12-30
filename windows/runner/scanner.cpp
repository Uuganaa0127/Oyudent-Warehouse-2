#include "scanner.h"

#include <windows.h>
#include <MemoryBuffer.h>
extern "C" {
#include <hidsdi.h>
}
#include <roapi.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Capture.Frames.h>
#include <winrt/Windows.Media.Capture.h>
#include <winrt/Windows.Media.MediaProperties.h>

#include <algorithm>
#include <atomic>
#include <cstring>
#include <cwctype>
#include <mutex>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace {
using namespace winrt::Windows::Media::Capture;
using namespace winrt::Windows::Media::Capture::Frames;
using namespace winrt::Windows::Graphics::Imaging;
using winrt::Windows::Media::MediaProperties::MediaEncodingSubtypes;
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;
using Reply = std::unique_ptr<flutter::MethodResult<Value>>;

// Read only product descriptors. Never register for keyboard input or claim
// the device. A keyboard wedge can work even without an identifying name.
List ReaderNames() {
  UINT count = 0;
  if (GetRawInputDeviceList(nullptr, &count, sizeof(RAWINPUTDEVICELIST)) != 0 ||
      !count) {
    return {};
  }
  std::vector<RAWINPUTDEVICELIST> devices(count);
  const UINT found =
      GetRawInputDeviceList(devices.data(), &count, sizeof(RAWINPUTDEVICELIST));
  if (found > devices.size()) return {};
  std::set<std::wstring> names;
  for (UINT i = 0; i < found; ++i) {
    const auto& raw = devices[i];
    // Only devices that actually send keystrokes can fill the scan field.
    // HID POS report-mode and serial devices need keyboard mode enabled.
    if (raw.dwType != RIM_TYPEKEYBOARD) continue;
    std::wstring name;
    UINT size = 0;
    if (GetRawInputDeviceInfoW(raw.hDevice, RIDI_DEVICENAME, nullptr, &size) ==
            0 &&
        size > 0 && size < 32768) {
      std::vector<wchar_t> path(size + 1);
      if (GetRawInputDeviceInfoW(raw.hDevice, RIDI_DEVICENAME, path.data(),
                                 &size) != UINT_MAX) {
        // Query the OS device descriptor with no read/write access.
        const HANDLE device =
            CreateFileW(path.data(), 0, FILE_SHARE_READ | FILE_SHARE_WRITE,
                        nullptr, OPEN_EXISTING, 0, nullptr);
        if (device != INVALID_HANDLE_VALUE) {
          wchar_t label[128]{};
          const auto read = HidD_GetProductString(device, label, sizeof(label));
          CloseHandle(device);
          label[127] = 0;
          if (read) name = label;
        }
      }
    }
    std::wstring lower = name;
    for (auto& ch : lower) ch = static_cast<wchar_t>(std::towlower(ch));
    if (lower.find(L"barcode") != std::wstring::npos ||
        lower.find(L"bar code") != std::wstring::npos ||
        lower.find(L"scanner") != std::wstring::npos) {
      names.insert(name);
    }
  }
  List readers;
  for (const auto& name : names) readers.emplace_back(winrt::to_string(name));
  return readers;
}

MediaFrameSourceInfo ColorSource(const MediaFrameSourceGroup& group) {
  MediaFrameSourceInfo fallback{nullptr};
  for (const auto& info : group.SourceInfos()) {
    if (info.SourceKind() != MediaFrameSourceKind::Color) continue;
    if (info.MediaStreamType() == MediaStreamType::VideoPreview) return info;
    if (info.MediaStreamType() == MediaStreamType::VideoRecord) fallback = info;
  }
  return fallback;
}

// NV12's first plane is the full-resolution luma. Use the actual stride,
// not the pixel width, and never retain a reference to the driver's buffer.
Value Luminance(const SoftwareBitmap& bitmap) {
  const auto buffer = bitmap.LockBuffer(BitmapBufferAccessMode::Read);
  const auto plane = buffer.GetPlaneDescription(0);
  const auto reference = buffer.CreateReference();
  BYTE* bytes = nullptr;
  UINT32 capacity = 0;
  winrt::check_hresult(
      reference.as<::Windows::Foundation::IMemoryBufferByteAccess>()->GetBuffer(
          &bytes, &capacity));
  const int w = bitmap.PixelWidth(), h = bitmap.PixelHeight();
  const bool bgra = bitmap.BitmapPixelFormat() == BitmapPixelFormat::Bgra8;
  if (!bytes || w < 1 || h < 1 || w > 16384 || h > 16384 ||
      (!bgra && bitmap.BitmapPixelFormat() != BitmapPixelFormat::Nv12)) {
    throw winrt::hresult_invalid_argument();
  }
  const double scale = (std::min)({1.0, 1280.0 / w, 720.0 / h});
  const int width = (std::max)(1, static_cast<int>(w * scale));
  const int height = (std::max)(1, static_cast<int>(h * scale));
  std::vector<uint8_t> gray(static_cast<size_t>(width) * height);
  for (int y = 0; y < height; ++y) {
    const int64_t offset = plane.StartIndex +
                           static_cast<int64_t>(plane.Stride) * (y * h / height);
    if (offset < 0 || offset + w * (bgra ? 4 : 1) > static_cast<int64_t>(capacity))
      throw winrt::hresult_invalid_argument();
    auto* out = gray.data() + y * width;
    const auto* row = bytes + offset;
    if (bgra) {
      for (int x = 0; x < width; ++x) {
        const auto* pixel = row + 4 * (x * w / width);
        out[x] = static_cast<uint8_t>(
            (29 * pixel[0] + 150 * pixel[1] + 77 * pixel[2]) >> 8);
      }
    } else if (w == width) {
      std::memcpy(out, row, static_cast<size_t>(width));
    } else {
      for (int x = 0; x < width; ++x) out[x] = row[x * w / width];
    }
  }
  Map packet;
  packet.emplace(Value("width"), Value(width));
  packet.emplace(Value("height"), Value(height));
  packet.emplace(Value("bytes"), Value(std::move(gray)));
  return Value(std::move(packet));
}

// WinRT raises FrameArrived on its own thread. Keep one frame, never a
// queue. Each camera session has its own mailbox, even during a switch.
struct FrameMailbox {
  std::mutex mutex;
  std::atomic<bool> disconnected{false};
  Value latest;

  void Arrived(const MediaFrameReader& sender) noexcept {
    try {
      const auto frame = sender.TryAcquireLatestFrame();
      if (!frame) return;
      const auto video = frame.VideoMediaFrame();
      if (!video) return;
      const auto bitmap = video.SoftwareBitmap();
      if (!bitmap) return;
      auto next = Luminance(bitmap);
      std::lock_guard<std::mutex> lock(mutex);
      latest = std::move(next);
    } catch (...) {
      disconnected = true;
    }
  }

  Value Take() {
    std::lock_guard<std::mutex> lock(mutex);
    Value result = std::move(latest);
    latest = Value();
    return result;
  }
};

struct Camera {
  explicit Camera(int64_t number) : id(number) {}
  int64_t id;
  MediaCapture capture{nullptr};
  MediaFrameReader reader{nullptr};
  std::shared_ptr<FrameMailbox> frames = std::make_shared<FrameMailbox>();
  bool closed = false;

  void CheckOpen() const {
    if (closed) throw winrt::hresult_canceled();
  }

  void Close() noexcept {
    closed = true;
    const auto stream = std::exchange(reader, nullptr);
    const auto device = std::exchange(capture, nullptr);
    try {
      if (stream) stream.Close();
    } catch (...) {}
    try {
      if (device) device.Close();
    } catch (...) {}
  }

  ~Camera() { Close(); }
};

struct Scanner {
  HRESULT runtime = RoInitialize(RO_INIT_SINGLETHREADED);
  std::shared_ptr<Camera> active;

  void Stop() {
    if (active) active->Close();
    active.reset();
  }

  ~Scanner() {
    Stop();
    if (SUCCEEDED(runtime)) RoUninitialize();
  }
};

std::string CameraError(HRESULT code) {
  if (code == E_ACCESSDENIED ||
      code == HRESULT_FROM_WIN32(ERROR_ACCESS_DISABLED_BY_POLICY))
    return "permission";
  if (code == HRESULT_FROM_WIN32(ERROR_BUSY) ||
      code == HRESULT_FROM_WIN32(ERROR_SHARING_VIOLATION) ||
      code == static_cast<HRESULT>(0xc00d3704))  // Hardware already streaming.
    return "busy";
  if (code == HRESULT_FROM_WIN32(ERROR_DEVICE_NOT_CONNECTED) ||
      code == RO_E_CLOSED)
    return "disconnected";
  return "unavailable";
}

winrt::fire_and_forget Devices(std::weak_ptr<Scanner> owner, Reply reply) {
  try {
    const winrt::apartment_context ui;
    co_await winrt::resume_background();
    List cameras, readers;
    try {
      readers = ReaderNames();
    } catch (...) {}
    std::string error;
    try {
      const auto groups = co_await MediaFrameSourceGroup::FindAllAsync();
      for (const auto& group : groups) {
        if (!ColorSource(group)) continue;
        cameras.emplace_back(Map{
            {Value("id"), Value(winrt::to_string(group.Id()))},
            {Value("name"), Value(winrt::to_string(group.DisplayName()))}});
      }
    } catch (...) {
      error = CameraError(winrt::to_hresult());
    }
    co_await ui;
    if (owner.expired()) co_return;
    if (!error.empty() && readers.empty()) {
      reply->Error(error);
    } else {
      reply->Success(Value(Map{{Value("cameras"), Value(std::move(cameras))},
                               {Value("readers"), Value(std::move(readers))}}));
    }
  } catch (...) {
    // A torn-down window may no longer have a UI apartment.
  }
}

// InitializeAsync must be called from the window's STA. All awaits here
// return to it, so stop/switch can invalidate an in-flight start safely.
winrt::fire_and_forget Start(std::weak_ptr<Scanner> owner,
                             std::shared_ptr<Camera> camera,
                             std::string id, Reply reply) {
  try {
    const auto group =
        co_await MediaFrameSourceGroup::FromIdAsync(winrt::to_hstring(id));
    camera->CheckOpen();
    if (!group) throw winrt::hresult_invalid_argument();
    const auto info = ColorSource(group);
    if (!info) throw winrt::hresult_invalid_argument();

    MediaCaptureInitializationSettings settings;
    settings.SourceGroup(group);
    settings.StreamingCaptureMode(StreamingCaptureMode::Video);
    settings.SharingMode(MediaCaptureSharingMode::SharedReadOnly);
    settings.MemoryPreference(MediaCaptureMemoryPreference::Cpu);
    camera->capture = MediaCapture();
    const auto frames = camera->frames;
    camera->capture.Failed([frames](const auto&, const auto&) {
      frames->disconnected = true;
    });
    co_await camera->capture.InitializeAsync(settings);
    camera->CheckOpen();
    const auto source = camera->capture.FrameSources().Lookup(info.Id());
    // Some USB cameras cannot negotiate NV12. ARGB32 yields a BGRA8
    // SoftwareBitmap and is a more expensive but widely available fallback.
    for (int attempt = 0; attempt < 2; ++attempt) {
      const auto format = attempt == 0 ? MediaEncodingSubtypes::Nv12()
                                       : MediaEncodingSubtypes::Argb32();
      try {
        camera->reader =
            co_await camera->capture.CreateFrameReaderAsync(source, format);
        camera->CheckOpen();
        camera->reader.FrameArrived(
            [frames](const MediaFrameReader& sender, const auto&) {
              frames->Arrived(sender);
            });
        const auto status = co_await camera->reader.StartAsync();
        camera->CheckOpen();
        if (status == MediaFrameReaderStartStatus::Success) {
          reply->Success();
          co_return;
        }
      } catch (...) {
        if (camera->closed || attempt != 0) throw;
      }
      if (camera->reader) {
        camera->reader.Close();
        camera->reader = nullptr;
      }
    }
    throw winrt::hresult_error(E_FAIL);
  } catch (...) {
    if (const auto scanner = owner.lock()) {
      const auto error = camera->closed ? "disconnected"
                                        : CameraError(winrt::to_hresult());
      if (scanner->active == camera) scanner->Stop();
      reply->Error(error);
    }
  }
}
}  // namespace

std::unique_ptr<ScannerChannel> RegisterScanner(
    flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<ScannerChannel>(
      messenger, "oyudent/scanner", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([scanner = std::make_shared<Scanner>()](
                                    const auto& call, auto reply) {
    const auto& method = call.method_name();
    if (FAILED(scanner->runtime)) {
      reply->Error("unavailable");
      return;
    }
    if (method == "devices") {
      Devices(scanner, std::move(reply));
      return;
    }
    const auto* args =
        call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
    if (!args || !args->count(Value("session"))) {
      reply->Error("unavailable");
      return;
    }
    const Value& argument = args->at(Value("session"));
    if (!std::holds_alternative<int32_t>(argument) &&
        !std::holds_alternative<int64_t>(argument)) {
      reply->Error("unavailable");
      return;
    }
    const int64_t session = argument.LongValue();
    const auto& current = scanner->active;
    if (method == "start") {
      const auto entry = args->find(Value("cameraId"));
      const auto* id = entry != args->end()
                           ? std::get_if<std::string>(&entry->second) : nullptr;
      if (!id || id->empty()) {
        reply->Error("unavailable");
        return;
      }
      scanner->Stop();
      scanner->active = std::make_shared<Camera>(session);
      Start(scanner, scanner->active, *id, std::move(reply));
    } else if (method == "stop") {
      if (current && current->id == session) scanner->Stop();
      reply->Success();
    } else if (method == "frame") {
      if (!current || current->id != session || current->frames->disconnected) {
        reply->Error("disconnected");
        return;
      }
      reply->Success(current->frames->Take());
    } else {
      reply->NotImplemented();
    }
  });
  return channel;
}
