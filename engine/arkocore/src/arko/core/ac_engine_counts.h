#ifndef ARKO_CORE_AC_ENGINE_COUNTS_H_
#define ARKO_CORE_AC_ENGINE_COUNTS_H_

namespace arkocore {

enum class EngineCount {
  kKeptFrameHeld,
  kKeptFrameReleasedAtLimit,
  kKeptFrameReleasedUnderPressure,
  kMemorySaverKeptPageRearm,
};

void CountForApp(EngineCount count);

void InstallEngineCounts();

}

#endif
