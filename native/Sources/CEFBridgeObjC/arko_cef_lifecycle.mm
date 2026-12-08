// Copyright 2026 MistBreak.
// CEF M156 Browser Process Lifecycle, Seatbelt Sandbox Configuration,
// 120Hz Persistent CFRunLoop Pump, Multi-Profile Chromium `Profile` Contexts,
// & Bidirectional Cross-Engine Cookie Sync (`CefCookieManager` <-> `WKHTTPCookieStore`).

#import <AppKit/AppKit.h>
#import <Cocoa/Cocoa.h>
#import <Foundation/Foundation.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mach-o/dyld.h>
#include <memory>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "arko_cef_bridge.h"
#include "arko_cef_internal.h"

#if defined(ARKO_HAS_CEF_SDK)

#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_command_line.h"
#include "include/cef_cookie.h"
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

- (void)sendEvent:(NSEvent*)event {
  CefScopedSendingEvent sendingEventScoper;
  [super sendEvent:event];
}

@end

namespace arko_cef_internal {

ArkoCefCallbacks g_callbacks = {};
bool g_cef_initialized = false;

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

CFRunLoopRef g_main_runloop = nullptr;
CFRunLoopSourceRef g_pump_source = nullptr;
CFRunLoopTimerRef g_pump_timer = nullptr;
bool g_is_pumping_work = false;
bool g_reentrancy_detected = false;
bool g_timer_pending = false;

std::unordered_map<std::string, CefRefPtr<CefRequestContext>> g_partition_contexts;
std::unordered_map<std::string, CefRefPtr<CefDownloadItemCallback>> g_active_downloads;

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

class ArkoBrowserProcessApp : public CefApp, public CefBrowserProcessHandler {
 public:
  ArkoBrowserProcessApp() = default;

  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override {
    return this;
  }

  void OnBeforeCommandLineProcessing(
      const CefString& process_type,
      CefRefPtr<CefCommandLine> command_line) override {
    if (process_type.empty()) {
      command_line->AppendSwitch("use-mock-keychain");
      command_line->AppendSwitch("enable-smooth-scrolling");
      command_line->AppendSwitch("disable-popup-blocking");
      command_line->AppendSwitchWithValue("autoplay-policy",
                                          "no-user-gesture-required");
      command_line->AppendSwitch("enable-gpu-rasterization");
      command_line->AppendSwitch("enable-zero-copy");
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
  if (!g_cef_initialized) {
    return;
  }
  if (![NSThread isMainThread]) {
    dispatch_async(dispatch_get_main_queue(), ^{
      PerformCefMessagePumpWork();
    });
    return;
  }
  if (g_is_pumping_work) {
    // Re-entrant call detected (e.g. during window resize tracking or nested RunLoop);
    // defer until the active `CefDoMessageLoopWork()` completes so no IPC frame is dropped.
    g_reentrancy_detected = true;
    return;
  }

  if (g_pump_timer && g_timer_pending) {
    g_timer_pending = false;
    CFRunLoopTimerSetNextFireDate(g_pump_timer, CFAbsoluteTimeGetCurrent() + 1e9);
  }

  g_is_pumping_work = true;
  g_reentrancy_detected = false;
  CefDoMessageLoopWork();
  g_is_pumping_work = false;

  if (g_reentrancy_detected) {
    g_reentrancy_detected = false;
    ScheduleMessagePumpWorkOnMainRunLoop(0);
  } else if (!g_timer_pending) {
    // CEF `MainMessageLoopExternalPumpMac` safety net: if Chromium did not schedule a new timer
    // during `CefDoMessageLoopWork()`, arm a ~33ms fallback placeholder so frames never stall.
    ScheduleMessagePumpWorkOnMainRunLoop(33);
  }
}

void ScheduleMessagePumpWorkOnMainRunLoop(int64_t delay_ms) {
  if (!g_cef_initialized) {
    return;
  }
  if (![NSThread isMainThread]) {
    dispatch_async(dispatch_get_main_queue(), ^{
      ScheduleMessagePumpWorkOnMainRunLoop(delay_ms);
    });
    return;
  }
  EnsurePersistentMessagePumpInstalledOnMainRunLoop();
  if (delay_ms <= 0) {
    if (g_is_pumping_work) {
      g_reentrancy_detected = true;
      return;
    }
    if (g_pump_timer && g_timer_pending) {
      g_timer_pending = false;
      CFRunLoopTimerSetNextFireDate(g_pump_timer, CFAbsoluteTimeGetCurrent() + 1e9);
    }
    if (g_pump_source && g_main_runloop) {
      CFRunLoopSourceSignal(g_pump_source);
      CFRunLoopWakeUp(g_main_runloop);
    }
    return;
  }
  if (g_pump_timer) {
    const double clamped_sec =
        std::min(30.0, std::max(0.001, static_cast<double>(delay_ms) / 1000.0));
    g_timer_pending = true;
    CFRunLoopTimerSetNextFireDate(g_pump_timer,
                                  CFAbsoluteTimeGetCurrent() + clamped_sec);
  }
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

  auto it = g_partition_contexts.find(canonical_key);
  if (it != g_partition_contexts.end()) {
    return it->second;
  }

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
  g_partition_contexts[canonical_key] = ctx;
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
  if (g_cef_initialized) {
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

  g_cef_initialized = true;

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

  EnsurePersistentMessagePumpInstalledOnMainRunLoop();
  ScheduleMessagePumpWorkOnMainRunLoop(8);
  return true;
}

bool arko_cef_is_initialized(void) {
  return g_cef_initialized;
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
  if (!g_cef_initialized) {
    return;
  }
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
  g_reentrancy_detected = false;
  g_timer_pending = false;

  DestroyAllLiveSurfaces();
  g_partition_contexts.clear();
  g_active_downloads.clear();

  for (int i = 0; i < 12; ++i) {
    CefDoMessageLoopWork();
  }

  g_cef_initialized = false;
  CefShutdown();
  g_cef_loader.reset();
}

bool arko_cef_is_partition_context_loaded(const char* partition_id) {
  if (!g_cef_initialized) {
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
  return g_partition_contexts.find(canonical_key) != g_partition_contexts.end();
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
  if (!g_cef_initialized || !url || !name || !value) {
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
  if (!g_cef_initialized) {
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
  PerformCefMessagePumpWork();
}

void arko_cef_flush_partition_cookies(const char* partition_id) {
  if (!g_cef_initialized) return;
  CefRefPtr<CefRequestContext> ctx =
      AcquirePartitionContext(partition_id ? partition_id : "persist:default");
  if (!ctx) return;
  if (CefRefPtr<CefCookieManager> mgr = ctx->GetCookieManager(nullptr)) {
    mgr->FlushStore(nullptr);
  }
  PerformCefMessagePumpWork();
}

void arko_cef_flush_partition_cookies_async(const char* partition_id,
                                            int64_t request_id) {
  if (!g_cef_initialized) {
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
  PerformCefMessagePumpWork();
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

}  // extern "C"

#endif  // defined(ARKO_HAS_CEF_SDK)
