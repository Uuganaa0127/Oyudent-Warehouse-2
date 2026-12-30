#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

// Use the main window's STA for the system picker. Dart reads the returned
// paths asynchronously, keeping the file contents off the Windows UI thread.
HRESULT SelectFiles(HWND owner, const COMDLG_FILTERSPEC& filter, bool multiple,
                    DWORD limit, flutter::EncodableList& paths) {
  using Microsoft::WRL::ComPtr;
  ComPtr<IFileOpenDialog> dialog;
  HRESULT hr = CoCreateInstance(__uuidof(FileOpenDialog), nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
  if (FAILED(hr)) return hr;
  FILEOPENDIALOGOPTIONS options;
  hr = dialog->GetOptions(&options);
  if (FAILED(hr)) return hr;
  hr = dialog->SetOptions(options | FOS_FORCEFILESYSTEM |
                          (multiple ? FOS_ALLOWMULTISELECT : 0) |
                          FOS_FILEMUSTEXIST | FOS_NOCHANGEDIR |
                          FOS_DONTADDTORECENT);
  if (FAILED(hr)) return hr;
  hr = dialog->SetFileTypes(1, &filter);
  if (FAILED(hr)) return hr;
  hr = dialog->Show(owner);
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return S_OK;
  if (FAILED(hr)) return hr;

  ComPtr<IShellItemArray> selected;
  hr = dialog->GetResults(&selected);
  if (FAILED(hr)) return hr;
  DWORD count = 0;
  hr = selected->GetCount(&count);
  if (FAILED(hr)) return hr;
  if (count > limit) return HRESULT_FROM_WIN32(ERROR_TOO_MANY_NAMES);
  for (DWORD i = 0; i < count; ++i) {
    ComPtr<IShellItem> item;
    hr = selected->GetItemAt(i, &item);
    if (FAILED(hr)) return hr;
    PWSTR path = nullptr;
    hr = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
    if (FAILED(hr)) return hr;
    auto utf8 = Utf8FromUtf16(path);
    CoTaskMemFree(path);
    if (utf8.empty()) return E_INVALIDARG;
    paths.emplace_back(std::move(utf8));
  }
  return S_OK;
}

void RegisterPhotoPicker(flutter::BinaryMessenger* messenger, HWND owner) {
  flutter::MethodChannel<> channel(messenger, "oyudent/warehouse/photos",
                                   &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler(
      [owner](const flutter::MethodCall<>& call,
              std::unique_ptr<flutter::MethodResult<>> result) {
        if (call.method_name() != "pickPhotos") {
          result->NotImplemented();
          return;
        }
        flutter::EncodableList paths;
        const COMDLG_FILTERSPEC images = {
            L"JPEG, PNG, WebP", L"*.jpg;*.jpeg;*.jpe;*.jfif;*.png;*.webp"};
        const HRESULT hr = SelectFiles(owner, images, true, 4, paths);
        if (hr == HRESULT_FROM_WIN32(ERROR_TOO_MANY_NAMES)) {
          result->Error("too_many", "Choose up to four images.");
        } else if (FAILED(hr)) {
          result->Error("picker_error", "Could not select an image.",
                        flutter::EncodableValue(static_cast<int32_t>(hr)));
        } else {
          result->Success(flutter::EncodableValue(std::move(paths)));
        }
      });
}

std::wstring DialogText(const std::string& text) {
  if (text.empty() || text.size() > 32768 || text.find('\0') != std::string::npos)
    return {};
  const int size = static_cast<int>(text.size());
  const int count =
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), size,
                          nullptr, 0);
  if (!count) return {};
  std::wstring wide(count, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), size,
                      wide.data(), count);
  return wide;
}

void ChooseSavePath(HWND owner, const COMDLG_FILTERSPEC& filter,
                    const std::wstring& extension, const std::wstring& title,
                    const std::wstring& name, flutter::MethodResult<>& result) {
  using Microsoft::WRL::ComPtr;
  ComPtr<IFileSaveDialog> dialog;
  HRESULT hr = CoCreateInstance(__uuidof(FileSaveDialog), nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
  if (SUCCEEDED(hr)) {
    hr = dialog->SetOptions(FOS_OVERWRITEPROMPT | FOS_FORCEFILESYSTEM |
                            FOS_STRICTFILETYPES | FOS_PATHMUSTEXIST |
                            FOS_NOCHANGEDIR | FOS_DONTADDTORECENT);
  }
  if (SUCCEEDED(hr)) hr = dialog->SetFileTypes(1, &filter);
  if (SUCCEEDED(hr) && !extension.empty())
    hr = dialog->SetDefaultExtension(extension.c_str());
  if (SUCCEEDED(hr) && !title.empty()) hr = dialog->SetTitle(title.c_str());
  if (SUCCEEDED(hr)) hr = dialog->SetFileName(name.c_str());
  if (SUCCEEDED(hr)) hr = dialog->Show(owner);
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    result.Success();
    return;
  }
  ComPtr<IShellItem> selected;
  if (SUCCEEDED(hr)) hr = dialog->GetResult(&selected);
  PWSTR path = nullptr;
  if (SUCCEEDED(hr)) hr = selected->GetDisplayName(SIGDN_FILESYSPATH, &path);
  if (FAILED(hr) || !path) {
    result.Error("save_failed", "Cannot select a file.");
    return;
  }
  const auto utf8 = Utf8FromUtf16(path);
  CoTaskMemFree(path);
  result.Success(flutter::EncodableValue(utf8));
}

void RegisterFiles(flutter::BinaryMessenger* messenger, HWND owner) {
  flutter::MethodChannel<> channel(messenger, "oyudent/warehouse/files",
                                   &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler(
      [owner](const flutter::MethodCall<>& call,
              std::unique_ptr<flutter::MethodResult<>> result) {
        const auto* args = call.arguments();
        const auto* fields = args ? std::get_if<flutter::EncodableMap>(args)
                                  : nullptr;
        if (!fields) {
          result->Error("invalid_args", "Missing dialog arguments.");
          return;
        }
        auto text = [fields](const char* key) -> std::wstring {
          const auto it = fields->find(flutter::EncodableValue(key));
          if (it == fields->end()) return {};
          const auto* value = std::get_if<std::string>(&it->second);
          return value ? DialogText(*value) : std::wstring();
        };
        const auto pattern = text("pattern");
        if (pattern.empty() || pattern.find_first_not_of(
                                  L"*.abcdefghijklmnopqrstuvwxyz0123456789;") !=
                                  std::wstring::npos) {
          result->Error("invalid_filter", "Invalid file filter.");
          return;
        }
        const COMDLG_FILTERSPEC filter = {pattern.c_str(), pattern.c_str()};
        if (call.method_name() == "open") {
          const auto it = fields->find(flutter::EncodableValue("multiple"));
          const auto* multiple = it != fields->end()
                                     ? std::get_if<bool>(&it->second)
                                     : nullptr;
          flutter::EncodableList paths;
          const HRESULT hr = SelectFiles(owner, filter, multiple && *multiple,
                                         MAXDWORD, paths);
          if (FAILED(hr)) {
            result->Error("open_failed", "Cannot select a file.");
          } else {
            result->Success(flutter::EncodableValue(std::move(paths)));
          }
        } else if (call.method_name() == "save") {
          const auto name = text("name");
          if (name.empty() || name.find_first_of(L"/\\:") != std::wstring::npos) {
            result->Error("invalid_name", "Invalid file name.");
            return;
          }
          ChooseSavePath(owner, filter, text("extension"), text("title"), name,
                         *result);
        } else {
          result->NotImplemented();
        }
      });
}

// Dart serializes the label as a self-contained HTML document. Limit these
// two native operations to a save dialog and opening the print preview.
void RegisterLabels(flutter::BinaryMessenger* messenger, HWND owner) {
  flutter::MethodChannel<> channel(messenger, "oyudent/warehouse/labels",
                                   &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler(
      [owner](const flutter::MethodCall<>& call,
              std::unique_ptr<flutter::MethodResult<>> result) {
        const auto* args = call.arguments();
        const auto* text = args ? std::get_if<std::string>(args) : nullptr;
        if (!text || text->empty() || text->size() > 131072) {
          result->Error("invalid_path", "Invalid label path.");
          return;
        }
        const auto name = DialogText(*text);
        if (name.size() < 6 || name.substr(name.size() - 5) != L".html") {
          result->Error("invalid_type", "Expected a printable HTML label.");
          return;
        }
        if (call.method_name() == "previewLabel") {
          const auto opened = ShellExecuteW(owner, L"open", name.c_str(),
                                            nullptr, nullptr, SW_SHOWNORMAL);
          if (reinterpret_cast<INT_PTR>(opened) <= 32) {
            result->Error("open_failed", "Cannot open print preview.");
          } else {
            result->Success();
          }
          return;
        }
        if (call.method_name() != "chooseLabelPath") {
          result->NotImplemented();
          return;
        }
        const COMDLG_FILTERSPEC html = {L"Printable barcode label", L"*.html"};
        ChooseSavePath(owner, html, L"html", L"", name, *result);
      });
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterPhotoPicker(flutter_controller_->engine()->messenger(), GetHandle());
  RegisterFiles(flutter_controller_->engine()->messenger(), GetHandle());
  RegisterLabels(flutter_controller_->engine()->messenger(), GetHandle());
  scanner_ = RegisterScanner(flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    if (scanner_) {
      scanner_->SetMethodCallHandler(nullptr);
      scanner_.reset();
    }
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
