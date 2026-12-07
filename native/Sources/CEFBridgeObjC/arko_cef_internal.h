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
#endif

#if defined(ARKO_HAS_CEF_SDK)

#import <AppKit/AppKit.h>
#include "include/cef_browser.h"
#include "include/cef_download_handler.h"
#include "include/cef_request_context.h"

namespace arko_cef_internal {

extern ArkoCefCallbacks g_callbacks;
extern bool g_cef_initialized;

void PerformCefMessagePumpWork();
void ScheduleMessagePumpWorkOnMainRunLoop(int64_t delay_ms);
CefRefPtr<CefRequestContext> AcquirePartitionContext(const std::string& partition_id);
std::string UniqueDownloadPath(const std::string& suggested_name);

void RegisterActiveDownload(const std::string& dl_id,
                            CefRefPtr<CefDownloadItemCallback> cb);
void UnregisterActiveDownload(const std::string& dl_id);
void DestroyAllLiveSurfaces();

}  // namespace arko_cef_internal

#endif  // defined(ARKO_HAS_CEF_SDK)

#endif  // ARKO_CEF_INTERNAL_H_
