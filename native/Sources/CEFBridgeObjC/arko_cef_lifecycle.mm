// Copyright 2026 MistBreak.
// CEF M156 Browser Process Lifecycle, Seatbelt Sandbox Configuration,
// 120Hz Persistent CFRunLoop Pump, Multi-Profile Chromium `Profile` Contexts,
// & Bidirectional Cross-Engine Cookie Sync (`CefCookieManager` <-> `WKHTTPCookieStore`).

#import <AppKit/AppKit.h>
#import <Cocoa/Cocoa.h>
#import <Foundation/Foundation.h>
#include <os/lock.h>
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mach-o/dyld.h>
#include <memory>
#include <sstream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "arko_cef_bridge.h"
#include "arko_cef_internal.h"

namespace arko_adblock_core {

std::atomic<bool> g_adblock_enabled{true};
os_unfair_lock g_adblock_lock = OS_UNFAIR_LOCK_INIT;
std::unordered_set<std::string>* g_adblock_disabled_domains = nullptr;

// High-latency third-party ad, telemetry, beacon & session-replay domains (Global + CN).
// Evaluated strictly for THIRD-PARTY subresources in O(depth) (~2-3 hash probes max).
constexpr std::string_view kBlockedThirdPartyTrackerDomains[] = {
    "doubleclick.net",         "googlesyndication.com",
    "googleadservices.com",    "google-analytics.com",
    "googletagmanager.com",    "googletagservices.com",
    "2mdn.net",                "connect.facebook.net",
    "adnxs.com",               "criteo.com",
    "criteo.net",              "taboola.com",
    "outbrain.com",            "rubiconproject.com",
    "pubmatic.com",            "openx.net",
    "adsrvr.org",              "moatads.com",
    "scorecardresearch.com",   "quantserve.com",
    "hotjar.com",              "clarity.ms",
    "amazon-adsystem.com",     "bat.bing.com",
    "ads-twitter.com",         "analytics.tiktok.com",
    "adroll.com",              "casalemedia.com",
    "indexww.com",             "3lift.com",
    "sharethrough.com",        "teads.tv",
    "smartadserver.com",       "liadm.com",
    "rlcdn.com",               "krxd.net",
    "bluekai.com",             "demdex.net",
    "omtrdc.net",              "adform.net",
    "bidswitch.net",           "advertising.com",
    "fullstory.com",           "mouseflow.com",
    "luckyorange.net",         "inspectlet.com",
    "hm.baidu.com",            "pos.baidu.com",
    "cpro.baidu.com",          "eclick.baidu.com",
    "dup.baidustatic.com",     "cnzz.com",
    "umeng.com",               "umengcloud.com",
    "tanx.com",                "mmstat.com",
    "mediav.com",              "miaozhen.com",
    "admaster.com.cn",         "gridsumdissector.com",
    "allyes.com"};

const std::unordered_set<std::string_view>& BlockedTrackerDomainSet() {
  static std::unordered_set<std::string_view>* s_set = nullptr;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    s_set = new std::unordered_set<std::string_view>(
        std::begin(kBlockedThirdPartyTrackerDomains),
        std::end(kBlockedThirdPartyTrackerDomains));
  });
  return *s_set;
}

// Zero-allocation ASCII lowercased host extraction into caller-owned stack buffer.
std::string_view ExtractLowerHostStack(std::string_view url,
                                       char (&out_buf)[256]) {
  const size_t scheme_pos = url.find("://");
  if (scheme_pos == std::string_view::npos) return {};
  const std::string_view scheme = url.substr(0, scheme_pos);
  if (scheme != "http" && scheme != "https" && scheme != "HTTP" &&
      scheme != "HTTPS") {
    return {};
  }
  std::string_view rest = url.substr(scheme_pos + 3);
  const size_t path_pos = rest.find_first_of("/:?#");
  if (path_pos != std::string_view::npos) {
    rest = rest.substr(0, path_pos);
  }
  const size_t at_pos = rest.rfind('@');
  if (at_pos != std::string_view::npos) {
    rest = rest.substr(at_pos + 1);
  }
  while (!rest.empty() && rest.back() == '.') {
    rest.remove_suffix(1);
  }
  if (rest.empty() || rest.size() >= sizeof(out_buf)) return {};
  for (size_t i = 0; i < rest.size(); ++i) {
    const unsigned char c = static_cast<unsigned char>(rest[i]);
    out_buf[i] = static_cast<char>((c >= 'A' && c <= 'Z') ? (c | 0x20) : c);
  }
  std::string_view host(out_buf, rest.size());
  if (host.size() > 4 && host.compare(0, 4, "www.") == 0) {
    host.remove_prefix(4);
  }
  return host;
}

bool HostMatchesDomainSuffix(std::string_view host, std::string_view domain) {
  if (host.empty() || domain.empty()) return false;
  if (host == domain) return true;
  if (host.size() > domain.size() &&
      host.compare(host.size() - domain.size(), domain.size(), domain) == 0 &&
      host[host.size() - domain.size() - 1] == '.') {
    return true;
  }
  return false;
}

// Zero-allocation registrable domain (`eTLD+1`) slice supporting common 2-part public suffixes.
std::string_view ExtractRegistrableSiteView(std::string_view host) {
  const size_t last_dot = host.rfind('.');
  if (last_dot == std::string_view::npos || last_dot == 0) {
    return host;
  }
  const size_t second_last_dot = host.rfind('.', last_dot - 1);
  if (second_last_dot == std::string_view::npos) {
    return host;
  }
  const std::string_view tail2 = host.substr(second_last_dot + 1);
  const bool is_multipart_tld =
      tail2 == "com.cn" || tail2 == "net.cn" || tail2 == "org.cn" ||
      tail2 == "gov.cn" || tail2 == "com.hk" || tail2 == "com.tw" ||
      tail2 == "co.uk" || tail2 == "org.uk" || tail2 == "co.jp" ||
      tail2 == "co.kr" || tail2 == "com.au" || tail2 == "com.sg";
  if (is_multipart_tld) {
    if (second_last_dot == 0) return host;
    const size_t third_last_dot = host.rfind('.', second_last_dot - 1);
    return (third_last_dot == std::string_view::npos)
               ? host
               : host.substr(third_last_dot + 1);
  }
  return host.substr(second_last_dot + 1);
}

std::string_view MatchDomainSuffixInSet(
    std::string_view host,
    const std::unordered_set<std::string_view>& domain_set) {
  std::string_view cur = host;
  while (!cur.empty()) {
    auto it = domain_set.find(cur);
    if (it != domain_set.end()) {
      return *it;
    }
    const size_t dot = cur.find('.');
    if (dot == std::string_view::npos) break;
    cur.remove_prefix(dot + 1);
  }
  return {};
}

bool ShouldBlockThirdPartyURLImpl(std::string_view request_url,
                                  std::string_view page_or_initiator_url) {
  if (!g_adblock_enabled.load(std::memory_order_relaxed)) {
    return false;
  }
  char req_buf[256];
  const std::string_view req_host = ExtractLowerHostStack(request_url, req_buf);
  if (req_host.empty()) {
    return false;
  }

  // Fast O(1) same-host check before hash probing when initiator is same host!
  char page_buf[256];
  const std::string_view page_host =
      ExtractLowerHostStack(page_or_initiator_url, page_buf);
  if (page_host.empty() || req_host == page_host) {
    return false;
  }

  const std::string_view matched_tracker =
      MatchDomainSuffixInSet(req_host, BlockedTrackerDomainSet());
  if (matched_tracker.empty()) {
    return false;
  }

  if (HostMatchesDomainSuffix(page_host, matched_tracker) ||
      ExtractRegistrableSiteView(req_host) ==
          ExtractRegistrableSiteView(page_host)) {
    return false;
  }

  os_unfair_lock_lock(&g_adblock_lock);
  bool allowlisted = false;
  if (g_adblock_disabled_domains && !g_adblock_disabled_domains->empty()) {
    std::string_view cur = page_host;
    while (!cur.empty()) {
      if (g_adblock_disabled_domains->find(std::string(cur)) !=
          g_adblock_disabled_domains->end()) {
        allowlisted = true;
        break;
      }
      const size_t dot = cur.find('.');
      if (dot == std::string_view::npos) break;
      cur.remove_prefix(dot + 1);
    }
  }
  os_unfair_lock_unlock(&g_adblock_lock);
  return !allowlisted;
}

void SetAdblockRulesImpl(bool enabled, const char* disabled_domains_csv) {
  g_adblock_enabled.store(enabled, std::memory_order_relaxed);
  std::unordered_set<std::string> parsed;
  if (disabled_domains_csv && *disabled_domains_csv != '\0') {
    std::stringstream ss(disabled_domains_csv);
    std::string item;
    while (std::getline(ss, item, ',')) {
      std::string clean;
      clean.reserve(item.size());
      for (unsigned char c : item) {
        if (!std::isspace(c)) {
          clean.push_back(
              static_cast<char>((c >= 'A' && c <= 'Z') ? (c | 0x20) : c));
        }
      }
      while (!clean.empty() && clean.back() == '.') {
        clean.pop_back();
      }
      if (clean.size() > 4 && clean.compare(0, 4, "www.") == 0) {
        clean.erase(0, 4);
      }
      if (!clean.empty()) {
        parsed.insert(std::move(clean));
      }
    }
  }
  os_unfair_lock_lock(&g_adblock_lock);
  if (!g_adblock_disabled_domains) {
    g_adblock_disabled_domains = new std::unordered_set<std::string>();
  }
  *g_adblock_disabled_domains = std::move(parsed);
  os_unfair_lock_unlock(&g_adblock_lock);
}

}  // namespace arko_adblock_core

extern "C" {

void arko_cef_set_adblock_rules(bool enabled, const char* disabled_domains_csv) {
  arko_adblock_core::SetAdblockRulesImpl(enabled, disabled_domains_csv);
}

bool arko_cef_should_block_third_party_url(const char* request_url,
                                           const char* page_or_initiator_url) {
  if (!request_url || !page_or_initiator_url) return false;
  return arko_adblock_core::ShouldBlockThirdPartyURLImpl(request_url,
                                                         page_or_initiator_url);
}

}  // extern "C"

#if defined(ARKO_HAS_CEF_SDK)

#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_command_line.h"
#include "include/cef_cookie.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_request_handler.h"
#include "include/cef_version.h"
#include "include/cef_version_info.h"
#include "include/wrapper/cef_helpers.h"
#include "include/wrapper/cef_library_loader.h"

@interface ArkoCefApplication : NSApplication <CefAppProtocol> {
 @private
  BOOL handlingSendEvent_;
}
@end

@implementation ArkoCefApplication

- (BOOL)isHandlingSendEvent {
  return handlingSendEvent_;
}

- (void)setHandlingSendEvent:(BOOL)handlingSendEvent {
  handlingSendEvent_ = handlingSendEvent;
}

// Arko hosts web content inside borderless `CEF_RUNTIME_STYLE_CHROME` child
// NSWindows layered above the SwiftUI main window. Clicking from one of these
// windows into another (sidebar -> page, page -> sidebar) lands on a non-key
// window, where AppKit only forwards the click if the hit view opts into
// `acceptsFirstMouse:` (SwiftUI internals and Chromium's
// RenderWidgetHostViewCocoa usually don't), so the first click is swallowed
// and only makes the window key. Promote the target window to key before
// dispatching, so every in-app click goes straight through.
static BOOL ArkoIsPointOnStandardWindowButtons(NSWindow* win,
                                               NSPoint windowPoint) {
  const NSWindowButton buttonTypes[] = {NSWindowCloseButton,
                                        NSWindowMiniaturizeButton,
                                        NSWindowZoomButton};
  for (NSWindowButton kind : buttonTypes) {
    NSButton* btn = [win standardWindowButton:kind];
    if (btn && !btn.isHidden) {
      NSPoint pt = [btn convertPoint:windowPoint fromView:nil];
      if (NSPointInRect(pt, NSInsetRect(btn.bounds, -2.0, -2.0))) {
        return YES;
      }
    }
  }
  return NO;
}

static BOOL ArkoSharesTopLevelWindowTree(NSWindow* a, NSWindow* b) {
  if (!a || !b) {
    return NO;
  }
  NSWindow* rootA = a;
  while (rootA.parentWindow) {
    rootA = rootA.parentWindow;
  }
  NSWindow* rootB = b;
  while (rootB.parentWindow) {
    rootB = rootB.parentWindow;
  }
  return rootA == rootB;
}

static BOOL ArkoShouldPromoteWindowForMouseDown(NSApplication* app,
                                                NSEvent* event) {
  const NSEventType type = event.type;
  if (type != NSEventTypeLeftMouseDown && type != NSEventTypeRightMouseDown &&
      type != NSEventTypeOtherMouseDown) {
    return NO;
  }
  NSWindow* target = event.window;
  if (!target || target.isKeyWindow || !target.isVisible ||
      target.ignoresMouseEvents || !target.canBecomeKeyWindow) {
    return NO;
  }
  // Keep macOS cross-app activation semantics, ⌘-click (click without
  // activating), and separate `⌘N` top-level windows untouched; only promote
  // seamlessly between child/parent layers of the active browser window.
  if (!app.isActive || app.modalWindow != nil ||
      (event.modifierFlags & NSEventModifierFlagCommand) != 0) {
    return NO;
  }
  if (target.attachedSheet != nil ||
      ArkoIsPointOnStandardWindowButtons(target, event.locationInWindow)) {
    return NO;
  }
  NSWindow* currentKey = app.keyWindow;
  if (currentKey != nil) {
    if (currentKey.attachedSheet != nil || currentKey.isSheet) {
      return NO;
    }
    if (!ArkoSharesTopLevelWindowTree(target, currentKey)) {
      return NO;
    }
  }
  return YES;
}

- (void)sendEvent:(NSEvent*)event {
  CefScopedSendingEvent sendingEventScoper;
  if (ArkoShouldPromoteWindowForMouseDown(self, event)) {
    [event.window makeKeyWindow];
  }
  [super sendEvent:event];
}

@end

namespace arko_cef_internal {

ArkoCefCallbacks g_callbacks = {};
std::atomic<bool> g_cef_initialized{false};
std::atomic<int> g_loading_surface_count{0};

namespace {

std::unique_ptr<CefScopedLibraryLoader> g_cef_loader;
bool g_sandbox_enabled = false;
std::string g_root_cache_path;
std::string g_autoload_extension_paths;
std::string g_runtime_chromium_version =
    std::to_string(CHROME_VERSION_MAJOR) + "." +
    std::to_string(CHROME_VERSION_MINOR) + "." +
    std::to_string(CHROME_VERSION_BUILD) + "." +
    std::to_string(CHROME_VERSION_PATCH);

os_unfair_lock g_pump_lock = OS_UNFAIR_LOCK_INIT;
CFRunLoopRef g_main_runloop = nullptr;
CFRunLoopSourceRef g_pump_source = nullptr;
CFRunLoopTimerRef g_pump_timer = nullptr;
bool g_is_pumping_work = false;
std::atomic<bool> g_reentrancy_detected{false};
bool g_timer_pending = false;
CFAbsoluteTime g_scheduled_fire_time = 0.0;

os_unfair_lock g_context_lock = OS_UNFAIR_LOCK_INIT;
std::unordered_map<std::string, CefRefPtr<CefRequestContext>> g_partition_contexts;
std::unordered_map<std::string, CefRefPtr<CefDownloadItemCallback>> g_active_downloads;
std::unordered_map<std::string, CFAbsoluteTime> g_recent_preconnect_ts;

os_unfair_lock g_adblock_handler_lock = OS_UNFAIR_LOCK_INIT;
CefRefPtr<CefResourceRequestHandler> g_shared_cancel_handler;

class ArkoSharedCancelResourceRequestHandler : public CefResourceRequestHandler {
 public:
  ArkoSharedCancelResourceRequestHandler() = default;
  ReturnValue OnBeforeResourceLoad(
      CefRefPtr<CefBrowser> /*browser*/,
      CefRefPtr<CefFrame> /*frame*/,
      CefRefPtr<CefRequest> /*request*/,
      CefRefPtr<CefCallback> /*callback*/) override {
    return RV_CANCEL;
  }

 private:
  IMPLEMENT_REFCOUNTING(ArkoSharedCancelResourceRequestHandler);
};

using arko_adblock_core::ExtractLowerHostStack;

class ArkoNoopResolveCallback : public CefResolveCallback {
 public:
  ArkoNoopResolveCallback() = default;
  void OnResolveCompleted(
      cef_errorcode_t /*result*/,
      const std::vector<CefString>& /*resolved_ips*/) override {}

 private:
  IMPLEMENT_REFCOUNTING(ArkoNoopResolveCallback);
};

std::string CollectValidExtensionLoadPaths() {
  std::vector<std::string> candidates;
  std::unordered_set<std::string> seen;

  auto add_path = [&](const std::string& raw) {
    if (raw.empty()) return;
    std::error_code ec;
    std::filesystem::path p(raw);
    if (std::filesystem::exists(p / "manifest.json", ec)) {
      std::string canonical = std::filesystem::weakly_canonical(p, ec).string();
      if (canonical.empty()) canonical = p.string();
      if (seen.insert(canonical).second) {
        candidates.push_back(canonical);
      }
    }
  };

  if (!g_autoload_extension_paths.empty()) {
    std::stringstream ss(g_autoload_extension_paths);
    std::string item;
    while (std::getline(ss, item, ',')) {
      add_path(item);
    }
  }

  if (!g_root_cache_path.empty()) {
    std::filesystem::path autoload_file =
        std::filesystem::path(g_root_cache_path) / "ArkoExtensions" /
        "autoload_paths.txt";
    std::error_code ec;
    if (std::filesystem::exists(autoload_file, ec)) {
      std::ifstream in(autoload_file);
      std::string line;
      while (std::getline(in, line)) {
        if (!line.empty() && line.back() == '\r') {
          line.pop_back();
        }
        add_path(line);
      }
    }
  }

  std::ostringstream joined;
  for (size_t i = 0; i < candidates.size(); ++i) {
    if (i > 0) joined << ",";
    joined << candidates[i];
  }
  return joined.str();
}

void PumpSourceCallback(void* /*info*/) {
  PerformCefMessagePumpWork();
}

void PumpTimerCallback(CFRunLoopTimerRef /*timer*/, void* /*info*/) {
  PerformCefMessagePumpWork();
}

void EnsurePersistentMessagePumpInstalledOnMainRunLoop() {
  if (!g_main_runloop) {
    g_main_runloop = CFRunLoopGetMain();
  }
  if (!g_pump_source && g_main_runloop) {
    CFRunLoopSourceContext ctx = {};
    ctx.version = 0;
    ctx.perform = &PumpSourceCallback;
    g_pump_source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx);
    if (g_pump_source) {
      CFRunLoopAddSource(g_main_runloop, g_pump_source, kCFRunLoopCommonModes);
    }
  }
  if (!g_pump_timer && g_main_runloop) {
    g_pump_timer = CFRunLoopTimerCreate(
        kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 1e9, 1e9, 0, 0,
        &PumpTimerCallback, nullptr);
    if (g_pump_timer) {
      CFRunLoopAddTimer(g_main_runloop, g_pump_timer, kCFRunLoopCommonModes);
    }
  }
}

std::string SanitizePartitionFolder(const std::string& raw) {
  std::string out;
  out.reserve(raw.size() + 10);
  uint32_t fnv = 2166136261u;
  for (unsigned char c : raw) {
    fnv ^= static_cast<uint32_t>(c);
    fnv *= 16777619u;
    if (std::isalnum(c) || c == '-' || c == '_') {
      out.push_back(static_cast<char>(std::tolower(c)));
    } else if (c == ':' || c == ' ') {
      out.push_back('_');
    }
  }
  if (out.empty()) {
    out = "default_profile";
  }
  char hex_buf[12];
  std::snprintf(hex_buf, sizeof(hex_buf), "_%08x", fnv);
  out += hex_buf;
  return out;
}

void PurgeStaleChromiumBrowserSessions(const std::string& root_cache_path) {
  if (root_cache_path.empty()) return;
  std::error_code ec;
  const std::filesystem::path root_dir(root_cache_path);
  if (!std::filesystem::exists(root_dir, ec)) return;

  // Arko manages 100% of its own Spaces & Tabs in `arko-native.sqlite3`.
  // Chromium's `Sessions/` SNSS files (`Session_*`, `Tabs_*`) only record top-level
  // unmanaged Chrome `Browser` windows and must never resurrect ghost windows on boot.
  std::filesystem::remove_all(root_dir / "Default" / "Sessions", ec);
  for (const auto& entry : std::filesystem::directory_iterator(root_dir, ec)) {
    if (!entry.is_directory(ec)) continue;
    const std::string dir_name = entry.path().filename().string();
    if (dir_name.rfind("Profile_", 0) == 0) {
      std::filesystem::remove_all(entry.path() / "Sessions", ec);
    }
  }
}

void HideUnmanagedChromeBrowserWindow(CefRefPtr<CefBrowser> browser) {
  if (!browser) return;
  CefRefPtr<CefBrowserHost> host = browser->GetHost();
  if (!host) return;
  id raw_handle = (__bridge id)host->GetWindowHandle();
  NSWindow* win = nil;
  if ([raw_handle isKindOfClass:[NSWindow class]]) {
    win = (NSWindow*)raw_handle;
  } else if ([raw_handle isKindOfClass:[NSView class]]) {
    win = [(NSView*)raw_handle window];
  }
  if (win && win.parentWindow == nil) {
    NSString* cls = NSStringFromClass([win class]) ?: @"";
    if (![cls hasPrefix:@"Arko"]) {
      win.hasShadow = NO;
      win.alphaValue = 0.0;
      win.ignoresMouseEvents = YES;
      [win setFrame:NSMakeRect(-16000, -16000, 120, 120) display:NO];
      [win orderOut:nil];
    }
  }
}

// Intercepts and immediately suppresses any unmanaged top-level Chrome `Browser`
// window spawned outside Arko's explicit `CefBrowserView` surface host (e.g.,
// background MV3 extension `chrome.tabs.create` / `onInstalled` welcome spam,
// Chromium startup session restore, or stray Chrome UI window commands).
class ArkoUnmanagedChromeBrowserSuppressorClient : public CefClient,
                                                   public CefLifeSpanHandler,
                                                   public CefRequestHandler {
 public:
  ArkoUnmanagedChromeBrowserSuppressorClient() = default;

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  bool OnBeforePopup(CefRefPtr<CefBrowser> /*browser*/,
                     CefRefPtr<CefFrame> /*frame*/,
                     int /*popup_id*/,
                     const CefString& /*target_url*/,
                     const CefString& /*target_frame_name*/,
                     WindowOpenDisposition /*target_disposition*/,
                     bool /*user_gesture*/,
                     const CefPopupFeatures& /*popupFeatures*/,
                     CefWindowInfo& /*windowInfo*/,
                     CefRefPtr<CefClient>& /*client*/,
                     CefBrowserSettings& /*settings*/,
                     CefRefPtr<CefDictionaryValue>& /*extra_info*/,
                     bool* /*no_javascript_access*/) override {
    return true;
  }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    CEF_REQUIRE_UI_THREAD();
    if (!browser) return;
    if (CefRefPtr<CefFrame> main_frame = browser->GetMainFrame()) {
      const std::string initial_url = main_frame->GetURL().ToString();
      if (initial_url.rfind("devtools://", 0) == 0) {
        return;
      }
    }
    NSWindow* previous_key_win = [NSApp keyWindow];
    HideUnmanagedChromeBrowserWindow(browser);
    dispatch_async(dispatch_get_main_queue(), ^{
      HideUnmanagedChromeBrowserWindow(browser);
      if (browser) {
        if (CefRefPtr<CefBrowserHost> host = browser->GetHost()) {
          host->CloseBrowser(true);
        }
      }
      if (previous_key_win && previous_key_win.isVisible) {
        NSString* prev_cls = NSStringFromClass([previous_key_win class]) ?: @"";
        if ([prev_cls hasPrefix:@"Arko"]) {
          [previous_key_win makeKeyAndOrderFront:nil];
        }
      }
      ScheduleMessagePumpWorkOnMainRunLoop(0);
    });
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> /*frame*/,
                      CefRefPtr<CefRequest> request,
                      bool /*user_gesture*/,
                      bool /*is_redirect*/) override {
    CEF_REQUIRE_UI_THREAD();
    if (request) {
      const std::string nav_url = request->GetURL().ToString();
      if (nav_url.rfind("devtools://", 0) == 0) {
        return false;
      }
    }
    HideUnmanagedChromeBrowserWindow(browser);
    return true;
  }

 private:
  IMPLEMENT_REFCOUNTING(ArkoUnmanagedChromeBrowserSuppressorClient);
};

class ArkoBrowserProcessApp : public CefApp, public CefBrowserProcessHandler {
 public:
  ArkoBrowserProcessApp()
      : default_unmanaged_client_(
            new ArkoUnmanagedChromeBrowserSuppressorClient()) {}

  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override {
    return this;
  }

  CefRefPtr<CefClient> GetDefaultClient() override {
    return default_unmanaged_client_;
  }

  bool OnAlreadyRunningAppRelaunch(
      CefRefPtr<CefCommandLine> /*command_line*/,
      const CefString& /*current_directory*/) override {
    dispatch_async(dispatch_get_main_queue(), ^{
      [NSApp activateIgnoringOtherApps:YES];
      for (NSWindow* win in [NSApp windows]) {
        NSString* cls = NSStringFromClass([win class]) ?: @"";
        if ([cls hasPrefix:@"Arko"] && win.canBecomeMainWindow) {
          [win makeKeyAndOrderFront:nil];
          break;
        }
      }
    });
    return true;
  }

  void OnBeforeCommandLineProcessing(
      const CefString& process_type,
      CefRefPtr<CefCommandLine> command_line) override {
    if (process_type.empty()) {
      command_line->AppendSwitch("use-mock-keychain");
      command_line->AppendSwitch("no-first-run");
      command_line->AppendSwitch("no-default-browser-check");
      command_line->AppendSwitch("noerrdialogs");
      command_line->AppendSwitch("hide-crash-restore-bubble");
      command_line->AppendSwitch("disable-session-crashed-bubble");
      command_line->AppendSwitch("disable-background-networking");
      command_line->AppendSwitch("disable-component-update");
      command_line->AppendSwitch("disable-sync");
      command_line->AppendSwitch("disable-domain-reliability");
      command_line->AppendSwitch("disable-client-side-phishing-detection");
      command_line->AppendSwitch("enable-smooth-scrolling");
      command_line->AppendSwitch("disable-popup-blocking");
      command_line->AppendSwitchWithValue("autoplay-policy",
                                          "no-user-gesture-required");
      command_line->AppendSwitch("enable-gpu-rasterization");
      command_line->AppendSwitch("enable-zero-copy");
      command_line->AppendSwitch("enable-quic");
      command_line->AppendSwitchWithValue("disk-cache-size", "536870912");
      command_line->AppendSwitchWithValue("enable-features",
                                          "BackForwardCache,ParallelDownloading");
      command_line->AppendSwitch("extensions-on-chrome-urls");
      command_line->AppendSwitchWithValue("extensions-install-verification",
                                          "none");
      const std::string ext_csv = CollectValidExtensionLoadPaths();
      if (!ext_csv.empty()) {
        command_line->AppendSwitchWithValue("load-extension", ext_csv);
      }
    }
  }

  void OnScheduleMessagePumpWork(int64_t delay_ms) override {
    ScheduleMessagePumpWorkOnMainRunLoop(delay_ms);
  }

 private:
  CefRefPtr<CefClient> default_unmanaged_client_;
  IMPLEMENT_REFCOUNTING(ArkoBrowserProcessApp);
};

class ArkoCookieExportVisitor : public CefCookieVisitor {
 public:
  explicit ArkoCookieExportVisitor(int64_t request_id)
      : request_id_(request_id),
        collected_([NSMutableArray arrayWithCapacity:32]) {}

  ~ArkoCookieExportVisitor() override { EmitOnce(); }

  bool Visit(const CefCookie& cookie,
             int count,
             int total,
             bool& deleteCookie) override {
    deleteCookie = false;
    @autoreleasepool {
      NSString* nameNs =
          [NSString stringWithUTF8String:CefString(&cookie.name).ToString().c_str()] ?: @"";
      NSString* valNs =
          [NSString stringWithUTF8String:CefString(&cookie.value).ToString().c_str()] ?: @"";
      NSString* domNs =
          [NSString stringWithUTF8String:CefString(&cookie.domain).ToString().c_str()] ?: @"";
      NSString* pathNs =
          [NSString stringWithUTF8String:CefString(&cookie.path).ToString().c_str()] ?: @"/";
      int64_t expires_ms = 0;
      if (cookie.has_expires && cookie.expires.val > 11644473600000000LL) {
        expires_ms = (cookie.expires.val - 11644473600000000LL) / 1000LL;
      }
      int32_t same_site_code = 0;
      switch (cookie.same_site) {
        case CEF_COOKIE_SAME_SITE_NO_RESTRICTION:
          same_site_code = 1;
          break;
        case CEF_COOKIE_SAME_SITE_LAX_MODE:
          same_site_code = 2;
          break;
        case CEF_COOKIE_SAME_SITE_STRICT_MODE:
          same_site_code = 3;
          break;
        default:
          same_site_code = 0;
          break;
      }
      const BOOL is_host_only = ![domNs hasPrefix:@"."];
      if (nameNs.length > 0 && domNs.length > 0) {
        [collected_ addObject:@{
          @"name" : nameNs,
          @"value" : valNs,
          @"domain" : domNs,
          @"path" : pathNs,
          @"secure" : @(cookie.secure != 0),
          @"httpOnly" : @(cookie.httponly != 0),
          @"sameSite" : @(same_site_code),
          @"isHostOnly" : @(is_host_only),
          @"expiresMs" : @(expires_ms)
        }];
      }
    }
    if (count + 1 >= total) {
      EmitOnce();
    }
    return true;
  }

 private:
  void EmitOnce() {
    if (emitted_) return;
    emitted_ = true;
    if (!g_callbacks.on_cookies_export_result) return;
    std::string json = "[]";
    @autoreleasepool {
      NSData* data =
          [NSJSONSerialization dataWithJSONObject:(collected_ ?: @[]) options:0 error:nil];
      if (data && data.length > 0) {
        json.assign(static_cast<const char*>(data.bytes), data.length);
      }
    }
    const int64_t rid = request_id_;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_callbacks.on_cookies_export_result) {
        g_callbacks.on_cookies_export_result(g_callbacks.context, rid, json.c_str());
      }
    });
  }

  int64_t request_id_ = 0;
  bool emitted_ = false;
  NSMutableArray<NSDictionary*>* __strong collected_ = nil;
  IMPLEMENT_REFCOUNTING(ArkoCookieExportVisitor);
};

class ArkoCookieFlushCallback : public CefCompletionCallback {
 public:
  explicit ArkoCookieFlushCallback(int64_t request_id)
      : request_id_(request_id) {}

  ~ArkoCookieFlushCallback() override { EmitOnce(false); }

  void OnComplete() override { EmitOnce(true); }

 private:
  void EmitOnce(bool ok) {
    if (emitted_) return;
    emitted_ = true;
    if (!g_callbacks.on_cookies_flush_result) return;
    const int64_t rid = request_id_;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_callbacks.on_cookies_flush_result) {
        g_callbacks.on_cookies_flush_result(g_callbacks.context, rid, ok);
      }
    });
  }

  int64_t request_id_ = 0;
  bool emitted_ = false;
  IMPLEMENT_REFCOUNTING(ArkoCookieFlushCallback);
};

}  // namespace

void PerformCefMessagePumpWork() {
  if (!g_cef_initialized.load(std::memory_order_acquire)) {
    return;
  }
  if (![NSThread isMainThread]) {
    ScheduleMessagePumpWorkOnMainRunLoop(0);
    return;
  }
  if (g_is_pumping_work) {
    // Re-entrant call detected (e.g. during window resize tracking or nested RunLoop);
    // defer until the active `CefDoMessageLoopWork()` completes so no IPC frame is dropped.
    g_reentrancy_detected.store(true, std::memory_order_relaxed);
    return;
  }

  const CFAbsoluteTime pre_now = CFAbsoluteTimeGetCurrent();
  os_unfair_lock_lock(&g_pump_lock);
  if (g_timer_pending && pre_now >= g_scheduled_fire_time - 0.0002) {
    // Only clear CEF's pending timer when its scheduled deadline has actually arrived;
    // never wipe an imminent timer during early immediate `delay_ms <= 0` wakeups.
    g_timer_pending = false;
    g_scheduled_fire_time = 0.0;
    if (g_pump_timer) {
      CFRunLoopTimerSetNextFireDate(g_pump_timer, pre_now + 1e9);
    }
  }
  os_unfair_lock_unlock(&g_pump_lock);

  g_is_pumping_work = true;
  g_reentrancy_detected.store(false, std::memory_order_relaxed);
  CefDoMessageLoopWork();
  g_is_pumping_work = false;

  if (g_reentrancy_detected.exchange(false, std::memory_order_relaxed)) {
    ScheduleMessagePumpWorkOnMainRunLoop(0);
    return;
  }

  // Only arm a 120Hz (~8ms) safety pump while at least one tab is actively loading.
  // When all tabs are idle, respect Chromium's exact `OnScheduleMessagePumpWork(delay_ms)`
  // schedule so idle CPU wakeups drop to ~0% and macOS App Nap / C-states engage cleanly.
  if (g_loading_surface_count.load(std::memory_order_relaxed) > 0) {
    ScheduleMessagePumpWorkOnMainRunLoop(8);
  }
}

void ScheduleMessagePumpWorkOnMainRunLoop(int64_t delay_ms) {
  if (!g_cef_initialized.load(std::memory_order_acquire)) {
    return;
  }
  const bool on_main = [NSThread isMainThread];
  if (on_main) {
    EnsurePersistentMessagePumpInstalledOnMainRunLoop();
  }
  if (delay_ms <= 0) {
    if (on_main && g_is_pumping_work) {
      g_reentrancy_detected.store(true, std::memory_order_relaxed);
      return;
    }
    os_unfair_lock_lock(&g_pump_lock);
    CFRunLoopSourceRef src = g_pump_source;
    CFRunLoopRef rl = g_main_runloop;
    os_unfair_lock_unlock(&g_pump_lock);
    if (src && rl) {
      // Signal CFRunLoopSource directly from ANY thread (without GCD main_queue hop)
      // so CEF keeps pumping at 120Hz even inside AppKit's `NSEventTrackingRunLoopMode`
      // (live window resize, scrollbar drag, and NSMenu tracking)!
      CFRunLoopSourceSignal(src);
      CFRunLoopWakeUp(rl);
    }
    return;
  }

  const CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
  const double clamped_sec =
      std::min(30.0, std::max(0.001, static_cast<double>(delay_ms) / 1000.0));
  const CFAbsoluteTime target_fire = now + clamped_sec;

  os_unfair_lock_lock(&g_pump_lock);
  if (g_pump_timer &&
      (!g_timer_pending || target_fire < g_scheduled_fire_time - 0.0001)) {
    g_timer_pending = true;
    g_scheduled_fire_time = target_fire;
    CFRunLoopTimerSetTolerance(g_pump_timer, clamped_sec <= 0.020 ? 0.0004 : 0.004);
    CFRunLoopTimerSetNextFireDate(g_pump_timer, target_fire);
    if (!on_main && g_main_runloop) {
      CFRunLoopWakeUp(g_main_runloop);
    }
  }
  os_unfair_lock_unlock(&g_pump_lock);
}

CefRefPtr<CefRequestContext> AcquirePartitionContext(
    const std::string& partition_id) {
  const std::string raw_key =
      partition_id.empty() ? "persist:default" : partition_id;
  if (arko_cef_partition_uses_global_context(raw_key.c_str())) {
    if (CefRefPtr<CefRequestContext> global_ctx =
            CefRequestContext::GetGlobalContext()) {
      return global_ctx;
    }
  }

  const bool is_ephemeral =
      raw_key.find("ephemeral") != std::string::npos ||
      raw_key.find("incognito") != std::string::npos;
  const std::string canonical_key =
      is_ephemeral ? ("otrmem:" + SanitizePartitionFolder(raw_key))
                   : SanitizePartitionFolder(raw_key);

  os_unfair_lock_lock(&g_context_lock);
  auto it = g_partition_contexts.find(canonical_key);
  if (it != g_partition_contexts.end()) {
    CefRefPtr<CefRequestContext> existing = it->second;
    os_unfair_lock_unlock(&g_context_lock);
    return existing;
  }
  os_unfair_lock_unlock(&g_context_lock);

  CefRequestContextSettings ctx_settings;
  if (!is_ephemeral && !g_root_cache_path.empty()) {
    // Under pure `CEF_RUNTIME_STYLE_CHROME`, each child directory under `root_cache_path`
    // instantiates a full isolated Chromium `Profile` (with its own CookieStore, WebAuthn,
    // Autofill, and per-Profile MV3 `extensions::ExtensionSystem`!).
    std::filesystem::path part_dir =
        std::filesystem::path(g_root_cache_path) / ("Profile_" + canonical_key);
    std::error_code ec;
    std::filesystem::create_directories(part_dir, ec);
    CefString(&ctx_settings.cache_path) = part_dir.string();
    ctx_settings.persist_session_cookies = 1;
  }

  CefRefPtr<CefRequestContext> ctx =
      CefRequestContext::CreateContext(ctx_settings, nullptr);
  os_unfair_lock_lock(&g_context_lock);
  g_partition_contexts[canonical_key] = ctx;
  os_unfair_lock_unlock(&g_context_lock);
  return ctx;
}

std::string UniqueDownloadPath(const std::string& suggested_name) {
  NSArray<NSURL*>* urls = [[NSFileManager defaultManager]
      URLsForDirectory:NSDownloadsDirectory
             inDomains:NSUserDomainMask];
  NSString* downloads_dir =
      urls.firstObject.path
          ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
  [[NSFileManager defaultManager] createDirectoryAtPath:downloads_dir
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];

  NSString* base = suggested_name.empty()
                       ? @"download"
                       : [NSString stringWithUTF8String:suggested_name.c_str()];
  if (!base || base.length == 0) {
    base = @"download";
  }
  NSString* ext = [base pathExtension];
  NSString* stem = [base stringByDeletingPathExtension];
  NSString* candidate = [downloads_dir stringByAppendingPathComponent:base];
  int n = 1;
  while ([[NSFileManager defaultManager] fileExistsAtPath:candidate] &&
         n < 500) {
    NSString* next_name =
        ext.length > 0
            ? [NSString stringWithFormat:@"%@ (%d).%@", stem, n, ext]
            : [NSString stringWithFormat:@"%@ (%d)", stem, n];
    candidate = [downloads_dir stringByAppendingPathComponent:next_name];
    ++n;
  }
  return std::string([candidate UTF8String]);
}

void RegisterActiveDownload(const std::string& dl_id,
                            CefRefPtr<CefDownloadItemCallback> cb) {
  if (!dl_id.empty() && cb) {
    g_active_downloads[dl_id] = cb;
  }
}

void UnregisterActiveDownload(const std::string& dl_id) {
  g_active_downloads.erase(dl_id);
}

CefRefPtr<CefResourceRequestHandler> SharedCancelResourceRequestHandler() {
  os_unfair_lock_lock(&g_adblock_handler_lock);
  if (!g_shared_cancel_handler) {
    g_shared_cancel_handler = new ArkoSharedCancelResourceRequestHandler();
  }
  CefRefPtr<CefResourceRequestHandler> ref = g_shared_cancel_handler;
  os_unfair_lock_unlock(&g_adblock_handler_lock);
  return ref;
}

bool IsAdblockEnabledFast() {
  return arko_adblock_core::g_adblock_enabled.load(std::memory_order_relaxed);
}

bool ShouldBlockThirdPartyTrackerURL(std::string_view request_url,
                                     std::string_view page_or_initiator_url) {
  return arko_adblock_core::ShouldBlockThirdPartyURLImpl(
      request_url, page_or_initiator_url);
}

}  // namespace arko_cef_internal

extern "C" {

using namespace arko_cef_internal;

void arko_cef_prepare_nsapplication(void) {
  [ArkoCefApplication sharedApplication];
}

bool arko_cef_is_framework_bundled(void) {
  uint32_t size = 0;
  _NSGetExecutablePath(nullptr, &size);
  if (size == 0) return false;
  std::vector<char> buf(size);
  if (_NSGetExecutablePath(buf.data(), &size) != 0) return false;
  std::filesystem::path exe_path(buf.data());
  std::filesystem::path fw_bin =
      exe_path.parent_path().parent_path() / "Frameworks" /
      "Chromium Embedded Framework.framework" /
      "Chromium Embedded Framework";
  std::error_code ec;
  return std::filesystem::exists(fw_bin, ec);
}

void arko_cef_set_autoload_extension_paths(const char* comma_separated_paths) {
  g_autoload_extension_paths =
      comma_separated_paths ? comma_separated_paths : "";
}

bool arko_cef_initialize(const char* root_cache_path,
                         const char* user_agent_override,
                         const char* accept_language,
                         ArkoCefCallbacks callbacks) {
  if (g_cef_initialized.load(std::memory_order_acquire)) {
    g_callbacks = callbacks;
    return true;
  }
  if (!arko_cef_is_framework_bundled()) {
    return false;
  }

  arko_cef_prepare_nsapplication();

  g_cef_loader = std::make_unique<CefScopedLibraryLoader>();
  if (!g_cef_loader->LoadInMain()) {
    g_cef_loader.reset();
    return false;
  }

  g_callbacks = callbacks;
  g_root_cache_path = root_cache_path ? root_cache_path : "";
  if (!g_root_cache_path.empty()) {
    std::error_code ec;
    std::filesystem::create_directories(g_root_cache_path, ec);
  }

  NSProcessInfo* proc = [NSProcessInfo processInfo];
  NSArray<NSString*>* ns_args = [proc arguments];
  int argc = static_cast<int>(ns_args.count);
  std::vector<std::string> arg_storage;
  std::vector<char*> argv;
  arg_storage.reserve(argc);
  argv.reserve(argc);
  for (NSString* s in ns_args) {
    arg_storage.emplace_back([s UTF8String] ?: "");
    argv.push_back(arg_storage.back().data());
  }
  CefMainArgs main_args(argc, argv.data());

  CefSettings settings;
  bool enable_sandbox = false;
#if defined(ARKO_ENABLE_CEF_SANDBOX)
  enable_sandbox = true;
#endif
  if (const char* env_sb = std::getenv("ARKO_ENABLE_CEF_SANDBOX")) {
    enable_sandbox = (std::strcmp(env_sb, "1") == 0 ||
                      std::strcmp(env_sb, "true") == 0);
  }
  if (const char* env_disable = std::getenv("ARKO_DISABLE_SANDBOX")) {
    if (std::strcmp(env_disable, "1") == 0 ||
        std::strcmp(env_disable, "true") == 0) {
      enable_sandbox = false;
    }
  }
  settings.no_sandbox = enable_sandbox ? 0 : 1;
  g_sandbox_enabled = enable_sandbox;
  settings.external_message_pump = 1;
  // Pure Route A Chrome Runtime uses native WindowServer CALayerHost compositing (zero OSR overhead)
  settings.windowless_rendering_enabled = 0;
  settings.persist_session_cookies = 1;
  settings.log_severity = LOGSEVERITY_WARNING;

  if (!g_root_cache_path.empty()) {
    PurgeStaleChromiumBrowserSessions(g_root_cache_path);
    CefString(&settings.root_cache_path) = g_root_cache_path;
    std::filesystem::path default_cache =
        std::filesystem::path(g_root_cache_path) / "Default";
    std::error_code ec;
    std::filesystem::create_directories(default_cache, ec);
    CefString(&settings.cache_path) = default_cache.string();
  }

  if (user_agent_override && *user_agent_override != '\0') {
    CefString(&settings.user_agent) = user_agent_override;
  }
  if (accept_language && *accept_language != '\0') {
    CefString(&settings.accept_language_list) = accept_language;
  }

  CefRefPtr<ArkoBrowserProcessApp> app(new ArkoBrowserProcessApp());
  if (!CefInitialize(main_args, settings, app, nullptr)) {
    g_cef_loader.reset();
    return false;
  }

  EnsurePersistentMessagePumpInstalledOnMainRunLoop();
  g_cef_initialized.store(true, std::memory_order_release);

  const int maj = cef_version_info(4);
  const int min = cef_version_info(5);
  const int bld = cef_version_info(6);
  const int pat = cef_version_info(7);
  if (maj > 0) {
    g_runtime_chromium_version = std::to_string(maj) + "." +
                                 std::to_string(min) + "." +
                                 std::to_string(bld) + "." +
                                 std::to_string(pat);
  }

  ScheduleMessagePumpWorkOnMainRunLoop(8);
  return true;
}

bool arko_cef_is_initialized(void) {
  return g_cef_initialized.load(std::memory_order_acquire);
}

const char* arko_cef_runtime_chromium_version(void) {
  return g_runtime_chromium_version.c_str();
}

bool arko_cef_is_sandbox_enabled(void) {
  return g_sandbox_enabled;
}

bool arko_cef_cancel_download(const char* download_id) {
  if (!download_id || *download_id == '\0') return false;
  auto it = g_active_downloads.find(std::string(download_id));
  if (it == g_active_downloads.end()) return false;
  if (it->second) {
    it->second->Cancel();
  }
  g_active_downloads.erase(it);
  return true;
}

void arko_cef_shutdown(void) {
  if (!g_cef_initialized.load(std::memory_order_acquire)) {
    return;
  }
  os_unfair_lock_lock(&g_pump_lock);
  if (g_pump_timer) {
    CFRunLoopTimerInvalidate(g_pump_timer);
    CFRelease(g_pump_timer);
    g_pump_timer = nullptr;
  }
  if (g_pump_source) {
    CFRunLoopSourceInvalidate(g_pump_source);
    CFRelease(g_pump_source);
    g_pump_source = nullptr;
  }
  g_main_runloop = nullptr;
  g_timer_pending = false;
  g_scheduled_fire_time = 0.0;
  os_unfair_lock_unlock(&g_pump_lock);

  g_reentrancy_detected.store(false, std::memory_order_relaxed);
  g_loading_surface_count.store(0, std::memory_order_relaxed);

  DestroyAllLiveSurfaces();

  os_unfair_lock_lock(&g_context_lock);
  g_recent_preconnect_ts.clear();
  g_partition_contexts.clear();
  os_unfair_lock_unlock(&g_context_lock);

  os_unfair_lock_lock(&g_adblock_handler_lock);
  g_shared_cancel_handler = nullptr;
  os_unfair_lock_unlock(&g_adblock_handler_lock);

  g_active_downloads.clear();

  for (int i = 0; i < 12; ++i) {
    CefDoMessageLoopWork();
  }

  g_cef_initialized.store(false, std::memory_order_release);
  CefShutdown();
  g_cef_loader.reset();
}

bool arko_cef_is_partition_context_loaded(const char* partition_id) {
  if (!g_cef_initialized.load(std::memory_order_acquire)) {
    return false;
  }
  const std::string raw_key =
      (!partition_id || *partition_id == '\0') ? "persist:default" : partition_id;
  if (arko_cef_partition_uses_global_context(raw_key.c_str())) {
    return true;
  }
  const bool is_ephemeral =
      raw_key.find("ephemeral") != std::string::npos ||
      raw_key.find("incognito") != std::string::npos;
  const std::string canonical_key =
      is_ephemeral ? ("otrmem:" + SanitizePartitionFolder(raw_key))
                   : SanitizePartitionFolder(raw_key);
  os_unfair_lock_lock(&g_context_lock);
  const bool found =
      g_partition_contexts.find(canonical_key) != g_partition_contexts.end();
  os_unfair_lock_unlock(&g_context_lock);
  return found;
}

bool arko_cef_set_partition_cookie_ex(const char* partition_id,
                                      const char* url,
                                      const char* name,
                                      const char* value,
                                      const char* domain,
                                      const char* path,
                                      bool secure,
                                      bool http_only,
                                      int32_t same_site,
                                      int64_t expires_epoch_ms) {
  if (!g_cef_initialized.load(std::memory_order_acquire) || !url || !name || !value) {
    return false;
  }
  CefRefPtr<CefRequestContext> ctx =
      AcquirePartitionContext(partition_id ? partition_id : "persist:default");
  if (!ctx) return false;
  CefRefPtr<CefCookieManager> mgr = ctx->GetCookieManager(nullptr);
  if (!mgr) return false;

  const bool is_host_prefixed = (std::strncmp(name, "__Host-", 7) == 0);
  const bool is_secure_prefixed = (std::strncmp(name, "__Secure-", 9) == 0);

  CefCookie cookie;
  CefString(&cookie.name) = name;
  CefString(&cookie.value) = value;
  // RFC 6265bis: Leave `cookie.domain` empty for host-only cookies and `__Host-*` cookies!
  if (!is_host_prefixed && domain && *domain != '\0') {
    CefString(&cookie.domain) = domain;
  }
  CefString(&cookie.path) =
      is_host_prefixed ? "/" : ((path && *path != '\0') ? path : "/");

  switch (same_site) {
    case 1:
      cookie.same_site = CEF_COOKIE_SAME_SITE_NO_RESTRICTION;
      break;
    case 2:
      cookie.same_site = CEF_COOKIE_SAME_SITE_LAX_MODE;
      break;
    case 3:
      cookie.same_site = CEF_COOKIE_SAME_SITE_STRICT_MODE;
      break;
    default:
      cookie.same_site = CEF_COOKIE_SAME_SITE_UNSPECIFIED;
      break;
  }

  const bool force_secure =
      secure || is_host_prefixed || is_secure_prefixed ||
      cookie.same_site == CEF_COOKIE_SAME_SITE_NO_RESTRICTION;
  cookie.secure = force_secure ? 1 : 0;
  cookie.httponly = http_only ? 1 : 0;
  cookie.priority = CEF_COOKIE_PRIORITY_MEDIUM;

  if (expires_epoch_ms > 0) {
    cookie.has_expires = 1;
    constexpr int64_t kUnixToWindowsMicros = 11644473600000000LL;
    cookie.expires.val = (expires_epoch_ms * 1000LL) + kUnixToWindowsMicros;
  } else {
    cookie.has_expires = 0;
  }
  return mgr->SetCookie(url, cookie, nullptr);
}

bool arko_cef_set_partition_cookie(const char* partition_id,
                                   const char* url,
                                   const char* name,
                                   const char* value,
                                   const char* domain,
                                   const char* path,
                                   bool secure,
                                   bool http_only,
                                   int64_t expires_epoch_ms) {
  return arko_cef_set_partition_cookie_ex(
      partition_id, url, name, value, domain, path, secure, http_only, 0,
      expires_epoch_ms);
}

void arko_cef_export_partition_cookies_async(const char* partition_id,
                                             int64_t request_id) {
  if (!g_cef_initialized.load(std::memory_order_acquire)) {
    if (g_callbacks.on_cookies_export_result) {
      g_callbacks.on_cookies_export_result(g_callbacks.context, request_id, "[]");
    }
    return;
  }
  CefRefPtr<CefRequestContext> ctx =
      AcquirePartitionContext(partition_id ? partition_id : "persist:default");
  CefRefPtr<CefCookieManager> mgr = ctx ? ctx->GetCookieManager(nullptr) : nullptr;
  if (!mgr) {
    if (g_callbacks.on_cookies_export_result) {
      g_callbacks.on_cookies_export_result(g_callbacks.context, request_id, "[]");
    }
    return;
  }
  CefRefPtr<ArkoCookieExportVisitor> visitor = new ArkoCookieExportVisitor(request_id);
  if (!mgr->VisitAllCookies(visitor)) {
    if (g_callbacks.on_cookies_export_result) {
      g_callbacks.on_cookies_export_result(g_callbacks.context, request_id, "[]");
    }
  }
  ScheduleMessagePumpWorkOnMainRunLoop(0);
}

void arko_cef_flush_partition_cookies(const char* partition_id) {
  if (!g_cef_initialized.load(std::memory_order_acquire)) return;
  CefRefPtr<CefRequestContext> ctx =
      AcquirePartitionContext(partition_id ? partition_id : "persist:default");
  if (!ctx) return;
  if (CefRefPtr<CefCookieManager> mgr = ctx->GetCookieManager(nullptr)) {
    mgr->FlushStore(nullptr);
  }
  ScheduleMessagePumpWorkOnMainRunLoop(0);
}

void arko_cef_flush_partition_cookies_async(const char* partition_id,
                                            int64_t request_id) {
  if (!g_cef_initialized.load(std::memory_order_acquire)) {
    if (g_callbacks.on_cookies_flush_result) {
      g_callbacks.on_cookies_flush_result(g_callbacks.context, request_id, false);
    }
    return;
  }
  CefRefPtr<CefRequestContext> ctx =
      AcquirePartitionContext(partition_id ? partition_id : "persist:default");
  CefRefPtr<CefCookieManager> mgr = ctx ? ctx->GetCookieManager(nullptr) : nullptr;
  if (!mgr) {
    if (g_callbacks.on_cookies_flush_result) {
      g_callbacks.on_cookies_flush_result(g_callbacks.context, request_id, false);
    }
    return;
  }
  CefRefPtr<ArkoCookieFlushCallback> cb = new ArkoCookieFlushCallback(request_id);
  if (!mgr->FlushStore(cb)) {
    if (g_callbacks.on_cookies_flush_result) {
      g_callbacks.on_cookies_flush_result(g_callbacks.context, request_id, false);
    }
  }
  ScheduleMessagePumpWorkOnMainRunLoop(0);
}

void arko_cef_preconnect_origin(const char* partition_id,
                                const char* origin_url) {
  if (!g_cef_initialized.load(std::memory_order_acquire) || !origin_url ||
      *origin_url == '\0') {
    return;
  }
  char host_buf[256];
  const std::string_view host = ExtractLowerHostStack(origin_url, host_buf);
  if (host.empty() || host == "localhost" || host == "127.0.0.1" ||
      host == "0.0.0.0") {
    return;
  }
  const std::string part =
      (partition_id && *partition_id != '\0') ? partition_id : "persist:default";
  std::string dedup_key;
  dedup_key.reserve(part.size() + 1 + host.size());
  dedup_key.append(part);
  dedup_key.push_back('|');
  dedup_key.append(host);

  const CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
  os_unfair_lock_lock(&g_context_lock);
  auto it = g_recent_preconnect_ts.find(dedup_key);
  if (it != g_recent_preconnect_ts.end() && (now - it->second) < 20.0) {
    os_unfair_lock_unlock(&g_context_lock);
    return;
  }
  if (g_recent_preconnect_ts.size() > 64) {
    for (auto p_it = g_recent_preconnect_ts.begin();
         p_it != g_recent_preconnect_ts.end();) {
      if ((now - p_it->second) >= 20.0) {
        p_it = g_recent_preconnect_ts.erase(p_it);
      } else {
        ++p_it;
      }
    }
    if (g_recent_preconnect_ts.size() > 128) {
      g_recent_preconnect_ts.clear();
    }
  }
  g_recent_preconnect_ts[dedup_key] = now;
  os_unfair_lock_unlock(&g_context_lock);

  CefRefPtr<CefRequestContext> ctx = AcquirePartitionContext(part);
  if (!ctx) return;
  ctx->ResolveHost(origin_url, new ArkoNoopResolveCallback());
  ScheduleMessagePumpWorkOnMainRunLoop(0);
}

}  // extern "C"

#else  // !defined(ARKO_HAS_CEF_SDK)

extern "C" {

void arko_cef_prepare_nsapplication(void) {}
bool arko_cef_is_framework_bundled(void) { return false; }
void arko_cef_set_autoload_extension_paths(const char*) {}
bool arko_cef_initialize(const char*, const char*, const char*, ArkoCefCallbacks) { return false; }
bool arko_cef_is_initialized(void) { return false; }
const char* arko_cef_runtime_chromium_version(void) { return "0.0.0.0"; }
bool arko_cef_is_sandbox_enabled(void) { return false; }
bool arko_cef_cancel_download(const char*) { return false; }
void arko_cef_shutdown(void) {}
bool arko_cef_is_partition_context_loaded(const char*) { return false; }
bool arko_cef_set_partition_cookie(const char*, const char*, const char*, const char*, const char*, const char*, bool, bool, int64_t) { return false; }
bool arko_cef_set_partition_cookie_ex(const char*, const char*, const char*, const char*, const char*, const char*, bool, bool, int32_t, int64_t) { return false; }
void arko_cef_export_partition_cookies_async(const char*, int64_t) {}
void arko_cef_flush_partition_cookies(const char*) {}
void arko_cef_flush_partition_cookies_async(const char*, int64_t) {}
void arko_cef_preconnect_origin(const char*, const char*) {}

}  // extern "C"

#endif  // defined(ARKO_HAS_CEF_SDK)
