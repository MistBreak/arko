#ifndef ARKO_WIN_PRIVATE_SESSIONS_H_
#define ARKO_WIN_PRIVATE_SESSIONS_H_

#include "arko/desktop/ac_desktop_profile_ops.h"

namespace arko_win {

class PrivateSessions {
 public:
  static arko::desktop::DesktopPrivateSessions* Get();
  static bool IsPrivateName(std::string_view name);
};

}

#endif
