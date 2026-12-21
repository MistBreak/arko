#include "arko/win/private_sessions.h"

#include <utility>

#include "arko/win/host.h"
#include "base/functional/bind.h"
#include "chrome/browser/profiles/profile.h"

namespace arko_win {

arko::desktop::DesktopPrivateSessions* PrivateSessions::Get() {
  static arko::desktop::DesktopPrivateSessions* sessions = [] {
    auto* instance = arko::desktop::DesktopPrivateSessions::Get();
    arko::desktop::DesktopPrivateSessionHooks hooks;
    hooks.forget_profile = base::BindRepeating([](Profile* profile) {
      Host::Get()->ForgetProfile(profile);
    });
    hooks.close_browsers = base::BindRepeating([](Profile* profile) {
      Host::Get()->CloseBrowsersOf(profile);
    });
    instance->SetHooks(std::move(hooks));
    return instance;
  }();
  return sessions;
}

bool PrivateSessions::IsPrivateName(std::string_view name) {
  return arko::desktop::DesktopPrivateSessions::IsPrivateName(name);
}

}
