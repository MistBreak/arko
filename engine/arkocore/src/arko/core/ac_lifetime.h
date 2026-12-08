#ifndef ARKO_CORE_AC_LIFETIME_H_
#define ARKO_CORE_AC_LIFETIME_H_

namespace arkocore {

void InstallAppOverrides();

void StartLifetimeObservers();

void QuitEngine();
bool IsQuitting();

void HostQuitCancelled();

}

#endif
