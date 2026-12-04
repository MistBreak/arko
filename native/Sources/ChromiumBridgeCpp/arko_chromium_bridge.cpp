#include "arko_chromium_bridge.hpp"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <dlfcn.h>
#include <filesystem>
#include <iomanip>
#include <sstream>

namespace arko::chromium {
namespace {

std::string TrimAscii(const std::string& input) {
  size_t first = 0;
  while (first < input.size() &&
         std::isspace(static_cast<unsigned char>(input[first]))) {
    ++first;
  }
  size_t last = input.size();
  while (last > first &&
         std::isspace(static_cast<unsigned char>(input[last - 1]))) {
    --last;
  }
  return input.substr(first, last - first);
}

std::string ToLowerAscii(std::string s) {
  for (char& c : s) {
    c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  }
  return s;
}

std::string UrlEncodeComponent(const std::string& value) {
  std::ostringstream escaped;
  escaped.fill('0');
  escaped << std::hex << std::uppercase;
  for (unsigned char c : value) {
    if (std::isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~') {
      escaped << c;
    } else if (c == ' ') {
      escaped << '+';
    } else {
      escaped << '%' << std::setw(2) << static_cast<int>(c);
    }
  }
  return escaped.str();
}

bool LooksLikeHostOrDomain(const std::string& token) {
  if (token.empty() || token.find(' ') != std::string::npos) {
    return false;
  }
  const size_t slash_pos = token.find('/');
  const std::string host_port =
      slash_pos == std::string::npos ? token : token.substr(0, slash_pos);
  const size_t colon_pos = host_port.find(':');
  const std::string host =
      colon_pos == std::string::npos ? host_port : host_port.substr(0, colon_pos);

  const std::string lower_host = ToLowerAscii(host);
  if (lower_host == "localhost" || lower_host == "127.0.0.1" ||
      lower_host == "0.0.0.0") {
    return true;
  }
  const size_t dot = lower_host.rfind('.');
  if (dot == std::string::npos || dot == 0 || dot + 2 > lower_host.size()) {
    return false;
  }
  const std::string tld = lower_host.substr(dot + 1);
  if (tld.size() < 2) {
    return false;
  }
  for (unsigned char c : tld) {
    if (!std::isalpha(c)) {
      return false;
    }
  }
  return true;
}

bool IsNaturalLanguageAiPrompt(const std::string& trimmed) {
  if (trimmed.empty()) return false;
  if (trimmed[0] == '?' || trimmed[0] == '/' || trimmed.rfind("@tab", 0) == 0 ||
      trimmed.rfind("@page", 0) == 0 || trimmed.rfind("@selection", 0) == 0) {
    return true;
  }
  const std::string lower = ToLowerAscii(trimmed);
  if (trimmed.back() == '?' || trimmed.find("？") != std::string::npos) {
    return true;
  }
  static const char* kAiPrefixes[] = {
      "summarize ", "explain ", "translate ", "compare ", "write ",
      "帮我",       "总结",     "翻译",       "对比",     "解释"};
  for (const char* prefix : kAiPrefixes) {
    if (lower.rfind(prefix, 0) == 0) {
      return true;
    }
  }
  return false;
}

bool ContainsSensitiveKeyword(const std::string& text) {
  const std::string lower = ToLowerAscii(text);
  static const char* kSensitiveTerms[] = {
      "password", "passcode", "credit card", "card number", "cvv",
      "checkout", "pay now",  "wire transfer", "delete account", "remove repo",
      "密码",     "支付",     "付款",          "转账",           "删除账号"};
  for (const char* term : kSensitiveTerms) {
    if (lower.find(term) != std::string::npos) {
      return true;
    }
  }
  return false;
}

std::string BuildSearchUrl(const std::string& query, const std::string& engine) {
  const std::string encoded = UrlEncodeComponent(query);
  const std::string lower_engine = ToLowerAscii(engine);
  if (lower_engine == "duckduckgo") {
    return "https://duckduckgo.com/?q=" + encoded;
  }
  if (lower_engine == "bing") {
    return "https://www.bing.com/search?q=" + encoded;
  }
  if (lower_engine == "perplexity") {
    return "https://www.perplexity.ai/search?q=" + encoded;
  }
  return "https://www.google.com/search?q=" + encoded;
}

}  // namespace

ChromiumHostEngine::ChromiumHostEngine()
    : chromium_version_(kUpstreamChromiumVersion) {}

ChromiumHostEngine::ChromiumHostEngine(std::string chromium_version)
    : chromium_version_(std::move(chromium_version)) {}

EngineBuildInfo ChromiumHostEngine::GetBuildInfo() const {
  EngineBuildInfo info;
  info.chromium_version = chromium_version_;
  info.chromium_milestone = kUpstreamChromiumMilestone;
  info.chromium_commit = kUpstreamChromiumCommit;
  info.internal_scheme = "arko";
  info.extensions_enabled = true;
  info.widevine_enabled = true;
  info.dia_mojo_ai_enabled = true;
  info.swift_appkit_shell_enabled = true;
  return info;
}

FrameworkLinkageStatus ChromiumHostEngine::ProbeFrameworkLinkage(
    const std::string& explicit_framework_path) const {
  FrameworkLinkageStatus status;
  std::vector<std::string> candidates;
  if (!explicit_framework_path.empty()) {
    candidates.push_back(explicit_framework_path);
  }
  if (const char* env_path = std::getenv("ARKO_CHROMIUM_FRAMEWORK_PATH")) {
    if (*env_path != '\0') {
      candidates.emplace_back(env_path);
    }
  }
  candidates.emplace_back(
      "chromium/out/Release/Chromium Framework.framework/Chromium Framework");
  candidates.emplace_back(
      "chromium/sdk/Release/Chromium Embedded Framework.framework/Chromium Embedded Framework");

  for (const auto& path : candidates) {
    std::error_code ec;
    if (!std::filesystem::exists(path, ec)) {
      continue;
    }
    void* handle = dlopen(path.c_str(), RTLD_LAZY | RTLD_LOCAL);
    if (handle != nullptr) {
      dlclose(handle);
      status.linked_custom_chromium = true;
      status.backend_mode = "chromium_m159_framework";
      status.resolved_framework_path = path;
      status.detail = "Loaded custom Chromium M" +
                      std::to_string(kUpstreamChromiumMilestone) +
                      " dynamic framework";
      return status;
    }
  }

  status.linked_custom_chromium = false;
  status.backend_mode = "swift_appkit_isolated_websurface_bridge";
  status.resolved_framework_path = "";
  status.detail =
      "Running Swift 6 + C++20 Host Core with isolated macOS WebSurface "
      "(set ARKO_CHROMIUM_FRAMEWORK_PATH once chromium/src M" +
      std::to_string(kUpstreamChromiumMilestone) + " build completes)";
  return status;
}

std::string ChromiumHostEngine::NormalizeInternalUrl(const std::string& raw_url) {
  const std::string trimmed = TrimAscii(raw_url);
  if (trimmed.empty() || trimmed == "dia://newtab") {
    return "arko://newtab";
  }
  constexpr const char* kLegacyPrefix = "dia://";
  if (trimmed.rfind(kLegacyPrefix, 0) == 0) {
    return "arko://" + trimmed.substr(6);
  }
  return trimmed;
}

OmniboxResolution ChromiumHostEngine::ClassifyOmniboxInput(
    const std::string& raw_input,
    const std::string& search_engine) {
  OmniboxResolution res;
  const std::string trimmed = TrimAscii(raw_input);
  res.display_query = trimmed;

  if (trimmed.empty()) {
    res.intent = OmniboxIntentKind::kInternalRoute;
    res.normalized_target = "arko://newtab";
    return res;
  }

  const std::string lower = ToLowerAscii(trimmed);
  if (lower.rfind("javascript:", 0) == 0 || lower.rfind("vbscript:", 0) == 0 ||
      lower.rfind("data:text/html", 0) == 0) {
    res.intent = OmniboxIntentKind::kBlockedUnsafeScheme;
    res.normalized_target = "about:blank";
    res.safe = false;
    return res;
  }

  if (lower.rfind("arko://", 0) == 0 || lower.rfind("dia://", 0) == 0) {
    res.intent = OmniboxIntentKind::kInternalRoute;
    res.normalized_target = NormalizeInternalUrl(trimmed);
    return res;
  }

  if (lower.rfind("https://", 0) == 0 || lower.rfind("http://", 0) == 0) {
    res.intent = OmniboxIntentKind::kDirectUrl;
    res.normalized_target = trimmed;
    return res;
  }

  if (LooksLikeHostOrDomain(trimmed)) {
    res.intent = OmniboxIntentKind::kDirectUrl;
    const bool is_local =
        lower.rfind("localhost", 0) == 0 || lower.rfind("127.0.0.1", 0) == 0 ||
        lower.rfind("0.0.0.0", 0) == 0;
    res.normalized_target = (is_local ? "http://" : "https://") + trimmed;
    return res;
  }

  if (IsNaturalLanguageAiPrompt(trimmed)) {
    res.intent = OmniboxIntentKind::kDiaAiPrompt;
    res.normalized_target = "arko://chat/prompt";
    if (trimmed[0] == '?') {
      res.display_query = TrimAscii(trimmed.substr(1));
    }
    return res;
  }

  res.intent = OmniboxIntentKind::kWebSearch;
  res.normalized_target = BuildSearchUrl(trimmed, search_engine);
  return res;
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
                                              const std::string& initial_url,
                                              TabTierCpp tier,
                                              int64_t now_epoch_ms) {
  if (!HasSpaceProfile(space_id)) {
    return 0;
  }
  const uint64_t id = next_tab_id_++;
  InternalTabState state;
  state.tab_id = id;
  state.space_id = space_id;
  state.tier = tier;
  state.url = NormalizeInternalUrl(initial_url);
  state.title = state.url == "arko://newtab" ? "New Tab" : state.url;
  state.last_active_epoch_ms = now_epoch_ms;
  state.history.push_back({state.url, state.title});
  state.history_index = 0;
  tabs_[id] = std::move(state);
  return id;
}

bool ChromiumHostEngine::SetTabTier(uint64_t tab_id, TabTierCpp tier) {
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end()) return false;
  it->second.tier = tier;
  return true;
}

bool ChromiumHostEngine::TouchTabActivity(uint64_t tab_id, int64_t now_epoch_ms) {
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end()) return false;
  it->second.last_active_epoch_ms = now_epoch_ms;
  return true;
}

bool ChromiumHostEngine::NavigateTab(uint64_t tab_id,
                                     const std::string& url,
                                     const std::string& title,
                                     int64_t now_epoch_ms) {
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end()) {
    return false;
  }
  const std::string normalized = NormalizeInternalUrl(url);
  const std::string lower = ToLowerAscii(normalized);
  if (lower.rfind("javascript:", 0) == 0 || lower.rfind("vbscript:", 0) == 0) {
    return false;
  }

  auto& tab = it->second;
  const std::string resolved_title = title.empty() ? normalized : title;
  if (tab.history.empty() || tab.history[tab.history_index].url != normalized) {
    if (tab.history_index + 1 < tab.history.size()) {
      tab.history.erase(tab.history.begin() + static_cast<ptrdiff_t>(tab.history_index + 1),
                        tab.history.end());
    }
    tab.history.push_back({normalized, resolved_title});
    tab.history_index = tab.history.size() - 1;
  } else {
    tab.history[tab.history_index].title = resolved_title;
  }

  tab.url = normalized;
  tab.title = resolved_title;
  if (now_epoch_ms > 0) {
    tab.last_active_epoch_ms = now_epoch_ms;
  }
  return true;
}

bool ChromiumHostEngine::CanGoBack(uint64_t tab_id) const {
  auto it = tabs_.find(tab_id);
  return it != tabs_.end() && it->second.history_index > 0;
}

bool ChromiumHostEngine::CanGoForward(uint64_t tab_id) const {
  auto it = tabs_.find(tab_id);
  return it != tabs_.end() &&
         (it->second.history_index + 1 < it->second.history.size());
}

bool ChromiumHostEngine::GoBack(uint64_t tab_id) {
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end() || it->second.history_index == 0) {
    return false;
  }
  auto& tab = it->second;
  --tab.history_index;
  tab.url = tab.history[tab.history_index].url;
  tab.title = tab.history[tab.history_index].title;
  return true;
}

bool ChromiumHostEngine::GoForward(uint64_t tab_id) {
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end() ||
      it->second.history_index + 1 >= it->second.history.size()) {
    return false;
  }
  auto& tab = it->second;
  ++tab.history_index;
  tab.url = tab.history[tab.history_index].url;
  tab.title = tab.history[tab.history_index].title;
  return true;
}

bool ChromiumHostEngine::CloseTabSurface(uint64_t tab_id) {
  return tabs_.erase(tab_id) > 0;
}

size_t ChromiumHostEngine::ActiveTabCount() const {
  return tabs_.size();
}

TabIdVector ChromiumHostEngine::ArchiveStaleTodayTabs(int64_t now_epoch_ms,
                                                      int64_t max_idle_ms) {
  TabIdVector archived;
  if (max_idle_ms <= 0) return archived;

  for (auto it = tabs_.begin(); it != tabs_.end();) {
    const auto& tab = it->second;
    if (tab.tier == TabTierCpp::kToday && tab.last_active_epoch_ms > 0 &&
        (now_epoch_ms - tab.last_active_epoch_ms) >= max_idle_ms) {
      archived.push_back(tab.tab_id);
      it = tabs_.erase(it);
    } else {
      ++it;
    }
  }
  std::sort(archived.begin(), archived.end());
  return archived;
}

bool ChromiumHostEngine::SeedAXTree(uint64_t tab_id,
                                    const std::string& selected_text,
                                    const AXNodeVector& nodes) {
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
  const auto& tab = it->second;
  snapshot.tab_id = tab.tab_id;
  snapshot.space_id = tab.space_id;
  snapshot.tier = tab.tier;
  snapshot.url = tab.url;
  snapshot.title = tab.title;
  snapshot.selected_text = tab.selected_text;
  snapshot.can_go_back = CanGoBack(tab_id);
  snapshot.can_go_forward = CanGoForward(tab_id);
  snapshot.last_active_epoch_ms = tab.last_active_epoch_ms;
  snapshot.ax_nodes = tab.ax_nodes;
  return snapshot;
}

AgentActionSecurityVerdict ChromiumHostEngine::EvaluateAgentActionGate(
    uint64_t tab_id,
    int32_t target_node_id,
    bool user_confirmed_sensitive) const {
  AgentActionSecurityVerdict verdict;
  auto it = tabs_.find(tab_id);
  if (it == tabs_.end()) {
    verdict.allowed = false;
    verdict.reason = "Tab surface does not exist";
    return verdict;
  }

  for (const auto& node : it->second.ax_nodes) {
    if (node.node_id != target_node_id) continue;
    const bool is_sensitive =
        ToLowerAscii(node.role) == "password" ||
        ContainsSensitiveKeyword(node.label) ||
        ContainsSensitiveKeyword(node.role);

    if (is_sensitive && !user_confirmed_sensitive) {
      verdict.allowed = false;
      verdict.requires_user_confirmation = true;
      verdict.reason =
          "Sensitive target (" + node.label +
          ") requires explicit user confirmation before agent execution";
      return verdict;
    }
    verdict.allowed = true;
    verdict.requires_user_confirmation = false;
    verdict.reason = "Allowed";
    return verdict;
  }

  verdict.allowed = false;
  verdict.reason = "Target AXNode ID not found in active semantic snapshot";
  return verdict;
}

}  // namespace arko::chromium
