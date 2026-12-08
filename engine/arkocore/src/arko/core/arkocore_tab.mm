#import "arko/core/public/ArkoCore.h"

#include <optional>
#include <string>
#include <vector>

#include "base/functional/bind.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/arko/ac_load_signals.h"
#include "chrome/browser/arko/ac_tab_restore.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/performance_manager/policies/cannot_discard_reason.h"
#include "chrome/browser/performance_manager/policies/discard_eligibility_policy.h"
#include "chrome/browser/performance_manager/policies/page_discarding_helper.h"
#include "chrome/browser/performance_manager/public/user_tuning/user_performance_tuning_manager.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/resource_coordinator/lifecycle_unit_state.mojom.h"
#include "chrome/browser/resource_coordinator/tab_lifecycle_unit_external.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/recently_audible_helper.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/unload_controller.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/find_in_page/find_tab_helper.h"
#include "components/find_in_page/find_types.h"
#include "components/performance_manager/public/graph/graph.h"
#include "components/performance_manager/public/graph/page_node.h"
#include "components/performance_manager/public/performance_manager.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "third_party/skia/include/core/SkColor.h"
#include "ui/gfx/image/image.h"
#include "url/gurl.h"
#include "url/origin.h"
#include "url/scheme_host_port.h"
#include "arko/core/ac_autofill_prompt.h"
#include "arko/core/ac_autofill_trigger.h"
#include "arko/core/ac_browser.h"
#include "arko/core/ac_content_hooks.h"
#include "arko/core/ac_discard_veto.h"
#include "arko/core/ac_extension_view.h"
#include "arko/core/ac_page_channel.h"
#include "arko/core/ac_password_prompt.h"
#include "arko/core/ac_tab_info.h"
#import "arko/core/arkocore_api_internal.h"
#import "arko/core/arkocore_internal.h"
#import "arko/core/arkocore_tab_internal.h"

using arkocore::NS;

static BOOL OnlySoftDiscardKeeps(NSArray<NSNumber*>* kept) {
  using performance_manager::policies::CannotDiscardReason;
  if (!kept.count) {
    return NO;
  }
  for (NSNumber* code in kept) {
    const int reason = code.intValue;
    if (reason != static_cast<int>(CannotDiscardReason::kNotificationsEnabled) &&
        reason != static_cast<int>(CannotDiscardReason::kPinnedTab) &&
        reason != static_cast<int>(CannotDiscardReason::kBackgroundActivity)) {
      return NO;
    }
  }
  return YES;
}

@interface ArkoCoreInputSuppression : NSObject
- (instancetype)initWithContents:(content::WebContents*)contents;
@end

@implementation ArkoCoreInputSuppression {
  std::optional<content::WebContents::ScopedIgnoreInputEvents> _ignoring;
}

- (instancetype)initWithContents:(content::WebContents*)contents {
  if ((self = [super init])) {
    _ignoring.emplace(contents->IgnoreInputEvents(std::nullopt));
  }
  return self;
}

- (void)dealloc {
  _ignoring.reset();
}

@end

@implementation ArkoCoreTab

@synthesize delegate = _delegate;

- (instancetype)initWithContents:(content::WebContents*)contents {
  if ((self = [super init])) {
    static int lastBrowserId = 0;
    _contents = contents;
    _browserId = ++lastBrowserId;
  }
  return self;
}

- (int)browserId {
  return _browserId;
}

- (BOOL)initialDocumentAccessed {
  return _contents && content::ArkoHasAccessedInitialMainDocument(_contents);
}

- (BOOL)committedInitial {
  if (!_contents) {
    return NO;
  }
  content::NavigationEntry* entry = _contents->GetController().GetLastCommittedEntry();
  return !entry || entry->IsInitialEntry();
}

+ (NSString*)originForURL:(NSString*)url {
  GURL gurl(base::SysNSStringToUTF8(url ?: @""));
  if (!gurl.is_valid()) {
    return nil;
  }
  const url::Origin origin = url::Origin::Create(gurl);
  const url::SchemeHostPort& tuple = origin.GetTupleOrPrecursorTupleIfOpaque();
  return tuple.IsValid() ? base::SysUTF8ToNSString(tuple.Serialize()) : @"";
}

- (NSString*)committedOrigin {
  if (!_contents) {
    return nil;
  }
  content::NavigationEntry* entry = _contents->GetController().GetLastCommittedEntry();
  if (!entry || entry->IsInitialEntry()) {
    return nil;
  }
  const url::SchemeHostPort& tuple =
      _contents->GetPrimaryMainFrame()->GetLastCommittedOrigin().GetTupleOrPrecursorTupleIfOpaque();
  return tuple.IsValid() ? base::SysUTF8ToNSString(tuple.Serialize()) : @"";
}

- (NSString*)documentOrigin {
  if (!_contents) {
    return nil;
  }
  content::NavigationEntry* entry = _contents->GetController().GetLastCommittedEntry();
  if (!entry || entry->IsInitialEntry()) {
    return nil;
  }
  const url::Origin& origin = _contents->GetPrimaryMainFrame()->GetLastCommittedOrigin();
  return origin.opaque() ? @"" : base::SysUTF8ToNSString(origin.Serialize());
}

- (id)suppressInput {
  return _contents ? [[ArkoCoreInputSuppression alloc] initWithContents:_contents] : nil;
}

- (NSString*)faviconURL {
  if (!_contents) {
    return nil;
  }
  const GURL& url = arkocore::TabBridge::GetOrCreate(_contents)->favicon_url();
  return url.is_valid() ? NS(url.spec()) : nil;
}

- (NSString*)themeColor {
  std::optional<SkColor> color = _contents ? _contents->GetThemeColor() : std::nullopt;
  if (!color) {
    return nil;
  }
  return [NSString stringWithFormat:@"#%02x%02x%02x", SkColorGetR(*color),
                                    SkColorGetG(*color), SkColorGetB(*color)];
}

- (BOOL)audible {
  if (!_contents) {
    return NO;
  }
  if (auto* helper = RecentlyAudibleHelper::FromWebContents(_contents)) {
    return helper->WasRecentlyAudible();
  }
  return _contents->IsCurrentlyAudible();
}

- (BOOL)muted {
  return _contents && _contents->IsAudioMuted();
}

- (void)setMuted:(BOOL)muted {
  if (_contents) {
    _contents->SetAudioMuted(muted);
  }
}

- (NSDictionary*)securityInfo {
  return arkocore::SecurityInfoFor(_contents);
}

- (BOOL)discard {
  if (!_contents) {
    return NO;
  }
  arkocore::TabBridge* asking = arkocore::TabBridge::FromWebContents(_contents);
  if (asking && asking->holds_leave_ask()) {
    return NO;
  }
  auto* unit =
      resource_coordinator::TabLifecycleUnitExternal::FromWebContents(_contents);
  return unit && unit->DiscardTab(
                     ::mojom::LifecycleUnitDiscardReason::EXTERNAL);
}

- (NSArray<NSNumber*>*)sleepIfHiddenFor:(NSTimeInterval)seconds {
  namespace policies = performance_manager::policies;
  using performance_manager::PerformanceManager;
  NSArray<NSNumber*>* unavailable = @[ @-1 ];
  if (!_contents) {
    return unavailable;
  }
  if (_contents->WasDiscarded()) {
    return @[];
  }
  NSMutableArray<NSNumber*>* vetoes = [NSMutableArray array];
  for (arkocore::DiscardVeto veto : arkocore::DiscardVetoesFor(_contents)) {
    [vetoes addObject:@(static_cast<int>(veto))];
  }
  if (!PerformanceManager::IsAvailable()) {
    return unavailable;
  }
  base::WeakPtr<performance_manager::PageNode> page =
      PerformanceManager::GetPrimaryPageNodeForWebContents(_contents);
  if (!page) {
    return unavailable;
  }
  performance_manager::Graph* graph = page->GetGraph();
  auto* eligibility = policies::DiscardEligibilityPolicy::GetFromGraph(graph);
  auto* discarding = policies::PageDiscardingHelper::GetFromGraph(graph);
  if (!eligibility || !discarding) {
    return unavailable;
  }
  const auto reason =
      policies::DiscardEligibilityPolicy::DiscardReason::PROACTIVE;
  std::vector<policies::CannotDiscardReason> kept_by;
  policies::CanDiscardResult eligible;
  {
    arkocore::ScopedDiscardVetoBypass chrome_reasons_only;
    eligible = eligibility->CanDiscardWithCustomRecentVisibilityWindow(
        page.get(), reason, base::Seconds(seconds), &kept_by);
  }
  if (eligible != policies::CanDiscardResult::kEligible || vetoes.count) {
    NSMutableArray<NSNumber*>* codes = vetoes;
    for (policies::CannotDiscardReason kept : kept_by) {
      [codes addObject:@(static_cast<int>(kept))];
    }
    return codes.count ? codes : unavailable;
  }
  if (!discarding->ImmediatelyDiscardMultiplePages({page.get()}, reason)) {
    return unavailable;
  }
  return @[];
}

- (NSArray<NSNumber*>*)sleepIfUnusedFor:(NSTimeInterval)seconds {
  NSArray<NSNumber*>* kept = [self sleepIfHiddenFor:seconds];
  if (!OnlySoftDiscardKeeps(kept) || ![self discard] || !self.discarded) {
    return kept;
  }
  return @[ @(arkocore::kSleptPastSoftKeeps) ];
}

- (BOOL)discarded {
  return _contents && _contents->WasDiscarded();
}

- (BOOL)unloadKeepingHistory {
  if (!_contents || !_contents->WasDiscarded() || arkocore::IsNotifyingAny() ||
      browser_shutdown::IsTryingToQuit()) {
    return NO;
  }
  BrowserWindowInterface* browser =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(_contents);
  arkocore::TabBridge* bridge = arkocore::TabBridge::GetOrCreate(_contents);
  if (!browser || !arkocore::WindowHost::ForBrowser(browser) ||
      bridge->closing_after_unload() ||
      UnloadController::From(browser)->is_attempting_to_close_browser() ||
      browser->GetTabStripModel()->GetIndexOfWebContents(_contents) ==
          TabStripModel::kNoTab) {
    return NO;
  }
  if (!arko::KeepTabHistoryWhenClosed(_contents)) {
    return NO;
  }
  bridge->set_closed_by_host();
  arkocore::DeleteTabClosedByHost(_contents, arkocore::ClosedTabRecord::kNone);
  return !_contents;
}

- (NSString*)discardReason {
  if (!_contents || !_contents->WasDiscarded()) {
    return nil;
  }
  auto* usage = performance_manager::user_tuning::UserPerformanceTuningManager::
      PreDiscardResourceUsage::FromWebContents(_contents);
  if (!usage) {
    return nil;
  }
  switch (usage->discard_reason()) {
    case ::mojom::LifecycleUnitDiscardReason::EXTERNAL:
      return @"external";
    case ::mojom::LifecycleUnitDiscardReason::URGENT:
      return @"urgent";
    case ::mojom::LifecycleUnitDiscardReason::PROACTIVE:
      return @"proactive";
    case ::mojom::LifecycleUnitDiscardReason::SUGGESTED:
      return @"suggested";
    case ::mojom::LifecycleUnitDiscardReason::FROZEN_WITH_GROWING_MEMORY:
      return @"frozen";
  }
  return nil;
}

- (BOOL)frozen {
  return _contents && arkocore::TabBridge::GetOrCreate(_contents)->frozen();
}

- (void)setFrozen:(BOOL)frozen {
  if (frozen && _contents &&
      _contents->GetVisibility() == content::Visibility::VISIBLE) {
    return;
  }
  if (_contents) {
    arkocore::TabBridge::GetOrCreate(_contents)->set_frozen(frozen);
    _contents->SetPageFrozen(frozen);
  }
}

- (void)resolveUnresponsive:(BOOL)terminate {
  if (_contents) {
    arkocore::TabBridge::GetOrCreate(_contents)->ResolveUnresponsive(terminate);
  }
}

- (NSSize)preferredSize {
  const gfx::Size size =
      _contents ? arkocore::ExtensionPopupPreferredSize(_contents) : gfx::Size();
  return NSMakeSize(size.width(), size.height());
}

- (NSDictionary<NSString*, NSNumber*>*)popupFeatures {
  arkocore::TabBridge* bridge =
      _contents ? arkocore::TabBridge::FromWebContents(_contents) : nullptr;
  return bridge ? bridge->popup_features() : nil;
}

- (BOOL)showAutofillSuggestions:(BOOL)passwords {
  return arkocore::ShowAutofillSuggestions(_contents, passwords);
}

- (content::WebContents*)contents {
  return _contents;
}

- (void)contentsDestroyed {
  _contents = nullptr;
}

- (void)notify:(SEL)selector {
  id<ArkoCoreTabDelegate> delegate = _delegate;
  if ([delegate respondsToSelector:selector]) {
    [delegate performSelector:selector withObject:self];
  }
}

- (BOOL)closed {
  if (!_contents) {
    return YES;
  }
  arkocore::TabBridge* bridge = arkocore::TabBridge::FromWebContents(_contents);
  return bridge && bridge->closing_after_unload();
}

- (NSView*)view {
  return _contents ? _contents->GetNativeView().GetNativeNSView() : nil;
}

- (ArkoCoreProfile*)profile {
  return _contents ? [ArkoCoreProfile
                         wrapperFor:Profile::FromBrowserContext(
                                        _contents->GetBrowserContext())]
                   : nil;
}

- (int)tabId {
  return _contents ? sessions::SessionTabHelper::IdForTab(_contents).id() : -1;
}

- (NSString*)url {
  return _contents ? NS(_contents->GetVisibleURL().spec()) : @"";
}

- (NSString*)title {
  return _contents ? NS(_contents->GetTitle()) : @"";
}

- (BOOL)loading {
  return _contents && _contents->ShouldShowLoadingUI();
}

- (double)progress {
  return _contents ? arko::LoadSignals::Sanitized(_contents->GetLoadProgress())
                         .value_or(0)
                   : 0;
}

- (NSImage*)favicon {
  if (!_contents) {
    return nil;
  }
  auto* driver = favicon::ContentFaviconDriver::FromWebContents(_contents);
  if (!driver || !driver->FaviconIsValid()) {
    return nil;
  }
  gfx::Image image = driver->GetFavicon();
  return image.IsEmpty() ? nil : image.ToNSImage();
}

- (BOOL)canGoBack {
  return _contents && _contents->GetController().CanGoBack();
}

- (BOOL)canGoForward {
  return _contents && _contents->GetController().CanGoForward();
}

- (void)focus {
  if (_contents) {
    auto focusing = arkocore::TabBridge::GetOrCreate(_contents)->HostFocuses();
    _contents->Focus();
  }
}

- (void)find:(NSString*)text forward:(BOOL)forward {
  if (!_contents) {
    return;
  }
  arkocore::TabBridge::GetOrCreate(_contents)->EnsureFindObserved();
  if (auto* helper = find_in_page::FindTabHelper::FromWebContents(_contents)) {
    helper->StartFinding(base::SysNSStringToUTF16(text), forward,
                         false, true);
  }
}

- (void)stopFinding {
  if (!_contents) {
    return;
  }
  if (auto* helper = find_in_page::FindTabHelper::FromWebContents(_contents)) {
    helper->StopFinding(find_in_page::SelectionAction::kKeep);
  }
}

- (BOOL)temporary {
  return _contents && arkocore::TabBridge::GetOrCreate(_contents)->temporary();
}

- (void)setTemporary:(BOOL)temporary {
  if (_contents) {
    arkocore::TabBridge::GetOrCreate(_contents)->SetTemporary(temporary);
  }
}

- (void)deliverHeldPageMessages {
  if (_contents) {
    arkocore::PageChannel::GetOrCreate(_contents)->DeliverHeld();
  }
}

- (void)setTemporarySource:(ArkoCoreTab*)source {
  if (_contents) {
    arkocore::TabBridge::GetOrCreate(_contents)->SetTemporarySource(
        source && source->_contents
            ? sessions::SessionTabHelper::IdForTab(source->_contents).id()
            : 0);
  }
}

- (void)closeNow {
  if (arkocore::DeferWhileAnyNotifies(^{
        [self closeNow];
      })) {
    return;
  }
  if (!_contents || arkocore::CloseExtensionView(_contents)) {
    return;
  }
  BrowserWindowInterface* browser =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(_contents);
  if (!browser) {
    return;
  }
  arkocore::TabBridge* bridge = arkocore::TabBridge::GetOrCreate(_contents);
  if (bridge->closing_after_unload() ||
      browser->GetTabStripModel()->GetIndexOfWebContents(_contents) ==
          TabStripModel::kNoTab) {
    return;
  }
  if (bridge->asking_before_leaving() && !browser_shutdown::HasShutdownStarted()) {
    bridge->CloseAfterLeaveAsk();
    return;
  }
  bridge->set_closed_by_host();
  if (!browser_shutdown::HasShutdownStarted() &&
      _contents->NeedToFireBeforeUnloadOrUnloadEvents()) {
    bridge->CloseAfterUnloadHandlers(
        browser_shutdown::IsTryingToQuit() ||
        UnloadController::From(browser)->is_attempting_to_close_browser());
    return;
  }
  arkocore::DeleteTabClosedByHost(_contents);
}

- (BOOL)asksBeforeLeaving {
  if (!_contents) {
    return NO;
  }
  arkocore::TabBridge* bridge = arkocore::TabBridge::FromWebContents(_contents);
  if (bridge && bridge->asking_before_leaving()) {
    return YES;
  }
  return !(bridge && bridge->closing_after_unload()) &&
         _contents->NeedToFireBeforeUnload();
}

- (void)askBeforeLeaving:(void (^)(BOOL leave))answer {
  if (!self.asksBeforeLeaving) {
    answer(YES);
    return;
  }
  arkocore::TabBridge::GetOrCreate(_contents)->AskBeforeLeaving(
      base::BindOnce(^(bool leave) {
        answer(leave);
      }));
}

- (void)close {
  if (arkocore::DeferWhileAnyNotifies(^{
        [self close];
      })) {
    return;
  }
  if (!_contents || arkocore::CloseExtensionView(_contents)) {
    return;
  }
  BrowserWindowInterface* browser =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(_contents);
  if (!browser) {
    return;
  }
  arkocore::TabBridge* bridge = arkocore::TabBridge::GetOrCreate(_contents);
  if (bridge->asking_before_leaving() && !browser_shutdown::HasShutdownStarted()) {
    bridge->CloseAfterLeaveAsk();
    return;
  }
  bridge->set_closed_by_host();
  TabStripModel* model = browser->GetTabStripModel();
  int index = model->GetIndexOfWebContents(_contents);
  if (index != TabStripModel::kNoTab) {
    uint32_t close_types = TabCloseTypes::CLOSE_USER_GESTURE;
    if (!arkocore::OnlyShowedBlank(_contents)) {
      close_types |= TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB;
    }
    model->CloseWebContentsAt(index, close_types);
  }
}

- (NSDictionary<NSString*, id>*)passwordPrompt {
  return arkocore::PasswordPrompt(_contents);
}

- (void)resolvePasswordPrompt:(NSString*)action
                     username:(NSString*)username
                     password:(NSString*)password {
  arkocore::ResolvePasswordPrompt(_contents, action, username, password);
}

- (NSDictionary<NSString*, id>*)autofillPrompt {
  return arkocore::AutofillPrompt(_contents);
}

- (void)resolveAutofillPrompt:(NSInteger)promptId action:(NSString*)action {
  arkocore::ResolveAutofillPrompt(_contents, promptId, action);
}

@end
