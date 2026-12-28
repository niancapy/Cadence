#include "site_webview_window.h"

#include <commctrl.h>
#include <shlobj.h>
#include <wrl.h>
#include <WebView2.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter_window.h"

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Result = std::unique_ptr<flutter::MethodResult<EncodableValue>>;

class SiteWindow : public std::enable_shared_from_this<SiteWindow> {
 public:
  Result result;
  HWND window = nullptr;
  std::wstring url;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> web;
  bool clearing = false;

  void Finish(const char* status) {
    if (!result) return;
    auto reply = std::move(result);
    if (controller) controller->Close();
    web.Reset();
    controller.Reset();
    if (window) DestroyWindow(window);
    reply->Success(EncodableValue(EncodableMap{
        {EncodableValue("status"), EncodableValue(status)}}));
  }

  void Resize() {
    if (!controller) return;
    RECT rect{};
    GetClientRect(window, &rect);
    rect.top = 40;
    controller->put_Bounds(rect);
  }

  void Clear() {
    if (!web || clearing) return;
    ComPtr<ICoreWebView2_13> view;
    ComPtr<ICoreWebView2Profile> profile;
    ComPtr<ICoreWebView2Profile2> data;
    if (FAILED(web.As(&view)) || FAILED(view->get_Profile(&profile)) ||
        FAILED(profile.As(&data))) {
      Finish("unavailable");
      return;
    }
    clearing = true;
    web->Stop();
    auto callback = Callback<ICoreWebView2ClearBrowsingDataCompletedHandler>(
        [self = shared_from_this()](HRESULT hr) -> HRESULT {
          if (!self->result) return S_OK;
          self->clearing = false;
          if (FAILED(hr)) {
            self->Finish("error");
          } else if (self->url.empty()) {
            self->Finish("completed");
          } else if (FAILED(self->web->Navigate(self->url.c_str()))) {
            self->Finish("error");
          }
          return S_OK;
        });
    if (FAILED(data->ClearBrowsingDataAll(callback.Get()))) Finish("error");
  }

  static LRESULT CALLBACK Proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
                               UINT_PTR id, DWORD_PTR ref) {
    auto* state = reinterpret_cast<std::shared_ptr<SiteWindow>*>(ref);
    auto self = *state;
    if (msg == WM_NCDESTROY) {
      RemoveWindowSubclass(hwnd, Proc, id);
      delete state;
      self->window = nullptr;
      self->Finish("cancelled");
    } else if (msg == WM_SIZE) {
      self->Resize();
    } else if (msg == WM_COMMAND && lp && !self->clearing) {
      switch (LOWORD(wp)) {
        case 1:
          if (self->web) self->web->Reload();
          break;
        case 2:
          self->Clear();
          break;
        case 3:
          self->Finish("completed");
          break;
      }
      return 0;
    }
    return DefSubclassProc(hwnd, msg, wp, lp);
  }

  void Ready(ICoreWebView2Controller* value) {
    controller = value;
    if (FAILED(controller->get_CoreWebView2(&web))) {
      Finish("error");
      return;
    }
    if (url.empty()) {
      Clear();
      return;
    }
    EventRegistrationToken token{};
    auto navigation = Callback<ICoreWebView2NavigationStartingEventHandler>(
        [](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
          LPWSTR uri = nullptr;
          const bool allowed = SUCCEEDED(args->get_Uri(&uri)) && uri &&
              (wcsncmp(uri, L"https://", 8) == 0 || wcsncmp(uri, L"http://", 7) == 0);
          CoTaskMemFree(uri);
          return args->put_Cancel(!allowed);
        });
    auto popup = Callback<ICoreWebView2NewWindowRequestedEventHandler>(
        [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
          return args->put_Handled(TRUE);
        });
    Resize();
    if (FAILED(web->add_NavigationStarting(navigation.Get(), &token)) ||
        FAILED(web->add_FrameNavigationStarting(navigation.Get(), &token)) ||
        FAILED(web->add_NewWindowRequested(popup.Get(), &token)) ||
        FAILED(web->Navigate(url.c_str()))) {
      Finish("error");
    }
  }

  void Start(HWND owner, const std::wstring& title, const std::string& key) {
    PWSTR local = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local))) {
      Finish("error");
      return;
    }
    std::wstring path = std::wstring(local) + L"\\Cadence\\WebView2\\" +
                        std::wstring(key.begin(), key.end());
    CoTaskMemFree(local);
    WNDCLASSW wc{};
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = GetModuleHandle(nullptr);
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    wc.hbrBackground = GetSysColorBrush(COLOR_BTNFACE);
    wc.lpszClassName = L"CadenceSiteWebView";
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
      Finish("error");
      return;
    }
    window = CreateWindowExW(0, wc.lpszClassName, title.c_str(),
        WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, CW_USEDEFAULT, CW_USEDEFAULT,
        960, 760, owner, nullptr, GetModuleHandle(nullptr), nullptr);
    auto state = new std::shared_ptr<SiteWindow>(shared_from_this());
    if (!window || !SetWindowSubclass(window, Proc, 1, reinterpret_cast<DWORD_PTR>(state))) {
      delete state;
      Finish("error");
      return;
    }
    if (!url.empty()) {
      const wchar_t* labels[] = {L"\u5237\u65b0", L"\u6e05\u9664\u7ad9\u70b9\u6570\u636e",
                                 L"\u5b8c\u6210\u5e76\u8fd4\u56de"};
      for (int i = 0; i < 3; ++i) {
        CreateWindowW(L"BUTTON", labels[i], WS_CHILD | WS_VISIBLE | WS_TABSTOP,
            4 + 142 * i, 3, 138, 34, window, reinterpret_cast<HMENU>(INT_PTR(i + 1)),
            GetModuleHandle(nullptr), nullptr);
      }
      ShowWindow(window, SW_SHOW);
    }
    auto environment = Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
        [self = shared_from_this()](HRESULT hr, ICoreWebView2Environment* env) -> HRESULT {
          if (!self->window) return S_OK;
          if (FAILED(hr) || !env) {
            self->Finish("unavailable");
            return S_OK;
          }
          auto created = Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
              [self](HRESULT status, ICoreWebView2Controller* view) -> HRESULT {
                if (!self->window) return S_OK;
                if (FAILED(status) || !view) {
                  self->Finish("error");
                } else {
                  self->Ready(view);
                }
                return S_OK;
              });
          if (FAILED(env->CreateCoreWebView2Controller(self->window, created.Get()))) {
            self->Finish("error");
          }
          return S_OK;
        });
    if (FAILED(CreateCoreWebView2EnvironmentWithOptions(
            nullptr, path.c_str(), nullptr, environment.Get()))) {
      Finish("unavailable");
    }
  }
};
}  // namespace

void RegisterSiteWebView(HWND owner, flutter::BinaryMessenger* messenger) {
  flutter::MethodChannel<EncodableValue> channel(
      messenger, "cadence/site_webview", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([owner](const auto& call, Result result) {
    const bool open = call.method_name() == "openSiteSession";
    if (!open && call.method_name() != "clearSiteWebViewCookies") {
      result->NotImplemented();
      return;
    }
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    auto field = [args](const char* name) -> std::string {
      if (!args) return {};
      auto it = args->find(EncodableValue(name));
      if (it == args->end()) return {};
      const auto* value = std::get_if<std::string>(&it->second);
      return value ? *value : std::string();
    };
    static std::weak_ptr<SiteWindow> active;
    if (auto current = active.lock(); current && current->result) {
      result->Success(EncodableValue(EncodableMap{
          {EncodableValue("status"), EncodableValue("error")},
          {EncodableValue("errorCode"), EncodableValue("busy")}}));
      return;
    }
    auto site = std::make_shared<SiteWindow>();
    active = site;
    site->result = std::move(result);
    const auto key = field("partitionKey");
    const auto url = field("url");
    if (key.size() != 64 || key.find_first_not_of("0123456789abcdef") != std::string::npos ||
        (open && (!ValidateHttpsUrl(url, site->url) || url.find('\'') != std::string::npos))) {
      site->Finish("error");
      return;
    }
    const auto label = field("title");
    wchar_t title[512]{};
    if (!label.empty() && label.size() < 512) {
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, label.data(),
                          static_cast<int>(label.size()), title, 511);
    }
    site->Start(owner, title, key);
  });
}
