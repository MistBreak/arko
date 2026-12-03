#include "arko_chromium_bridge.hpp"

namespace arko::chromium {

ChromiumHostEngine::ChromiumHostEngine()
    : chromium_version_("136.0.7103.93") {}

ChromiumHostEngine::ChromiumHostEngine(std::string chromium_version)
    : chromium_version_(std::move(chromium_version)) {}

EngineBuildInfo ChromiumHostEngine::GetBuildInfo() const {
  EngineBuildInfo info;
  info.chromium_version = chromium_version_;
  info.internal_scheme = "arko";
  info.extensions_enabled = true;
  info.widevine_enabled = true;
  info.dia_mojo_ai_enabled = true;
  info.swift_appkit_shell_enabled = true;
  return info;
}

std::string ChromiumHostEngine::NormalizeInternalUrl(const std::string& raw_url) {
  constexpr const char* kLegacyPrefix = "dia://";
  if (raw_url.rfind(kLegacyPrefix, 0) == 0) {
    return "arko://" + raw_url.substr(6);
  }
  if (raw_url.empty()) {
    return "arko://newtab";
  }
  return raw_url;
}

bool ChromiumHostEngine::RegisterSpaceProfile(const SpaceProfileConfig& config) {
  if (config.space_id.empty() || config.profile_dir.empty()) {
    return false;
  }
  space_profiles_[config.space_id] = config;
  return true;
}

bool ChromiumHostEngine::HasSpaceProfile(const std::string& space_id) const {
  return space_profiles_.find(space_id) != space_profiles_.end();
}

std::string ChromiumHostEngine::ProfileDirectoryForSpace(
    const std::string& space_id) const {
  auto it = space_profiles_.find(space_id);
  if (it == space_profiles_.end()) {
    return "";
  }
  return it->second.profile_dir;
}

uint64_t ChromiumHostEngine::CreateTabSurface(const std::string& space_id,
                                              const std::string& initial_url) {
  if (!HasSpaceProfile(space_id)) {
    return 0;
  }
  const uint64_t id = next_tab_id_++;
  InternalTabState state;
  state.tab_id = id;
  state.space_id = space_id;
  state.url = NormalizeInternalUrl(initial_url);
  state.title = state.url == "arko://newtab" ? "New Tab" : state.url;
  tabs_[id] = std::move(state);
  return id;
}

bool ChromiumHostEngine::NavigateTab(uint64_t tab_id,
                                     const std::string& url,
                                     const std::string& title) {
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end()) {
    return false;
  }
  it->second.url = NormalizeInternalUrl(url);
  it->second.title = title.empty() ? it->second.url : title;
  return true;
}

bool ChromiumHostEngine::CloseTabSurface(uint64_t tab_id) {
  return tabs_.erase(tab_id) > 0;
}

size_t ChromiumHostEngine::ActiveTabCount() const {
  return tabs_.size();
}

bool ChromiumHostEngine::SeedAXTree(uint64_t tab_id,
                                    const std::string& selected_text,
                                    const std::vector<AXNodeRecord>& nodes) {
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end()) {
    return false;
  }
  it->second.selected_text = selected_text;
  it->second.ax_nodes = nodes;
  return true;
}

TabSnapshotRecord ChromiumHostEngine::CaptureDiaSemanticSnapshot(
    uint64_t tab_id) const {
  TabSnapshotRecord snapshot;
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end()) {
    return snapshot;
  }
  snapshot.tab_id = it->second.tab_id;
  snapshot.space_id = it->second.space_id;
  snapshot.url = it->second.url;
  snapshot.title = it->second.title;
  snapshot.selected_text = it->second.selected_text;
  snapshot.ax_nodes = it->second.ax_nodes;
  return snapshot;
}

}  // namespace arko::chromium
