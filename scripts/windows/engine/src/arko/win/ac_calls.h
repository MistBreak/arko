#ifndef ARKO_WIN_AC_CALLS_H_
#define ARKO_WIN_AC_CALLS_H_

#include <string_view>

#include "chrome/browser/arko/public/ac_engine.h"

namespace arko_win {

ac_engine_call_t FindEngineCall(std::string_view name);

}

#endif
