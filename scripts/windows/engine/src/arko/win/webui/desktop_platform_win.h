#ifndef ARKO_WIN_WEBUI_DESKTOP_PLATFORM_WIN_H_
#define ARKO_WIN_WEBUI_DESKTOP_PLATFORM_WIN_H_

#include <windows.h>

#include <optional>
#include <string>
#include <string_view>

#include "base/files/file_path.h"
#include "base/values.h"

namespace arko_win {

inline constexpr std::string_view kDefaultBrowserCalls[] = {"ArkoSystem.isDefaultBrowser",
                                                            "ArkoSystem.setAsDefaultBrowser"};
inline constexpr std::string_view kLoginItemCalls[] = {"ArkoSystem.launchAtLoginStatus",
                                                       "ArkoSystem.setLaunchAtLogin"};
inline constexpr std::string_view kOpenExternalCalls[] = {"ArkoApp.openExternalURL"};
inline constexpr wchar_t kLoginItemValue[] = L"Arko WebUI";
inline constexpr size_t kExternalUrlLimit = 32 * 1024;

struct ShellDecorations {
  HRESULT backdrop = E_NOTIMPL;
  HRESULT corners = E_NOTIMPL;
  HRESULT dark_title = E_NOTIMPL;
  bool dark = false;
};

ShellDecorations ApplyShellDecorations(HWND window);

bool SystemPrefersDark();

bool PlainCodePoints(std::string_view text);

bool RawUserInfo(std::string_view text);

bool ExternalUrlAllowed(std::string_view text);

bool SecretAccountAllowed(std::string_view account);

std::string SecretFileName(std::string_view account);

int ExternalOpenCount();

int DefaultAppsOpenCount();

std::optional<std::wstring> LoginItemCommand(const base::FilePath& executable);

base::FilePath SecretDirectory();

base::DictValue SecretRoundTrip();

}

#endif
