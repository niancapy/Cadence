#include "flutter_window.h"
#include "secret_box_channel.h"
#include "site_webview_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <algorithm>
#include <limits>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
constexpr UINT_PTR kCloseTimer = 0xCA01;
constexpr UINT kRestoreFrame = WM_APP + 0xCA;

bool IsHexDigit(char ch) {
  return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') ||
         (ch >= 'A' && ch <= 'F');
}

bool HasPercentEncodedControl(const std::string& url) {
  const size_t len = url.size();
  for (size_t i = 0; i + 2 < len; ++i) {
    if (url[i] != '%') continue;
    const char h1 = url[i + 1];
    const char h2 = url[i + 2];
    if ((h1 == '0' || h1 == '1') && IsHexDigit(h2)) return true;
    if (h1 == '7' && (h2 == 'f' || h2 == 'F')) return true;
    if ((h1 == 'c' || h1 == 'C') && h2 == '2' && i + 5 < len &&
        url[i + 3] == '%' && (url[i + 4] == '8' || url[i + 4] == '9') &&
        IsHexDigit(url[i + 5])) {
      return true;
    }
  }
  return false;
}

bool IsUnicodeWhitespace(wchar_t wc) {
  return wc == L' ' || (wc >= 0x0009 && wc <= 0x000D) || wc == 0x0085 ||
         wc == 0x00A0 || wc == 0x1680 || (wc >= 0x2000 && wc <= 0x200A) ||
         wc == 0x2028 || wc == 0x2029 || wc == 0x202F || wc == 0x205F ||
         wc == 0x3000 || wc == 0xFEFF;
}

bool IsUnsafeWideChar(wchar_t wc) {
  return wc <= 0x001F || wc == 0x007F || (wc >= 0x0080 && wc <= 0x009F) ||
         wc == L'"' || wc == L'\\' || IsUnicodeWhitespace(wc);
}

}  // namespace

bool ValidateHttpsUrl(const std::string& url, std::wstring& wide) {
  if (url.size() <= 8 ||
      url.size() > static_cast<size_t>((std::numeric_limits<int>::max)()) ||
      url.compare(0, 8, "https://") != 0 ||
      url.find('\0') != std::string::npos ||
      HasPercentEncodedControl(url)) {
    return false;
  }
  const size_t authority_end = url.find_first_of("/?#", 8);
  const auto authority = authority_end == std::string::npos
                             ? url.substr(8)
                             : url.substr(8, authority_end - 8);
  if (authority.empty() || authority.front() == ':' ||
      authority.find('@') != std::string::npos ||
      authority.find('%') != std::string::npos) {
    return false;
  }
  const int raw_len = static_cast<int>(url.size());
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       url.data(), raw_len, nullptr, 0);
  if (size <= 0) return false;
  wide.assign(static_cast<size_t>(size), L'\0');
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, url.data(), raw_len,
                          wide.data(), size) != size) {
    return false;
  }
  if (std::any_of(wide.begin(), wide.end(), IsUnsafeWideChar)) {
    return false;
  }
  return true;
}

namespace {
bool OpenHttpsUrl(const std::string& url) {
  std::wstring wide;
  if (!ValidateHttpsUrl(url, wide)) return false;
  const auto opened = ShellExecuteW(nullptr, L"open", wide.c_str(), nullptr,
                                    nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(opened) > 32;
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
  RegisterWindowChrome();
  RegisterSecretBox(flutter_controller_->engine()->messenger());
  RegisterSiteWebView(GetHandle(), flutter_controller_->engine()->messenger());
  flutter::MethodChannel<EncodableValue> external_url(
      flutter_controller_->engine()->messenger(), "cadence/external_url",
      &flutter::StandardMethodCodec::GetInstance());
  external_url.SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "openUrl") {
      result->NotImplemented();
      return;
    }
    const auto url = std::get_if<std::string>(call.arguments());
    result->Success(EncodableValue(url && OpenHttpsUrl(*url)));
  });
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
  chrome_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::RegisterWindowChrome() {
  chrome_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      flutter_controller_->engine()->messenger(), "cadence/window_chrome",
      &flutter::StandardMethodCodec::GetInstance());
  chrome_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    const auto hwnd = GetHandle();
    if (method == "startDragging") {
      if (!is_native_fullscreen_) {
        POINT cursor;
        GetCursorPos(&cursor);
        ReleaseCapture();
        SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION,
                    MAKELPARAM(cursor.x, cursor.y));
      }
    } else if (method == "minimize") {
      ShowWindow(hwnd, SW_MINIMIZE);
    } else if (method == "toggleMaximize" || method == "isMaximized") {
      if (method == "toggleMaximize" && !is_native_fullscreen_) {
        ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
      }
      result->Success(EncodableValue(IsZoomed(hwnd) != FALSE));
      return;
    } else if (method == "close" || method == "confirmClose") {
      ConfirmClose();
    } else if (method == "setBrightness" || method == "setFullscreenFlag") {
      const bool brightness = method == "setBrightness";
      const auto args = std::get_if<EncodableMap>(call.arguments());
      const EncodableValue key(brightness ? "isDark" : "fullscreen");
      if (!args || !args->count(key) ||
          !std::holds_alternative<bool>(args->at(key))) {
        result->Error("invalid_arguments", "Expected a boolean window flag");
        return;
      }
      const bool flag = std::get<bool>(args->at(key));
      if (brightness) {
        SetDarkMode(flag);
      } else {
        SetFullscreenFlag(flag);
      }
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  });
}

void FlutterWindow::NotifyWindowState() {
  maximized_ = IsZoomed(GetHandle()) != FALSE;
  chrome_->InvokeMethod(
      "windowStateChanged",
      std::make_unique<EncodableValue>(EncodableMap{
          {EncodableValue("isMaximized"), EncodableValue(maximized_)},
          {EncodableValue("isFullscreen"),
           EncodableValue(is_native_fullscreen_)}}));
}

void FlutterWindow::ConfirmClose() {
  KillTimer(GetHandle(), kCloseTimer);
  allow_immediate_close_ = true;
  PostMessage(GetHandle(), WM_CLOSE, 0, 0);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Handle close before Flutter's own application-exit interception.
  if (message == WM_CLOSE) {
    if (!chrome_ || allow_immediate_close_) {
      return DefWindowProc(hwnd, message, wparam, lparam);
    }
    if (!close_pending_) {
      close_pending_ = true;
      if (!SetTimer(hwnd, kCloseTimer, 600, nullptr)) {
        ConfirmClose();
      }
      chrome_->InvokeMethod("closeRequested", nullptr);
    }
    return 0;
  }
  if (message == WM_TIMER && wparam == kCloseTimer) {
    ConfirmClose();
    return 0;
  }
  if (message == kRestoreFrame) {
    if (!is_native_fullscreen_) SetFullscreenFlag(false);
    return 0;
  }
  if (chrome_ && message == WM_STYLECHANGED &&
      wparam == static_cast<WPARAM>(GWL_STYLE)) {
    // media_kit removes WS_OVERLAPPEDWINDOW for native fullscreen.
    const auto style = reinterpret_cast<STYLESTRUCT*>(lparam);
    const bool was_fullscreen = (style->styleOld & WS_OVERLAPPEDWINDOW) == 0;
    const bool fullscreen = (style->styleNew & WS_OVERLAPPEDWINDOW) == 0;
    if (fullscreen != was_fullscreen) {
      is_native_fullscreen_ = fullscreen;
      if (!fullscreen) PostMessage(hwnd, kRestoreFrame, 0, 0);
      NotifyWindowState();
    }
  }
  if (chrome_ && message == WM_SIZE && wparam != SIZE_MINIMIZED &&
      maximized_ != (IsZoomed(hwnd) != FALSE)) {
    NotifyWindowState();
  }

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
