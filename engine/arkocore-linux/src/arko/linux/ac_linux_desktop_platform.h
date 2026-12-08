#ifndef ARKO_LINUX_AC_LINUX_DESKTOP_PLATFORM_H_
#define ARKO_LINUX_AC_LINUX_DESKTOP_PLATFORM_H_

#include <optional>
#include <string_view>

#include "arko/desktop/ac_desktop_platform.h"

namespace arko::linux_desktop_platform {

inline constexpr std::string_view kDefaultBrowserCalls[] = {"ArkoSystem.isDefaultBrowser",
                                                            "ArkoSystem.setAsDefaultBrowser"};
inline constexpr std::string_view kLoginItemCalls[] = {"ArkoSystem.launchAtLoginStatus", "ArkoSystem.setLaunchAtLogin"};
inline constexpr std::string_view kOpenExternalCalls[] = {"ArkoApp.openExternalURL"};

std::optional<desktop::PlatformCapability> CapabilityForMethod(std::string_view method);

}

#endif
