#include "flutter_window.h"

#include <windows.h>
#include <shellapi.h>

#include <cstring>
#include <cwchar>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace {

std::wstring Utf8ToUtf16(const std::string& utf8) {
  if (utf8.empty()) return L"";
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return L"";
  std::wstring out(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                        static_cast<int>(utf8.size()), out.data(), len);
  return out;
}

bool CopySensitiveWindowsClipboard(HWND hwnd, const std::string& utf8) {
  std::wstring wide = Utf8ToUtf16(utf8);
  if (!::OpenClipboard(hwnd)) return false;
  ::EmptyClipboard();

  const size_t bytes = (wide.size() + 1) * sizeof(wchar_t);
  HGLOBAL hText = ::GlobalAlloc(GMEM_MOVEABLE, bytes);
  if (hText == nullptr) {
    ::CloseClipboard();
    return false;
  }
  void* locked = ::GlobalLock(hText);
  if (locked != nullptr) {
    std::memcpy(locked, wide.c_str(), bytes);
    ::GlobalUnlock(hText);
  }
  ::SetClipboardData(CF_UNICODETEXT, hText);

  // Exclude copied secrets from Windows Clipboard History (Win+V) and Cloud Sync.
  const UINT fmtExcludeMonitor = ::RegisterClipboardFormatW(
      L"ExcludeClipboardContentFromMonitorProcessing");
  if (fmtExcludeMonitor != 0) {
    HGLOBAL hFlag = ::GlobalAlloc(GMEM_MOVEABLE, sizeof(DWORD));
    if (hFlag != nullptr) {
      DWORD* val = static_cast<DWORD*>(::GlobalLock(hFlag));
      if (val != nullptr) {
        *val = 1;
        ::GlobalUnlock(hFlag);
      }
      ::SetClipboardData(fmtExcludeMonitor, hFlag);
    }
  }

  const wchar_t* zeroFormats[] = {
      L"CanIncludeInClipboardHistory",
      L"CanUploadClipboardDataToCloud",
  };
  for (const wchar_t* fmtName : zeroFormats) {
    const UINT fmt = ::RegisterClipboardFormatW(fmtName);
    if (fmt != 0) {
      HGLOBAL hZero = ::GlobalAlloc(GMEM_MOVEABLE, sizeof(DWORD));
      if (hZero != nullptr) {
        DWORD* val = static_cast<DWORD*>(::GlobalLock(hZero));
        if (val != nullptr) {
          *val = 0;
          ::GlobalUnlock(hZero);
        }
        ::SetClipboardData(fmt, hZero);
      }
    }
  }

  ::CloseClipboard();
  return true;
}

bool ClearWindowsClipboardIfMatches(HWND hwnd, const std::string& expected) {
  if (!::OpenClipboard(hwnd)) return false;
  HANDLE hData = ::GetClipboardData(CF_UNICODETEXT);
  bool cleared = false;
  if (hData != nullptr) {
    const wchar_t* current = static_cast<const wchar_t*>(::GlobalLock(hData));
    if (current != nullptr) {
      std::wstring currentStr(current);
      ::GlobalUnlock(hData);
      if (currentStr == Utf8ToUtf16(expected)) {
        ::EmptyClipboard();
        cleared = true;
      }
    }
  }
  ::CloseClipboard();
  return cleared;
}

constexpr wchar_t kWindowsRunKeyPath[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kWindowsRunValueName[] = L"Talachabi";

bool IsWindowsAutoStartEnabled() {
  HKEY hKey = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kWindowsRunKeyPath, 0, KEY_READ,
                      &hKey) != ERROR_SUCCESS) {
    return false;
  }
  DWORD type = 0;
  DWORD size = 0;
  const LONG status = ::RegQueryValueExW(hKey, kWindowsRunValueName, nullptr,
                                         &type, nullptr, &size);
  ::RegCloseKey(hKey);
  return status == ERROR_SUCCESS && type == REG_SZ && size > sizeof(wchar_t);
}

bool SetWindowsAutoStartEnabled(bool enabled) {
  HKEY hKey = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kWindowsRunKeyPath, 0, nullptr,
                        REG_OPTION_NON_VOLATILE, KEY_SET_VALUE, nullptr, &hKey,
                        nullptr) != ERROR_SUCCESS) {
    return false;
  }
  bool ok = false;
  if (enabled) {
    wchar_t exePath[MAX_PATH] = {0};
    DWORD len = ::GetModuleFileNameW(nullptr, exePath, MAX_PATH);
    if (len > 0 && len < MAX_PATH) {
      std::wstring quoted = L"\"";
      quoted.append(exePath, len);
      quoted.append(L"\"");
      const DWORD byteCount =
          static_cast<DWORD>((quoted.size() + 1) * sizeof(wchar_t));
      ok = ::RegSetValueExW(
               hKey, kWindowsRunValueName, 0, REG_SZ,
               reinterpret_cast<const BYTE*>(quoted.c_str()),
               byteCount) == ERROR_SUCCESS;
    }
  } else {
    const LONG res = ::RegDeleteValueW(hKey, kWindowsRunValueName);
    ok = (res == ERROR_SUCCESS || res == ERROR_FILE_NOT_FOUND);
  }
  ::RegCloseKey(hKey);
  return ok;
}

bool HasSuffixIgnoreCase(const std::wstring& str, const std::wstring& suffix) {
  if (str.size() < suffix.size()) return false;
  return ::_wcsicmp(str.c_str() + (str.size() - suffix.size()),
                    suffix.c_str()) == 0;
}

bool IsPathInsideTempUpdatesDir(const std::wstring& candidatePath) {
  wchar_t tempDir[MAX_PATH] = {0};
  DWORD tempLen = ::GetTempPathW(MAX_PATH, tempDir);
  if (tempLen == 0 || tempLen >= MAX_PATH) return false;

  std::wstring allowedPrefix(tempDir, tempLen);
  if (!allowedPrefix.empty() && allowedPrefix.back() != L'\\' &&
      allowedPrefix.back() != L'/') {
    allowedPrefix.push_back(L'\\');
  }
  allowedPrefix += L"updates\\";

  wchar_t canonicalAllowed[MAX_PATH] = {0};
  wchar_t canonicalCandidate[MAX_PATH] = {0};
  if (::GetFullPathNameW(allowedPrefix.c_str(), MAX_PATH, canonicalAllowed,
                         nullptr) == 0) {
    return false;
  }
  if (::GetFullPathNameW(candidatePath.c_str(), MAX_PATH, canonicalCandidate,
                         nullptr) == 0) {
    return false;
  }

  std::wstring normAllowed(canonicalAllowed);
  std::wstring normCandidate(canonicalCandidate);
  if (normCandidate.size() <= normAllowed.size()) return false;
  return ::_wcsnicmp(normCandidate.c_str(), normAllowed.c_str(),
                     normAllowed.size()) == 0;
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

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // Register com.talachabi/security channel for screen capture protection
  // and sensitive clipboard handling on Windows.
  security_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "com.talachabi/security",
          &flutter::StandardMethodCodec::GetInstance());

  security_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());

        if (method == "setSecureScreen") {
          bool enabled = true;
          if (args != nullptr) {
            auto it = args->find(flutter::EncodableValue("enabled"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<bool>(&it->second)) {
                enabled = *val;
              }
            }
          }
          ::SetWindowDisplayAffinity(
              GetHandle(), enabled ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "copySensitiveToClipboard") {
          std::string text;
          if (args != nullptr) {
            auto it = args->find(flutter::EncodableValue("text"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<std::string>(&it->second)) {
                text = *val;
              }
            }
          }
          bool ok = CopySensitiveWindowsClipboard(GetHandle(), text);
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "clearClipboardIfMatches") {
          std::string expected;
          if (args != nullptr) {
            auto it = args->find(flutter::EncodableValue("expected"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<std::string>(&it->second)) {
                expected = *val;
              }
            }
          }
          bool cleared = ClearWindowsClipboardIfMatches(GetHandle(), expected);
          result->Success(flutter::EncodableValue(cleared));
          return;
        }

        if (method == "isDeviceCompromised") {
          result->Success(flutter::EncodableValue(false));
          return;
        }

        if (method == "getBootCount") {
          result->Success(flutter::EncodableValue(-1));
          return;
        }

        if (method == "openExternalUrl") {
          std::string url;
          if (args != nullptr) {
            auto it = args->find(flutter::EncodableValue("url"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<std::string>(&it->second)) {
                url = *val;
              }
            }
          }
          // Security: strictly permit https:// URLs only via Win32 ShellExecuteW.
          if (url.rfind("https://", 0) == 0) {
            std::wstring wideUrl = Utf8ToUtf16(url);
            HINSTANCE res = ::ShellExecuteW(GetHandle(), L"open", wideUrl.c_str(),
                                            nullptr, nullptr, SW_SHOWNORMAL);
            bool ok = reinterpret_cast<intptr_t>(res) > 32;
            result->Success(flutter::EncodableValue(ok));
          } else {
            result->Success(flutter::EncodableValue(false));
          }
          return;
        }

        if (method == "getAutoStartEnabled") {
          result->Success(flutter::EncodableValue(IsWindowsAutoStartEnabled()));
          return;
        }

        if (method == "setAutoStartEnabled") {
          bool enabled = false;
          if (args != nullptr) {
            auto it = args->find(flutter::EncodableValue("enabled"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<bool>(&it->second)) {
                enabled = *val;
              }
            }
          }
          result->Success(
              flutter::EncodableValue(SetWindowsAutoStartEnabled(enabled)));
          return;
        }

        if (method == "launchInstaller") {
          std::string filePath;
          if (args != nullptr) {
            auto it = args->find(flutter::EncodableValue("filePath"));
            if (it != args->end()) {
              if (const auto* val = std::get_if<std::string>(&it->second)) {
                filePath = *val;
              }
            }
          }
          std::wstring widePath = Utf8ToUtf16(filePath);
          if (!widePath.empty() && HasSuffixIgnoreCase(widePath, L".exe") &&
              IsPathInsideTempUpdatesDir(widePath)) {
            HINSTANCE res = ::ShellExecuteW(
                GetHandle(), L"open", widePath.c_str(),
                L"/CLOSEAPPLICATIONS /RESTARTAPPLICATIONS", nullptr,
                SW_SHOWNORMAL);
            bool ok = reinterpret_cast<intptr_t>(res) > 32;
            result->Success(flutter::EncodableValue(ok));
          } else {
            result->Success(flutter::EncodableValue(false));
          }
          return;
        }

        result->NotImplemented();
      });

  // Screen capture exclusion (WDA_EXCLUDEFROMCAPTURE) is applied via the
  // `setSecureScreen` channel immediately after SettingsNotifier loads so
  // user preferences (and Remote Desktop sessions) are respected reliably.
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Ensure the window always becomes visible even if a remote display / DWM
  // session delays the initial frame callback.
  this->Show();
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  security_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
