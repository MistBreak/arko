#import "arko/core/public/ArkoCore.h"

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/auto_reset.h"
#include "base/base64.h"
#include "base/pickle.h"
#include "base/strings/sys_string_conversions.h"
#include "base/time/time.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/browser_tabrestore.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/navigator/browser_navigator.h"
#include "chrome/browser/ui/navigator/browser_navigator_params.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_model.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#import "components/remote_cocoa/app_shim/bridged_content_view.h"
#import "components/remote_cocoa/app_shim/native_widget_mac_frameless_nswindow.h"
#include "components/sessions/core/serialized_navigation_entry.h"
#include "components/sessions/core/serialized_user_agent_override.h"
#include "content/public/browser/web_contents.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "url/gurl.h"
#include "arko/core/ac_browser.h"
#include "arko/core/ac_contents_background.h"
#include "arko/core/ac_extension_view.h"
#import "arko/core/arkocore_internal.h"

@interface BridgedContentView (ArkoEmbedded)
- (NSView*)arkoEmbeddedSubview;
@end

@implementation ArkoCoreWindow {
  std::unique_ptr<arkocore::WindowHost> _host;
}

+ (NSView*)embeddedRootOfWindow:(NSWindow*)window {
  NSView* content = window.contentView;
  return [content isKindOfClass:[BridgedContentView class]]
             ? [static_cast<BridgedContentView*>(content) arkoEmbeddedSubview]
             : nil;
}

+ (Class)contentViewClass {
  return [BridgedContentView class];
}

+ (BOOL)isChromeFramelessWindow:(NSWindow*)window {
  return [window isKindOfClass:[NativeWidgetMacFramelessNSWindow class]];
}

@synthesize delegate = _delegate;

- (instancetype)initWithContentRect:(NSRect)rect {
  if ((self = [super init])) {
    _host = std::make_unique<arkocore::WindowHost>(self,
                                                 gfx::ScreenRectFromNSRect(rect));
  }
  return self;
}

- (arkocore::WindowHost*)host {
  return _host.get();
}

- (NSWindow*)window {
  return _host->ns_window();
}

- (NSView*)hostView {
  return _host->host_view();
}

- (ArkoCoreTab*)openTab:(NSString*)url
              profile:(ArkoCoreProfile*)profile
           foreground:(BOOL)foreground {
  Browser* browser = _host->BrowserFor(profile.chromeProfile);
  if (!browser) {
    return nil;
  }
  const bool ahead = !url.length;
  NavigateParams params(browser, GURL(ahead ? "about:blank" : base::SysNSStringToUTF8(url)),
                        ui::PAGE_TRANSITION_TYPED);
  params.disposition = foreground ? WindowOpenDisposition::kNewForegroundTab
                                  : WindowOpenDisposition::kNewBackgroundTab;
  params.window_action = NavigateParams::WindowAction::kNoAction;
  auto pending = _host->ScopedPendingOpen({params.disposition, nullptr});
  Navigate(&params);
  content::WebContents* contents = params.navigated_or_inserted_contents;
  if (!contents) {
    return nil;
  }
  arkocore::TabBridge* bridge = arkocore::TabBridge::GetOrCreate(contents);
  if (ahead) {
    bridge->set_made_ahead();
    arkocore::MarkAheadBlank(contents);
  }
  return bridge->tab();
}

- (ArkoCoreTab*)openExtensionView:(NSString*)url
                        profile:(ArkoCoreProfile*)profile
                           kind:(NSString*)kind {
  content::WebContents* contents = arkocore::OpenExtensionView(
      _host->ExistingBrowserFor(profile.chromeProfile), GURL(base::SysNSStringToUTF8(url)),
      [kind isEqualToString:@"sidePanel"] ? arkocore::ExtensionViewKind::kSidePanel
                                          : arkocore::ExtensionViewKind::kPopup);
  return contents ? arkocore::TabBridge::GetOrCreate(contents)->tab() : nil;
}

- (ArkoCoreProfile*)activeProfile {
  Profile* profile = _host->active_profile();
  return profile ? [ArkoCoreProfile wrapperFor:profile] : nil;
}

- (void)setActiveProfile:(ArkoCoreProfile*)profile {
  if (profile.chromeProfile) {
    _host->SetActiveProfile(profile.chromeProfile);
  }
}

- (void)activateTab:(ArkoCoreTab*)tab {
  if (arkocore::DeferWhileTabStripNotifies(^{
        [self activateTab:tab];
      })) {
    return;
  }
  content::WebContents* contents = tab.contents;
  if (!contents) {
    return;
  }
  BrowserWindowInterface* browser =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(contents);
  if (!browser) {
    return;
  }
  auto focusing = arkocore::TabBridge::GetOrCreate(contents)->HostFocuses();
  _host->NoteHostActivated(static_cast<Browser*>(browser));
  TabStripModel* model = browser->GetTabStripModel();
  int index = model->GetIndexOfWebContents(contents);
  if (index != TabStripModel::kNoTab && index != model->active_index()) {
    model->ActivateTabAt(index);
  }
}

- (NSArray<ArkoCoreTab*>*)tabsForProfile:(ArkoCoreProfile*)profile {
  NSMutableArray* tabs = [NSMutableArray array];
  Browser* browser = _host->ExistingBrowserFor(profile.chromeProfile);
  if (!browser) {
    return tabs;
  }
  TabStripModel* model = browser->GetTabStripModel();
  for (int i = 0; i < model->count(); ++i) {
    [tabs addObject:arkocore::TabBridge::GetOrCreate(model->GetWebContentsAt(i))
                        ->tab()];
  }
  return tabs;
}

- (int)chromeWindowIdForProfile:(ArkoCoreProfile*)profile {
  Browser* browser = _host->ExistingBrowserFor(profile.chromeProfile);
  return browser ? browser->GetSessionID().id() : -1;
}

- (BOOL)executeChromeCommand:(int)commandId profile:(ArkoCoreProfile*)profile {
  Browser* browser = _host->ExistingBrowserFor(profile.chromeProfile);
  return browser && chrome::ExecuteCommand(browser, commandId);
}

- (BOOL)internal {
  return _host->internal();
}

- (void)setInternal:(BOOL)internal {
  _host->set_internal(internal);
}

- (BOOL)automation {
  return _host->automation();
}

- (void)setAutomation:(BOOL)automation {
  _host->set_automation(automation);
}

- (void)showInactive {
  _host->ShowInactive();
}

- (BOOL)actedFullScreen {
  return _host->acted_fullscreen();
}

- (void)setActedFullScreen:(BOOL)acted {
  _host->set_acted_fullscreen(acted);
}

- (ArkoCoreAdoption)canAdoptTab:(ArkoCoreTab*)tab {
  content::WebContents* contents = tab.contents;
  if (!contents) {
    return ArkoCoreAdoptionRefused;
  }
  BrowserWindowInterface* from =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(contents);
  if (!from) {
    return ArkoCoreAdoptionAdopted;
  }
  Profile* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  if (_host->ExistingBrowserFor(profile) == from) {
    return ArkoCoreAdoptionAdopted;
  }
  arkocore::WindowHost* holder = arkocore::WindowHost::ForBrowser(from);
  if (holder && holder->automation()) {
    return ArkoCoreAdoptionRefused;
  }
  using TabAdmission = arkocore::WindowHost::TabAdmission;
  const auto admission = _host->AdmitTabsFor(profile);
  if (admission == TabAdmission::kRefused ||
      !arkocore::WindowHost::LetsTabsGo(from, contents)) {
    return ArkoCoreAdoptionRefused;
  }
  return admission == TabAdmission::kBusy || arkocore::IsNotifyingTabStrip()
             ? ArkoCoreAdoptionBusy
             : ArkoCoreAdoptionAdopted;
}

- (ArkoCoreAdoption)adoptTab:(ArkoCoreTab*)tab {
  const ArkoCoreAdoption adoption = [self canAdoptTab:tab];
  if (adoption != ArkoCoreAdoptionAdopted) {
    return adoption;
  }
  content::WebContents* contents = tab.contents;
  BrowserWindowInterface* from =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(contents);
  if (!from) {
    return ArkoCoreAdoptionAdopted;
  }
  Browser* to = _host->BrowserFor(
      Profile::FromBrowserContext(contents->GetBrowserContext()));
  if (from == to) {
    return ArkoCoreAdoptionAdopted;
  }
  if (!to) {
    return ArkoCoreAdoptionRefused;
  }
  TabStripModel* source = from->GetTabStripModel();
  const int index = source->GetIndexOfWebContents(contents);
  if (index == TabStripModel::kNoTab) {
    return ArkoCoreAdoptionRefused;
  }
  std::unique_ptr<tabs::TabModel> moved = source->DetachTabAtForInsertion(index);
  if (!moved) {
    return ArkoCoreAdoptionRefused;
  }
  TabStripModel* target = to->GetTabStripModel();
  target->InsertDetachedTabAt(target->count(), std::move(moved),
                              AddTabTypes::ADD_NONE);
  return ArkoCoreAdoptionAdopted;
}

- (void)placeTab:(ArkoCoreTab*)tab index:(int)index pinned:(BOOL)pinned {
  if (arkocore::DeferWhileTabStripNotifies(^{
        [self placeTab:tab index:index pinned:pinned];
      })) {
    return;
  }
  content::WebContents* contents = tab.contents;
  if (!contents) {
    return;
  }
  BrowserWindowInterface* browser =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(contents);
  if (!browser || arkocore::WindowHost::ForBrowser(browser) != _host.get()) {
    return;
  }
  TabStripModel* model = browser->GetTabStripModel();
  int at = model->GetIndexOfWebContents(contents);
  if (at == TabStripModel::kNoTab) {
    return;
  }
  if (model->IsTabPinned(at) != static_cast<bool>(pinned)) {
    at = model->SetTabPinned(at, pinned);
  }
  const int pinned_count = model->IndexOfFirstNonPinnedTab();
  int to = std::clamp(index, 0, model->count() - 1);
  to = pinned ? std::min(to, pinned_count - 1) : std::max(to, pinned_count);
  if (to != at) {
    model->MoveWebContentsAt(at, to, false);
  }
}

- (ArkoCoreTab*)restoreTab:(NSString*)state
                 profile:(ArkoCoreProfile*)profile
              foreground:(BOOL)foreground {
  if (arkocore::IsNotifyingTabStrip()) {
    return nil;
  }
  std::optional<std::vector<uint8_t>> bytes =
      state ? base::Base64Decode(base::SysNSStringToUTF8(state)) : std::nullopt;
  if (!bytes || bytes->empty()) {
    return nil;
  }
  base::Pickle pickle = base::Pickle::WithUnownedBuffer(*bytes);
  base::PickleIterator it(pickle);
  int version = 0, selected = 0, count = 0;
  if (!it.ReadInt(&version) || version != 1 || !it.ReadInt(&selected) ||
      !it.ReadInt(&count) || count <= 0 || count > 1000) {
    return nil;
  }
  std::vector<sessions::SerializedNavigationEntry> navigations;
  for (int i = 0; i < count; ++i) {
    sessions::SerializedNavigationEntry entry;
    if (!entry.ReadFromPickle(&it)) {
      return nil;
    }
    navigations.push_back(std::move(entry));
  }
  selected = std::clamp(selected, 0, count - 1);
  Browser* browser = _host->BrowserFor(profile.chromeProfile);
  if (!browser) {
    return nil;
  }
  auto pending = _host->ScopedPendingOpen(
      {foreground ? WindowOpenDisposition::kNewForegroundTab
                  : WindowOpenDisposition::kNewBackgroundTab,
       nullptr});
  content::WebContents* contents = chrome::AddRestoredTab(
      browser, navigations, browser->GetTabStripModel()->count(), selected,
      std::string(), std::nullopt, foreground,
      false, base::TimeTicks::Now(), base::Time::Now(),
      nullptr, sessions::SerializedUserAgentOverride(),
      {}, false,
      std::nullopt);
  return contents ? arkocore::TabBridge::GetOrCreate(contents)->tab() : nil;
}

- (ArkoCoreTab*)duplicateTab:(ArkoCoreTab*)source
                   profile:(ArkoCoreProfile*)profile
                foreground:(BOOL)foreground {
  if (arkocore::IsNotifyingTabStrip()) {
    return nil;
  }
  content::WebContents* contents = source.contents;
  Profile* chrome_profile = profile.chromeProfile;
  if (!contents || !chrome_profile ||
      Profile::FromBrowserContext(contents->GetBrowserContext()) != chrome_profile) {
    return nil;
  }
  Browser* browser = _host->BrowserFor(chrome_profile);
  if (!browser) {
    return nil;
  }
  std::unique_ptr<content::WebContents> copy = contents->Clone();
  content::WebContents* raw = copy.get();
  auto pending = _host->ScopedPendingOpen(
      {foreground ? WindowOpenDisposition::kNewForegroundTab
                  : WindowOpenDisposition::kNewBackgroundTab,
       contents->GetWeakPtr()});
  TabStripModel* model = browser->GetTabStripModel();
  model->InsertWebContentsAt(model->count(), std::move(copy),
                             foreground ? AddTabTypes::ADD_ACTIVE : AddTabTypes::ADD_NONE);
  return arkocore::TabBridge::GetOrCreate(raw)->tab();
}

- (void)prepareProfile:(ArkoCoreProfile*)profile {
  if (!_host->active_profile()) {
    [self setActiveProfile:profile];
  }
}

- (void)close {
  _host->Close();
}

@end
