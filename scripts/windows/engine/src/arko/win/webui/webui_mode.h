#ifndef ARKO_WIN_WEBUI_WEBUI_MODE_H_
#define ARKO_WIN_WEBUI_WEBUI_MODE_H_

#include <string>

#include "arko/win/webui/webui_policy.h"

namespace base {
class CommandLine;
}

namespace arko_win {

inline constexpr char kShellSwitch[] = "arko-shell";
inline constexpr char kProcessTypeSwitch[] = "type";
inline constexpr char kHeadlessSwitch[] = "headless";
inline constexpr wchar_t kWebUIAppDataFolder[] = L"Arko WebUI";
inline constexpr wchar_t kWebUIChromiumFolder[] = L"Chromium";

bool WebUIShellRequested(const base::CommandLine& command_line);

std::wstring WebUIAppDataDirectory(const std::wstring& arko_data_dir,
                                   const std::wstring& local_app_data);

std::wstring WebUIUserDataDirectory(const std::wstring& app_data_dir);

bool ShouldRunWebUIStartupMigration(const base::CommandLine& command_line,
                                    const std::wstring& arko_data_dir_env);

StartupMigrationResult RunWebUIStartupMigration(
    const base::CommandLine& command_line);

}

#endif
