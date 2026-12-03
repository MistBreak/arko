#ifndef ARKO_CHROMIUM_BRIDGE_HPP_
#define ARKO_CHROMIUM_BRIDGE_HPP_

#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

namespace arko::chromium {

struct EngineBuildInfo {
  std::string chromium_version;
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

struct TabSnapshotRecord {
  uint64_t tab_id = 0;
  std::string space_id;
  std::string url;
  std::string title;
  std::string selected_text;
  std::vector<AXNodeRecord> ax_nodes;
};

class ChromiumHostEngine {
 public:
  ChromiumHostEngine();
  explicit ChromiumHostEngine(std::string chromium_version);

  EngineBuildInfo GetBuildInfo() const;

  bool RegisterSpaceProfile(const SpaceProfileConfig& config);
  bool HasSpaceProfile(const std::string& space_id) const;
  std::string ProfileDirectoryForSpace(const std::string& space_id) const;

  uint64_t CreateTabSurface(const std::string& space_id,
                            const std::string& initial_url);
  bool NavigateTab(uint64_t tab_id,
                   const std::string& url,
                   const std::string& title);
  bool CloseTabSurface(uint64_t tab_id);
  size_t ActiveTabCount() const;

  bool SeedAXTree(uint64_t tab_id,
                  const std::string& selected_text,
                  const std::vector<AXNodeRecord>& nodes);
  TabSnapshotRecord CaptureDiaSemanticSnapshot(uint64_t tab_id) const;

  static std::string NormalizeInternalUrl(const std::string& raw_url);

 private:
  struct InternalTabState {
    uint64_t tab_id = 0;
    std::string space_id;
    std::string url;
    std::string title;
    std::string selected_text;
    std::vector<AXNodeRecord> ax_nodes;
  };

  std::string chromium_version_;
  uint64_t next_tab_id_ = 1;
  std::unordered_map<std::string, SpaceProfileConfig> space_profiles_;
  std::unordered_map<uint64_t, InternalTabState> tabs_;
};

}  // namespace arko::chromium

#endif  // ARKO_CHROMIUM_BRIDGE_HPP_
