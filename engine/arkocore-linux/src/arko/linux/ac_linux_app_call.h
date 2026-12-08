#ifndef ARKO_LINUX_AC_LINUX_APP_CALL_H_
#define ARKO_LINUX_AC_LINUX_APP_CALL_H_

#include <utility>

#if defined(__clang__)
#define ARKO_CALL_INTO_APP_SKIPS_CFI [[gnu::noinline, clang::no_sanitize("cfi-icall")]]
#else
#define ARKO_CALL_INTO_APP_SKIPS_CFI [[gnu::noinline]]
#endif

namespace arkocore {

template <typename Function, typename... Args>
ARKO_CALL_INTO_APP_SKIPS_CFI decltype(auto) CallIntoApp(Function function,
                                                         Args&&... args) {
  return function(std::forward<Args>(args)...);
}

}

#endif
