#ifndef ARKO_CHROMIUM_BRIDGE_HPP_
#define ARKO_CHROMIUM_BRIDGE_HPP_

#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

#include "arko_chromium_version.hpp"

namespace arko::chromium {

enum class OmniboxIntentKind : int32_t {
  kInternalRoute = 0,
  kDirectUrl = 1,
  kWebSearch = 2,
  kDiaAiPrompt = 3,
  kBlockedUnsafeScheme = 4,
};

enum class TabTierCpp : int32_t {
  kFavorites = 0,
  kPinned = 1,
  kToday = 2,
};

struct OmniboxResolution {
  OmniboxIntentKind intent = OmniboxIntentKind::kWebSearch;
  std::string normalized_target;
  std::string display_query;
  bool safe = true;
};

struct FrameworkLinkageStatus {
  bool linked_custom_chromium = false;
  std::string backend_mode;
  std::string resolved_framework_path;
  std::string detail;
};

struct EngineBuildInfo {
  std::string chromium_version;
  int32_t chromium_milestone = kUpstreamChromiumMilestone;
  std::string chromium_commit;
  std::string internal_scheme;
  bool extensions_enabled = true;
  bool widevine_enabled = true;
  bool dia_mojo_ai_enabled = true;
  bool swift_appkit_shell_enabled = true;
};

struct SpaceProfileConfig {
  std::string space_id;
  std::string profile_dir;
  bool incognito = false;
};

struct AXNodeRecord {
  int32_t node_id = 0;
  std::string role;
  std::string label;
  std::string value;
  bool interactive = false;
  bool editable = false;
};

using AXNodeVector = std::vector<AXNodeRecord>;
using TabIdVector = std::vector<uint64_t>;

struct TabSnapshotRecord {
  uint64_t tab_id = 0;
  std::string space_id;
  TabTierCpp tier = TabTierCpp::kToday;
  std::string url;
  std::string title;
  std::string selected_text;
  bool can_go_back = false;
  bool can_go_forward = false;
  int64_t last_active_epoch_ms = 0;
  AXNodeVector ax_nodes;
};

struct AgentActionSecurityVerdict {
  bool allowed = false;
  bool requires_user_confirmation = false;
  std::string reason;
};

class ChromiumHostEngine {
 public:
  ChromiumHostEngine();
  explicit ChromiumHostEngine(std::string chromium_version);

  EngineBuildInfo GetBuildInfo() const;
  FrameworkLinkageStatus ProbeFrameworkLinkage(
      const std::string& explicit_framework_path = "") const;

  bool RegisterSpaceProfile(const SpaceProfileConfig& config);
  bool HasSpaceProfile(const std::string& space_id) const;
  std::string ProfileDirectoryForSpace(const std::string& space_id) const;

  uint64_t CreateTabSurface(const std::string& space_id,
                            const std::string& initial_url,
                            TabTierCpp tier = TabTierCpp::kToday,
                            int64_t now_epoch_ms = 0);
  bool SetTabTier(uint64_t tab_id, TabTierCpp tier);
  bool TouchTabActivity(uint64_t tab_id, int64_t now_epoch_ms);

  bool NavigateTab(uint64_t tab_id,
                   const std::string& url,
                   const std::string& title,
                   int64_t now_epoch_ms = 0);
  bool GoBack(uint64_t tab_id);
  bool GoForward(uint64_t tab_id);
  bool CanGoBack(uint64_t tab_id) const;
  bool CanGoForward(uint64_t tab_id) const;

  bool CloseTabSurface(uint64_t tab_id);
  size_t ActiveTabCount() const;

  // Arc-style Today auto-archive: closes kToday tabs idle longer than max_idle_ms
  TabIdVector ArchiveStaleTodayTabs(int64_t now_epoch_ms, int64_t max_idle_ms);

  bool SeedAXTree(uint64_t tab_id,
                  const std::string& selected_text,
                  const AXNodeVector& nodes);
  TabSnapshotRecord CaptureDiaSemanticSnapshot(uint64_t tab_id) const;

  // Dia security gate: blocks unconfirmed agent mutations on sensitive fields/buttons
  AgentActionSecurityVerdict EvaluateAgentActionGate(
      uint64_t tab_id,
      int32_t target_node_id,
      bool user_confirmed_sensitive) const;

  static std::string NormalizeInternalUrl(const std::string& raw_url);
  static OmniboxResolution ClassifyOmniboxInput(
      const std::string& raw_input,
      const std::string& search_engine = "google");

 private:
  struct HistoryEntry {
    std::string url;
    std::string title;
  };

  struct InternalTabState {
    uint64_t tab_id = 0;
    std::string space_id;
    TabTierCpp tier = TabTierCpp::kToday;
    std::string url;
    std::string title;
    std::string selected_text;
    int64_t last_active_epoch_ms = 0;
    std::vector<HistoryEntry> history;
    size_t history_index = 0;
    AXNodeVector ax_nodes;
  };

  std::string chromium_version_;
  uint64_t next_tab_id_ = 1;
  std::unordered_map<std::string, SpaceProfileConfig> space_profiles_;
  std::unordered_map<uint64_t, InternalTabState> tabs_;
};

}  // namespace arko::chromium

#endif  // ARKO_CHROMIUM_BRIDGE_HPP_
