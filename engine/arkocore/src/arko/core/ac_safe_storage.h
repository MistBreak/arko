#ifndef ARKO_CORE_AC_SAFE_STORAGE_H_
#define ARKO_CORE_AC_SAFE_STORAGE_H_

namespace base {
class CommandLine;
}

namespace arkocore {

void GuardSafeStorageKey(const base::CommandLine& command_line);

}

#endif
