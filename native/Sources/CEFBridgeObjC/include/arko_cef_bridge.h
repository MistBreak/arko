#ifndef ARKO_CEF_BRIDGE_H_
#define ARKO_CEF_BRIDGE_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ArkoCefSurfaceOpaque* ArkoCefSurfaceRef;
typedef struct ArkoAxTreeCacheOpaque* ArkoAxTreeCacheRef;
typedef struct ArkoNetworkApiRingOpaque* ArkoNetworkApiRingRef;

typedef struct ArkoCefCallbacks {
  void* context;
  void (*on_title_change)(void* context, const char* tab_id, const char* title);
  void (*on_url_change)(void* context,
                        const char* tab_id,
                        const char* url,
                        bool can_go_back,
                        bool can_go_forward);
  void (*on_loading_state)(void* context,
                           const char* tab_id,
                           bool is_loading,
                           double progress,
                           bool can_go_back,
                           bool can_go_forward);
  void (*on_open_new_tab)(void* context,
                          const char* tab_id,
                          const char* target_url,
                          bool in_background);
  void (*on_page_bridge_message)(void* context,
                                 const char* tab_id,
                                 const char* json_payload);
  void (*on_download_update)(void* context,
                             const char* download_id,
                             const char* file_name,
                             const char* destination_path,
                             int64_t received_bytes,
                             int64_t total_bytes,
                             bool is_finished,
                             bool failed);
  void (*on_find_result)(void* context,
                         const char* tab_id,
                         int32_t match_count,
                         int32_t active_ordinal,
                         bool final_update);
  void (*on_favicon_change)(void* context,
                            const char* tab_id,
                            const char* icon_url);
  void (*on_js_eval_result)(void* context,
                            int64_t request_id,
                            bool ok,
                            const char* result_utf8);
  void (*on_ax_snapshot_result)(void* context,
                                int64_t request_id,
                                bool ok,
                                const char* json_utf8);
  void (*on_ax_action_result)(void* context,
                              int64_t request_id,
                              bool ok,
                              const char* detail_utf8);
  void (*on_cookies_export_result)(void* context,
                                   int64_t request_id,
                                   const char* cookies_json_utf8);
  void (*on_cookies_flush_result)(void* context,
                                  int64_t request_id,
                                  bool ok);
  void (*on_screenshot_result)(void* context,
                               int64_t request_id,
                               bool ok,
                               const char* png_base64_utf8);
} ArkoCefCallbacks;

/// Installs an NSApplication subclass conforming to CefAppProtocol (CrAppControlProtocol).
void arko_cef_prepare_nsapplication(void);

/// Checks if `Contents/Frameworks/Chromium Embedded Framework.framework` exists next to the running binary.
bool arko_cef_is_framework_bundled(void);

/// Configures comma-separated unpacked MV3 extension directory paths to load via `--load-extension` on CEF init.
void arko_cef_set_autoload_extension_paths(const char* comma_separated_paths);

/// Initializes the CEF browser process, dynamic library loader, and 120Hz external message pump.
bool arko_cef_initialize(const char* root_cache_path,
                         const char* user_agent_override,
                         const char* accept_language,
                         ArkoCefCallbacks callbacks);

bool arko_cef_is_initialized(void);
const char* arko_cef_runtime_chromium_version(void);
bool arko_cef_is_sandbox_enabled(void);

/// Returns true if `partition_id` maps to Chromium's primary `Default` profile (`CefRequestContext::GetGlobalContext()`).
bool arko_cef_partition_uses_global_context(const char* partition_id);

/// Route A enforces 100% pure `CEF_RUNTIME_STYLE_CHROME` across all web tabs, extension views, and shadow surfaces.
bool arko_cef_should_use_chrome_runtime(const char* tab_id, const char* url);

/// Returns `"chrome"` or `"chrome_shadow"` for an active `ArkoCefSurfaceRef`.
const char* arko_cef_surface_runtime_style(ArkoCefSurfaceRef surface);

/// Cleanly tears down all live CEF browsers, pumps pending close events, and calls CefShutdown().
void arko_cef_shutdown(void);

/// Creates a pure `CEF_RUNTIME_STYLE_CHROME` WebContents view hosted inside an AppKit container `NSView*`.
ArkoCefSurfaceRef arko_cef_surface_create(const char* tab_id,
                                          const char* partition_id,
                                          const char* initial_url,
                                          const char* bootstrap_isolated_script,
                                          bool is_dark);

/// Creates either a visible Chrome-Runtime surface or an offscreen background Shadow Agent surface (`is_shadow_agent = true`)
/// that shares the Space Profile's cookies/extensions without ever stealing window focus or displaying UI.
ArkoCefSurfaceRef arko_cef_surface_create_ex(const char* tab_id,
                                             const char* partition_id,
                                             const char* initial_url,
                                             const char* bootstrap_isolated_script,
                                             bool is_dark,
                                             bool is_shadow_agent);

void arko_cef_surface_rebind_tab_id(ArkoCefSurfaceRef surface, const char* new_tab_id);
void arko_cef_surface_set_bootstrap_script(ArkoCefSurfaceRef surface, const char* script);
void arko_cef_surface_set_dark_theme(ArkoCefSurfaceRef surface, bool is_dark);
void* arko_cef_surface_get_nsview(ArkoCefSurfaceRef surface);
void arko_cef_surface_sync_geometry(ArkoCefSurfaceRef surface);

void arko_cef_surface_load_url(ArkoCefSurfaceRef surface, const char* url);
void arko_cef_surface_go_back(ArkoCefSurfaceRef surface);
void arko_cef_surface_go_forward(ArkoCefSurfaceRef surface);
void arko_cef_surface_reload(ArkoCefSurfaceRef surface);
void arko_cef_surface_stop_loading(ArkoCefSurfaceRef surface);
void arko_cef_surface_focus(ArkoCefSurfaceRef surface);
void arko_cef_surface_set_audio_muted(ArkoCefSurfaceRef surface, bool muted);
void arko_cef_surface_set_zoom_factor(ArkoCefSurfaceRef surface, double zoom_factor);
double arko_cef_surface_get_zoom_factor(ArkoCefSurfaceRef surface);
void arko_cef_surface_find(ArkoCefSurfaceRef surface,
                           const char* query,
                           bool forward,
                           bool find_next);
void arko_cef_surface_stop_finding(ArkoCefSurfaceRef surface, bool clear_selection);
void arko_cef_surface_print(ArkoCefSurfaceRef surface);
void arko_cef_surface_open_devtools(ArkoCefSurfaceRef surface);
bool arko_cef_cancel_download(const char* download_id);

/// Evaluates JS inside the stealth `arko_isolated` CDP world (`isolated_world = true`) or main world (`isolated_world = false` for explicit user/CLI eval).
void arko_cef_surface_eval_js_world_async(ArkoCefSurfaceRef surface,
                                          int64_t request_id,
                                          const char* js_code,
                                          bool isolated_world);

/// Evaluates JS inside the stealth `arko_isolated` execution world by default.
void arko_cef_surface_eval_js_async(ArkoCefSurfaceRef surface,
                                    int64_t request_id,
                                    const char* js_code);

/// Fire-and-forget JS execution inside the stealth `arko_isolated` execution world.
void arko_cef_surface_execute_js(ArkoCefSurfaceRef surface, const char* js_code);

/// Captures Chromium's kernel-level `Accessibility.getFullAXTree` / incremental delta cache via in-process CDP.
void arko_cef_surface_capture_ax_snapshot_async(ArkoCefSurfaceRef surface,
                                                int64_t request_id);

/// Captures a PNG viewport screenshot via in-process CDP `Page.captureScreenshot` (works without Screen Recording TCC and on background/shadow tabs).
void arko_cef_surface_capture_screenshot_async(ArkoCefSurfaceRef surface,
                                               int64_t request_id);

/// Exports the surface's captured CDP `Network` JSON/GraphQL structured API response ring-buffer as JSON array.
/// Caller must release the returned string via `arko_cef_free_utf8`.
char* arko_cef_surface_export_network_apis_json(ArkoCefSurfaceRef surface);

/// Dispatches trusted browser-process hardware events (`DOM.scrollIntoViewIfNeeded`, `DOM.resolveNode`,
/// `DOM.getBoxModel`, `Input.dispatchMouseEvent`, `Input.insertText`, `Input.dispatchKeyEvent`).
void arko_cef_surface_execute_ax_action_async(ArkoCefSurfaceRef surface,
                                              int64_t request_id,
                                              const char* action,
                                              int32_t ref_id,
                                              const char* value_utf8,
                                              bool press_enter);

/// Opens an auxiliary standalone `CEF_RUNTIME_STYLE_CHROME` window sharing the Space Profile's `CefRequestContext`.
bool arko_cef_open_chrome_runtime_window(const char* url,
                                         const char* partition_id,
                                         const char* title_utf8,
                                         int32_t width,
                                         int32_t height,
                                         bool show_chrome_toolbar);

/// Pure C++/Foundation CDP AXTree transformer & BoxModel geometry parser (zero libcef link dependency for `swift test`).
char* arko_cef_transform_cdp_ax_tree_json(const char* raw_cdp_result_utf8,
                                          int32_t* out_ref_ids,
                                          int32_t* out_backend_node_ids,
                                          bool* out_sensitive_flags,
                                          int32_t max_mappings,
                                          int32_t* out_mapping_count);

bool arko_cef_extract_cdp_box_model_center(const char* raw_box_model_json_utf8,
                                           double* out_x,
                                           double* out_y);

/// Resident C++20 Incremental `AXTree` Delta Store (`Accessibility.loadComplete` + `nodesUpdated`).
ArkoAxTreeCacheRef arko_ax_cache_create(void);
void arko_ax_cache_destroy(ArkoAxTreeCacheRef cache);
bool arko_ax_cache_seed_session_json(ArkoAxTreeCacheRef cache,
                                     const char* session_id,
                                     const char* raw_cdp_result_utf8);
bool arko_ax_cache_apply_delta_json(ArkoAxTreeCacheRef cache,
                                    const char* session_id,
                                    const char* raw_nodes_updated_utf8);
void arko_ax_cache_invalidate_session(ArkoAxTreeCacheRef cache,
                                      const char* session_id);
bool arko_ax_cache_is_seeded(ArkoAxTreeCacheRef cache);
uint64_t arko_ax_cache_generation(ArkoAxTreeCacheRef cache);
char* arko_ax_cache_export_snapshot_json(ArkoAxTreeCacheRef cache,
                                         int32_t* out_ref_ids,
                                         int32_t* out_backend_node_ids,
                                         bool* out_sensitive_flags,
                                         int32_t max_mappings,
                                         int32_t* out_mapping_count);

/// Bounded CDP `Network` JSON/GraphQL API Response Ring-Buffer (zero libcef link dependency for `swift test`).
ArkoNetworkApiRingRef arko_net_ring_create(size_t capacity);
void arko_net_ring_destroy(ArkoNetworkApiRingRef ring);
bool arko_net_ring_record(ArkoNetworkApiRingRef ring,
                          const char* url,
                          const char* method,
                          int32_t status_code,
                          const char* mime_type,
                          const char* body_utf8);
void arko_net_ring_clear(ArkoNetworkApiRingRef ring);
char* arko_net_ring_export_json(ArkoNetworkApiRingRef ring);

void arko_cef_free_utf8(char* str);
void arko_cef_surface_destroy(ArkoCefSurfaceRef surface);

/// Cross-Engine Cookie Store & Profile Context Bridge (`CefCookieManager` <-> `WKHTTPCookieStore`).
bool arko_cef_is_partition_context_loaded(const char* partition_id);
bool arko_cef_set_partition_cookie(const char* partition_id,
                                   const char* url,
                                   const char* name,
                                   const char* value,
                                   const char* domain,
                                   const char* path,
                                   bool secure,
                                   bool http_only,
                                   int64_t expires_epoch_ms);
bool arko_cef_set_partition_cookie_ex(const char* partition_id,
                                      const char* url,
                                      const char* name,
                                      const char* value,
                                      const char* domain,
                                      const char* path,
                                      bool secure,
                                      bool http_only,
                                      int32_t same_site,
                                      int64_t expires_epoch_ms);
void arko_cef_export_partition_cookies_async(const char* partition_id,
                                             int64_t request_id);
void arko_cef_flush_partition_cookies(const char* partition_id);
void arko_cef_flush_partition_cookies_async(const char* partition_id,
                                            int64_t request_id);

/// Pre-resolves DNS & HTTPS/HTTP3 ALPN records in Chromium's partition HostResolver while typing in Omnibox.
void arko_cef_preconnect_origin(const char* partition_id, const char* origin_url);

/// Updates IO-thread third-party ad & tracker blocking rules across all embedded Chromium surfaces.
void arko_cef_set_adblock_rules(bool enabled, const char* disabled_domains_csv);

/// Pure C++20 O(depth) third-party ad/tracker URL evaluator (exposed for deterministic unit verification).
bool arko_cef_should_block_third_party_url(const char* request_url,
                                           const char* page_or_initiator_url);

#ifdef __cplusplus
}
#endif

#endif  // ARKO_CEF_BRIDGE_H_
