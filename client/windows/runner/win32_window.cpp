#include "win32_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter_windows.h>
#include <windowsx.h>

#pragma comment(lib, "comctl32.lib")

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

SIZE FrameSize(UINT dpi) {
  const int padding = GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
  return {GetSystemMetricsForDpi(SM_CXFRAME, dpi) + padding,
          GetSystemMetricsForDpi(SM_CYFRAME, dpi) + padding};
}

MONITORINFO WindowMonitor(HWND hwnd) {
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor);
  return monitor;
}

void ExtendFrame(HWND hwnd) {
  const MARGINS margins{0, 0, 1, 0};
  DwmExtendFrameIntoClientArea(hwnd, &margins);
}

LRESULT CALLBACK ChildWindowProc(HWND hwnd, UINT message, WPARAM wparam,
                                 LPARAM lparam, UINT_PTR id, DWORD_PTR) {
  if (message == WM_NCHITTEST &&
      SendMessage(GetParent(hwnd), message, wparam, lparam) != HTCLIENT) {
    return HTTRANSPARENT;
  }
  if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(hwnd, ChildWindowProc, id);
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      Scale(origin.x, scale_factor), Scale(origin.y, scale_factor),
      Scale(size.width, scale_factor), Scale(size.height, scale_factor),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme();
  // DWMWA_WINDOW_CORNER_PREFERENCE / DWMWCP_ROUND on Windows 11.
  const DWORD round = 2;
  DwmSetWindowAttribute(window, 33, &round, sizeof(round));
  ExtendFrame(window);
  SetFullscreenFlag(false);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_NCCALCSIZE:
      if (wparam && !is_native_fullscreen_ && IsZoomed(hwnd)) {
        auto& client = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0];
        const auto border = FrameSize(GetDpiForWindow(hwnd));
        const auto monitor = WindowMonitor(hwnd);
        InflateRect(&client, -border.cx, -border.cy);
        IntersectRect(&client, &client, &monitor.rcWork);
      }
      return 0;

    case WM_NCHITTEST:
      return HitTest(lparam);

    case WM_GETMINMAXINFO: {
      if (is_native_fullscreen_) break;
      auto info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = GetDpiForWindow(hwnd);
      info->ptMinTrackSize = {MulDiv(480, dpi, 96), MulDiv(360, dpi, 96)};
      const auto monitor = WindowMonitor(hwnd);
      const auto border = FrameSize(dpi);
      RECT bounds = monitor.rcWork;
      // The outer frame extends beyond rcWork. Only the client fits inside.
      InflateRect(&bounds, border.cx, border.cy);
      info->ptMaxPosition = {bounds.left - monitor.rcMonitor.left,
                             bounds.top - monitor.rcMonitor.top};
      info->ptMaxSize = {bounds.right - bounds.left, bounds.bottom - bounds.top};
      return 0;
    }

    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);
      ResizeChild();

      return 0;
    }
    case WM_SIZE:
      ResizeChild();
      return 0;

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOMPOSITIONCHANGED:
      ExtendFrame(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  SetWindowSubclass(content, ChildWindowProc, 1, 0);
  ResizeChild();
  SetFocus(child_content_);
}

void Win32Window::ResizeChild() {
  if (!child_content_) return;
  const auto frame = GetClientArea();
  MoveWindow(child_content_, 0, 0, frame.right, frame.bottom, TRUE);
}

LRESULT Win32Window::HitTest(LPARAM position) {
  RECT rect;
  GetWindowRect(window_handle_, &rect);
  return HitTestPoint(rect, GET_X_LPARAM(position), GET_Y_LPARAM(position),
                      GetDpiForWindow(window_handle_), is_native_fullscreen_,
                      IsZoomed(window_handle_) != FALSE);
}

LRESULT Win32Window::HitTestPoint(const RECT& rect, int x, int y, UINT dpi,
                                  bool is_fullscreen, bool is_maximized) {
  if (is_fullscreen || is_maximized) return HTCLIENT;
  const int edge = MulDiv(6, dpi, 96);
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  const int title_bar_height = MulDiv(38, dpi, 96);
  const int controls_width = MulDiv(132, dpi, 96);
  const int min_bar_width = MulDiv(260, dpi, 96);
  const int min_frame_height = MulDiv(120, dpi, 96);
  // Keep 2dp top-right corner grip for 8-way HTTOPRIGHT while letting every
  // interior pixel of the 3x 44x38dp window controls reach Flutter as HTCLIENT.
  const int corner_rim = MulDiv(2, dpi, 96);
  if (width >= min_bar_width && height >= min_frame_height &&
      x >= rect.right - controls_width && x < rect.right &&
      y >= rect.top && y < rect.top + title_bar_height) {
    if (x >= rect.right - corner_rim && y < rect.top + corner_rim) {
      return HTTOPRIGHT;
    }
    return HTCLIENT;
  }
  const bool left = x < rect.left + edge;
  const bool right = x >= rect.right - edge;
  if (y < rect.top + edge) {
    if (left) return HTTOPLEFT;
    if (right) return HTTOPRIGHT;
    return HTTOP;
  }
  if (y >= rect.bottom - edge) {
    if (left) return HTBOTTOMLEFT;
    if (right) return HTBOTTOMRIGHT;
    return HTBOTTOM;
  }
  if (left) return HTLEFT;
  if (right) return HTRIGHT;
  return HTCLIENT;
}

void Win32Window::SetFullscreenFlag(bool fullscreen) {
  is_native_fullscreen_ = fullscreen;
  if (fullscreen) return;
  // media_kit leaves a zoomed window at the full monitor bounds on exit.
  if (IsZoomed(window_handle_)) {
    RECT bounds = WindowMonitor(window_handle_).rcWork;
    const auto border = FrameSize(GetDpiForWindow(window_handle_));
    InflateRect(&bounds, border.cx, border.cy);
    SetWindowPos(window_handle_, nullptr, bounds.left, bounds.top,
                 bounds.right - bounds.left, bounds.bottom - bounds.top,
                 SWP_FRAMECHANGED | SWP_NOZORDER | SWP_NOACTIVATE);
    return;
  }
  SetWindowPos(window_handle_, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme() {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    SetDarkMode(light_mode == 0);
  }
}

void Win32Window::SetDarkMode(BOOL dark) {
  DwmSetWindowAttribute(window_handle_, DWMWA_USE_IMMERSIVE_DARK_MODE,
                        &dark, sizeof(dark));
}
