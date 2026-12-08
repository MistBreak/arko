#ifndef ARKO_CORE_AC_LAUNCH_SWITCHES_H_
#define ARKO_CORE_AC_LAUNCH_SWITCHES_H_

#include <optional>
#include <string>
#include <string_view>

namespace arkocore {

inline constexpr char kBackgroundSwitch[] = "arko-background";
inline constexpr char kDataDirSwitch[] = "arko-data-dir";
inline constexpr char kTestSwitch[] = "arko-test";
inline constexpr char kTraceSwitch[] = "arko-trace";
inline constexpr char kSwitchesSwitch[] = "arko-switches";

bool BackgroundInstance();

std::optional<std::string> InstanceValue(std::string_view key);

bool SignedForDistribution();

bool TestInstance();

std::optional<std::string> TestValue(std::string_view key);

bool TestFlag(std::string_view key);

bool Traced(std::string_view area);

std::optional<bool> SwitchOverride(std::string_view name);

bool SwitchOn(std::string_view name);

void DecideTestGateAtStartup();

}

#endif
