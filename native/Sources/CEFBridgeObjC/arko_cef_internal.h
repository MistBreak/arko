#ifndef ARKO_CEF_INTERNAL_H_
#define ARKO_CEF_INTERNAL_H_

#include <string>
#include "arko_cef_bridge.h"

namespace arko_cef_util {
char* DuplicateCString(const std::string& src);
}

#if defined(__OBJC__)
#import <Foundation/Foundation.h>
bool arko_ax_cache_seed_session_nodes(ArkoAxTreeCacheRef cache,
                                      const char* session_id,
                                      NSArray* raw_nodes);
bool arko_ax_cache_apply_delta_nodes(ArkoAxTreeCacheRef cache,
                                     const char* session_id,
                                     NSArray* delta_nodes);
char* arko_cef_transform_cdp_ax_nodes_array(NSArray* raw_nodes,
                                            const char* source_tag,
                                            int32_t* out_ref_ids,
                                            int32_t* out_backend_node_ids,
                                            bool* out_sensitive_flags,
                                            NSMutableArray<NSString*>* out_session_ids,
                                            int32_t max_mappings,
                                            int32_t* out_mapping_count);
char* arko_ax_cache_export_snapshot_with_sessions(
    ArkoAxTreeCacheRef cache,
    int32_t* out_ref_ids,
    int32_t* out_backend_node_ids,
    bool* out_sensitive_flags,
    NSMutableArray<NSString*>* out_session_ids,
    int32_t max_mappings,
    int32_t* out_mapping_count);
bool arko_cef_extract_cdp_box_model_center_dict(NSDictionary* root_dict,
                                                double* out_x,
                                                double* out_y);
#endif

#if defined(ARKO_HAS_CEF_SDK)

#import <AppKit/AppKit.h>
#include <atomic>
#include <string_view>
#include "include/cef_browser.h"
#include "include/cef_download_handler.h"
#include "include/cef_request_context.h"
#include "include/cef_resource_request_handler.h"

namespace arko_cef_internal {

extern ArkoCefCallbacks g_callbacks;
extern std::atomic<bool> g_cef_initialized;
extern std::atomic<int> g_loading_surface_count;

void PerformCefMessagePumpWork();
void ScheduleMessagePumpWorkOnMainRunLoop(int64_t delay_ms);
CefRefPtr<CefRequestContext> AcquirePartitionContext(const std::string& partition_id);
std::string UniqueDownloadPath(const std::string& suggested_name);

void RegisterActiveDownload(const std::string& dl_id,
                            CefRefPtr<CefDownloadItemCallback> cb);
void UnregisterActiveDownload(const std::string& dl_id);
void DestroyAllLiveSurfaces();
bool HasAnyLoadingLiveSurface();
bool IsAdblockEnabledFast();
bool ShouldBlockThirdPartyTrackerURL(std::string_view request_url,
                                     std::string_view page_or_initiator_url);
CefRefPtr<CefResourceRequestHandler> SharedCancelResourceRequestHandler();

}  // namespace arko_cef_internal

#endif  // defined(ARKO_HAS_CEF_SDK)

#endif  // ARKO_CEF_INTERNAL_H_
