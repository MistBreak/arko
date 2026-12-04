#ifndef ARKO_CHROMIUM_VERSION_HPP_
#define ARKO_CHROMIUM_VERSION_HPP_

// Auto-synced with chromium/upstream.lock.json via scripts/chromium/sync-latest-upstream.mjs
namespace arko::chromium {

inline constexpr const char* kUpstreamChromiumVersion = "159.0.8154.59";
inline constexpr int kUpstreamChromiumMilestone = 159;
inline constexpr const char* kUpstreamChromiumCommit =
    "feb46ee808abee961e9321277b70b55697d3f8ad";
inline constexpr const char* kUpstreamV8Commit =
    "f2f87d7723b08e31fde6cca9148937ce907309cf";

}  // namespace arko::chromium

#endif  // ARKO_CHROMIUM_VERSION_HPP_
