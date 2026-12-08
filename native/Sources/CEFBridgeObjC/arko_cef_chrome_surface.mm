// Copyright 2026 MistBreak.
// Route A Pure `CEF_RUNTIME_STYLE_CHROME` Surface Host, Continuous Rounded-Corner
// Child Window Synchronizer, Offscreen Parallel Shadow Agent Surface Host,
// Stealth Isolated World (`arko_isolated`), CDP Network JSON/GraphQL Ring-Buffer,
// & Multi-Frame OOPIF Hardware Input Pipeline.

#import <AppKit/AppKit.h>
#import <Cocoa/Cocoa.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <sstream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "arko_cef_bridge.h"
#include "arko_cef_internal.h"

#if defined(ARKO_HAS_CEF_SDK)

#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_command_handler.h"
#include "include/cef_command_ids.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_display_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_find_handler.h"
#include "include/cef_keyboard_handler.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_load_handler.h"
#include "include/cef_permission_handler.h"
#include "include/cef_registration.h"
#include "include/cef_request_context.h"
#include "include/cef_request_handler.h"
#include "include/cef_resource_request_handler.h"
#include "include/views/cef_browser_view.h"
#include "include/views/cef_browser_view_delegate.h"
#include "include/views/cef_window.h"
#include "include/views/cef_window_delegate.h"
#include "include/wrapper/cef_helpers.h"

// ============================================================================
// 1. Host Container NSView (Synchronizes Pure Chrome-Runtime Child NSWindow)
// ============================================================================

@interface ArkoCefContainerView : NSView {
 @private
  NSMutableArray* _winObservers;
  NSMutableArray* _ancestorFrameObservers;
  NSRect _lastAppliedScreenRect;
  BOOL _hasLastAppliedScreenRect;
  BOOL _lastReportedVisible;
}
@property(nonatomic, assign) BOOL isDarkTheme;
@property(nonatomic, weak) NSWindow* hostedChromeWindow;
@property(nonatomic, copy) void (^onFirstVisibleShow)(void);
@property(nonatomic, copy) void (^onVisibilityChanged)(BOOL visible);
- (instancetype)initWithFrame:(NSRect)frameRect isDark:(BOOL)isDark;
- (void)syncEmbeddedChromeWindow;
- (void)detachEmbeddedChromeWindow;
@end

@implementation ArkoCefContainerView

- (BOOL)isFlipped {
  return YES;
}

- (instancetype)initWithFrame:(NSRect)frameRect isDark:(BOOL)isDark {
  self = [super initWithFrame:frameRect];
  if (self) {
    _isDarkTheme = isDark;
    _winObservers = [[NSMutableArray alloc] initWithCapacity:8];
    _ancestorFrameObservers = [[NSMutableArray alloc] initWithCapacity:6];
    _lastAppliedScreenRect = NSZeroRect;
    _hasLastAppliedScreenRect = NO;
    _lastReportedVisible = YES;
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;
    self.autoresizesSubviews = YES;
    [self syncLayerBackdrop];
  }
  return self;
}

- (void)dealloc {
  [self removeParentWindowObservers];
  [self removeAncestorFrameObservers];
}

- (void)removeParentWindowObservers {
  if (!_winObservers || _winObservers.count == 0) {
    return;
  }
  NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
  for (id token in _winObservers) {
    [nc removeObserver:token];
  }
  [_winObservers removeAllObjects];
}

- (void)removeAncestorFrameObservers {
  if (!_ancestorFrameObservers || _ancestorFrameObservers.count == 0) {
    return;
  }
  NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
  for (id token in _ancestorFrameObservers) {
    [nc removeObserver:token];
  }
  [_ancestorFrameObservers removeAllObjects];
}

- (void)installParentWindowObserversIfActive {
  [self removeParentWindowObservers];
  NSWindow* parentWin = self.window;
  if (!parentWin || self.isHiddenOrHasHiddenAncestor) {
    return;
  }
  __weak ArkoCefContainerView* weakSelf = self;
  NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
  NSArray<NSNotificationName>* watchedNames = @[
    NSWindowDidMoveNotification,
    NSWindowDidResizeNotification,
    NSWindowDidBecomeKeyNotification,
    NSWindowDidBecomeMainNotification,
    NSWindowDidChangeOcclusionStateNotification,
    NSWindowDidDeminiaturizeNotification,
    NSWindowDidMiniaturizeNotification
  ];
  for (NSNotificationName name in watchedNames) {
    id tok = [nc addObserverForName:name
                             object:parentWin
                              queue:nil
                         usingBlock:^(NSNotification*) {
                           [weakSelf syncEmbeddedChromeWindow];
                         }];
    if (tok) {
      [_winObservers addObject:tok];
    }
  }
}

- (void)installAncestorFrameObservers {
  [self removeAncestorFrameObservers];
  if (!self.superview || !self.window || self.isHiddenOrHasHiddenAncestor) {
    return;
  }
  __weak ArkoCefContainerView* weakSelf = self;
  NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
  NSView* cur = self.superview;
  while (cur && cur != self.window.contentView) {
    cur.postsFrameChangedNotifications = YES;
    // Subscribe strictly to each specific ancestor view (`object: cur`, `queue: nil`)
    // instead of `object: nil` across the entire process — zero NSOperation allocations
    // and zero wakeups from unrelated SwiftUI/sidebar animations!
    id tok = [nc addObserverForName:NSViewFrameDidChangeNotification
                             object:cur
                              queue:nil
                         usingBlock:^(NSNotification*) {
                           [weakSelf syncEmbeddedChromeWindow];
                         }];
    if (tok) {
      [_ancestorFrameObservers addObject:tok];
    }
    cur = cur.superview;
  }
}

- (void)setIsDarkTheme:(BOOL)isDarkTheme {
  if (_isDarkTheme == isDarkTheme) return;
  _isDarkTheme = isDarkTheme;
  [self syncLayerBackdrop];
}

- (void)syncLayerBackdrop {
  self.layer.backgroundColor =
      (_isDarkTheme
           ? [NSColor colorWithSRGBRed:0.067 green:0.067 blue:0.075 alpha:1.0]
           : [NSColor whiteColor])
          .CGColor;
}

- (void)notifyVisibilityIfNeeded:(BOOL)visible {
  if (_lastReportedVisible == visible) return;
  _lastReportedVisible = visible;
  if (self.onVisibilityChanged) {
    self.onVisibilityChanged(visible);
  }
}

- (void)viewWillMoveToWindow:(NSWindow*)newWindow {
  [self removeParentWindowObservers];
  [self removeAncestorFrameObservers];
  if (!newWindow) {
    _hasLastAppliedScreenRect = NO;
    NSWindow* childWin = self.hostedChromeWindow;
    if (childWin) {
      if (childWin.parentWindow) {
        [childWin.parentWindow removeChildWindow:childWin];
      }
      if (childWin.isVisible) {
        [childWin orderOut:nil];
      }
    }
    [self notifyVisibilityIfNeeded:NO];
  }
  [super viewWillMoveToWindow:newWindow];
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self installParentWindowObserversIfActive];
  [self installAncestorFrameObservers];
  [self syncEmbeddedChromeWindow];
}

- (void)viewDidMoveToSuperview {
  [super viewDidMoveToSuperview];
  if (self.window) {
    [self installParentWindowObserversIfActive];
    [self installAncestorFrameObservers];
  }
  [self syncEmbeddedChromeWindow];
}

- (void)viewDidHide {
  [super viewDidHide];
  [self removeParentWindowObservers];
  [self removeAncestorFrameObservers];
  [self syncEmbeddedChromeWindow];
}

- (void)viewDidUnhide {
  [super viewDidUnhide];
  [self installParentWindowObserversIfActive];
  [self installAncestorFrameObservers];
  [self syncEmbeddedChromeWindow];
}

- (void)syncEmbeddedChromeWindow {
  NSWindow* childWin = self.hostedChromeWindow;
  if (!childWin) {
    return;
  }
  NSWindow* parentWin = self.window;
  const BOOL isWindowOccluded =
      parentWin != nil &&
      (parentWin.occlusionState & NSWindowOcclusionStateVisible) == 0;
  const BOOL canShow = (parentWin != nil) &&
                       parentWin.isVisible &&
                       !parentWin.isMiniaturized &&
                       !self.isHiddenOrHasHiddenAncestor &&
                       self.bounds.size.width > 4.0 &&
                       self.bounds.size.height > 4.0;
  if (!canShow) {
    _hasLastAppliedScreenRect = NO;
    if (childWin.parentWindow) {
      [childWin.parentWindow removeChildWindow:childWin];
    }
    if (childWin.isVisible) {
      [childWin orderOut:nil];
    }
    [self notifyVisibilityIfNeeded:NO];
    return;
  }

  [self notifyVisibilityIfNeeded:!isWindowOccluded];

  NSRect rectInWindow = [self convertRect:self.bounds toView:nil];
  NSRect rawOnScreen = [parentWin convertRectToScreen:rectInWindow];
  const CGFloat scale = std::max<CGFloat>(1.0, parentWin.backingScaleFactor);
  NSRect rectOnScreen = NSMakeRect(
      std::round(rawOnScreen.origin.x * scale) / scale,
      std::round(rawOnScreen.origin.y * scale) / scale,
      std::round(rawOnScreen.size.width * scale) / scale,
      std::round(rawOnScreen.size.height * scale) / scale);

  if (!_hasLastAppliedScreenRect ||
      !NSEqualRects(_lastAppliedScreenRect, rectOnScreen) ||
      !NSEqualRects(childWin.frame, rectOnScreen)) {
    _lastAppliedScreenRect = rectOnScreen;
    _hasLastAppliedScreenRect = YES;
    [childWin setFrame:rectOnScreen display:NO];
  }
  BOOL didAttachOrReveal = NO;
  if (self.onFirstVisibleShow) {
    void (^revealBlock)(void) = self.onFirstVisibleShow;
    self.onFirstVisibleShow = nil;
    revealBlock();
    if (!NSEqualRects(childWin.frame, rectOnScreen)) {
      [childWin setFrame:rectOnScreen display:NO];
    }
    didAttachOrReveal = YES;
  }
  if (childWin.parentWindow != parentWin) {
    if (childWin.parentWindow) {
      [childWin.parentWindow removeChildWindow:childWin];
    }
    [parentWin addChildWindow:childWin ordered:NSWindowAbove];
    didAttachOrReveal = YES;
  }
  if (!childWin.isVisible) {
    [childWin orderWindow:NSWindowAbove relativeTo:parentWin.windowNumber];
    didAttachOrReveal = YES;
  }
  if (didAttachOrReveal) {
    NSWindow* attachedSheet = parentWin.attachedSheet;
    for (NSWindow* sibling in parentWin.childWindows) {
      if (sibling == childWin) continue;
      if (sibling == attachedSheet) {
        [sibling orderWindow:NSWindowAbove relativeTo:childWin.windowNumber];
        continue;
      }
      NSString* clsName = NSStringFromClass([sibling class]);
      if ([clsName rangeOfString:@"Popover"].location != NSNotFound ||
          [clsName rangeOfString:@"Sheet"].location != NSNotFound) {
        [sibling orderWindow:NSWindowAbove relativeTo:childWin.windowNumber];
      }
    }
    // Re-notify parent window so its Hardware HUD Overlay Child Window stays topmost in WindowServer Z-order!
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"ArkoDidAttachChromeChildWindow"
                      object:parentWin];
  }
}

- (void)detachEmbeddedChromeWindow {
  self.onFirstVisibleShow = nil;
  self.onVisibilityChanged = nil;
  _hasLastAppliedScreenRect = NO;
  [self removeParentWindowObservers];
  [self removeAncestorFrameObservers];
  NSWindow* childWin = self.hostedChromeWindow;
  self.hostedChromeWindow = nil;
  if (childWin) {
    if (childWin.parentWindow) {
      [childWin.parentWindow removeChildWindow:childWin];
    }
    [childWin orderOut:nil];
  }
}

- (void)setFrameOrigin:(NSPoint)newOrigin {
  [super setFrameOrigin:newOrigin];
  [self syncEmbeddedChromeWindow];
}

- (void)setFrameSize:(NSSize)newSize {
  [super setFrameSize:newSize];
  [self syncEmbeddedChromeWindow];
}

- (void)layout {
  [super layout];
  [self syncEmbeddedChromeWindow];
}

@end

// ============================================================================
// 2. Pure `CEF_RUNTIME_STYLE_CHROME` Views Delegates (Visible & Offscreen Shadow)
// ============================================================================

namespace {

using namespace arko_cef_internal;

class ArkoDeferredNewTabPopupClient : public CefClient,
                                      public CefLifeSpanHandler,
                                      public CefRequestHandler,
                                      public CefDisplayHandler {
 public:
  ArkoDeferredNewTabPopupClient(std::string opener_tab_id, bool in_background)
      : opener_tab_id_(std::move(opener_tab_id)),
        in_background_(in_background) {}

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }

  void AttachHostWindow(CefRefPtr<CefWindow> window, NSWindow* ns_window) {
    host_window_ = window;
    ns_window_ = ns_window;
    if (pending_reveal_) {
      RevealStandaloneWindowIfNeeded();
    }
  }

  void ClearHostWindow() {
    host_window_ = nullptr;
    ns_window_ = nil;
  }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;
  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool user_gesture,
                      bool is_redirect) override;
  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override;

  static ArkoDeferredNewTabPopupClient* FindForBrowserId(int browser_id);

 private:
  void RevealStandaloneWindowIfNeeded();
  void CloseHiddenWindowAsync();

  std::string opener_tab_id_;
  bool in_background_ = false;
  int browser_id_ = -1;
  bool intercepted_ = false;
  bool revealed_ = false;
  bool pending_reveal_ = false;
  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefWindow> host_window_;
  __weak NSWindow* ns_window_ = nil;

  IMPLEMENT_REFCOUNTING(ArkoDeferredNewTabPopupClient);
};

std::unordered_map<int, ArkoDeferredNewTabPopupClient*> g_deferred_tab_popups;

ArkoDeferredNewTabPopupClient* ArkoDeferredNewTabPopupClient::FindForBrowserId(
    int browser_id) {
  auto it = g_deferred_tab_popups.find(browser_id);
  return it != g_deferred_tab_popups.end() ? it->second : nullptr;
}

class ArkoDeferredHiddenPopupWindowDelegate : public CefWindowDelegate {
 public:
  ArkoDeferredHiddenPopupWindowDelegate(
      CefRefPtr<CefBrowserView> browser_view,
      CefRefPtr<ArkoDeferredNewTabPopupClient> popup_client)
      : browser_view_(browser_view), popup_client_(popup_client) {}

  cef_runtime_style_t GetWindowRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_CHROME;
  }

  cef_show_state_t GetInitialShowState(CefRefPtr<CefWindow> /*window*/) override {
    return CEF_SHOW_STATE_HIDDEN;
  }

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window->AddChildView(browser_view_);
    id raw_handle = (__bridge id)window->GetWindowHandle();
    NSWindow* cef_nswin = nil;
    if ([raw_handle isKindOfClass:[NSWindow class]]) {
      cef_nswin = (NSWindow*)raw_handle;
    } else if ([raw_handle isKindOfClass:[NSView class]]) {
      cef_nswin = [(NSView*)raw_handle window];
    }
    if (cef_nswin) {
      cef_nswin.alphaValue = 0.0;
      cef_nswin.ignoresMouseEvents = YES;
      [cef_nswin setFrame:NSMakeRect(-16000, -16000, 960, 720) display:NO];
      [cef_nswin orderOut:nil];
    }
    if (popup_client_) {
      popup_client_->AttachHostWindow(window, cef_nswin);
    }
  }

  void OnWindowDestroyed(CefRefPtr<CefWindow> /*window*/) override {
    if (popup_client_) {
      popup_client_->ClearHostWindow();
      popup_client_ = nullptr;
    }
    browser_view_ = nullptr;
  }

  CefRect GetInitialBounds(CefRefPtr<CefWindow> /*window*/) override {
    return CefRect(-16000, -16000, 960, 720);
  }

  bool IsFrameless(CefRefPtr<CefWindow> /*window*/) override { return false; }
  bool WithStandardWindowButtons(CefRefPtr<CefWindow> /*window*/) override {
    return true;
  }
  bool CanClose(CefRefPtr<CefWindow> /*window*/) override { return true; }

 private:
  CefRefPtr<CefBrowserView> browser_view_;
  CefRefPtr<ArkoDeferredNewTabPopupClient> popup_client_;
  IMPLEMENT_REFCOUNTING(ArkoDeferredHiddenPopupWindowDelegate);
};

void ArkoDeferredNewTabPopupClient::OnAfterCreated(
    CefRefPtr<CefBrowser> browser) {
  CEF_REQUIRE_UI_THREAD();
  browser_ = browser;
  if (browser) {
    browser_id_ = browser->GetIdentifier();
    g_deferred_tab_popups[browser_id_] = this;
  }
}

void ArkoDeferredNewTabPopupClient::OnBeforeClose(
    CefRefPtr<CefBrowser> /*browser*/) {
  CEF_REQUIRE_UI_THREAD();
  if (browser_id_ >= 0) {
    g_deferred_tab_popups.erase(browser_id_);
    browser_id_ = -1;
  }
  browser_ = nullptr;
  host_window_ = nullptr;
  ns_window_ = nil;
}

void ArkoDeferredNewTabPopupClient::RevealStandaloneWindowIfNeeded() {
  if (revealed_ || intercepted_) return;
  if (!host_window_) {
    pending_reveal_ = true;
    return;
  }
  pending_reveal_ = false;
  revealed_ = true;
  NSWindow* win = ns_window_;
  if (win) {
    win.alphaValue = 1.0;
    win.ignoresMouseEvents = NO;
  }
  host_window_->CenterWindow(CefSize(960, 720));
  host_window_->Show();
}

void ArkoDeferredNewTabPopupClient::CloseHiddenWindowAsync() {
  CefRefPtr<CefWindow> win = host_window_;
  CefRefPtr<CefBrowser> br = browser_;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (win) {
      win->Close();
    } else if (br && br->GetHost()) {
      br->GetHost()->CloseBrowser(true);
    }
  });
}

bool ArkoDeferredNewTabPopupClient::OnBeforeBrowse(
    CefRefPtr<CefBrowser> /*browser*/,
    CefRefPtr<CefFrame> frame,
    CefRefPtr<CefRequest> request,
    bool /*user_gesture*/,
    bool /*is_redirect*/) {
  CEF_REQUIRE_UI_THREAD();
  if (!frame || !frame->IsMain() || !request || intercepted_ || revealed_) {
    return false;
  }
  const std::string nav_url = request->GetURL().ToString();
  if (nav_url.empty() || nav_url == "about:blank") {
    return false;
  }
  const bool is_http =
      nav_url.rfind("http://", 0) == 0 || nav_url.rfind("https://", 0) == 0;
  if (!is_http) {
    RevealStandaloneWindowIfNeeded();
    return false;
  }
  const std::string method = request->GetMethod().ToString();
  if (method.empty() || method == "GET") {
    intercepted_ = true;
    const std::string tid = opener_tab_id_;
    const bool in_bg = in_background_;
    if (!tid.empty() && g_callbacks.on_open_new_tab) {
      dispatch_async(dispatch_get_main_queue(), ^{
        if (g_callbacks.on_open_new_tab) {
          g_callbacks.on_open_new_tab(g_callbacks.context, tid.c_str(),
                                      nav_url.c_str(), in_bg);
        }
      });
    }
    CloseHiddenWindowAsync();
    return true;
  }

  // Preserve POST form target="_blank" submissions in a real window so body payload isn't dropped
  RevealStandaloneWindowIfNeeded();
  return false;
}

void ArkoDeferredNewTabPopupClient::OnTitleChange(
    CefRefPtr<CefBrowser> browser,
    const CefString& title) {
  CEF_REQUIRE_UI_THREAD();
  if (intercepted_ || revealed_) return;
  const std::string t = title.ToString();
  if (t.empty() || t == "about:blank") return;
  // A script populated `about:blank` directly via `document.write(...)` (e.g. print preview)
  if (browser && browser->GetMainFrame()) {
    const std::string cur_url = browser->GetMainFrame()->GetURL().ToString();
    if (cur_url.empty() || cur_url == "about:blank") {
      RevealStandaloneWindowIfNeeded();
    }
  }
}

class ArkoChromeBrowserViewDelegate : public CefBrowserViewDelegate {
 public:
  explicit ArkoChromeBrowserViewDelegate(bool show_toolbar)
      : show_toolbar_(show_toolbar) {}

  cef_runtime_style_t GetBrowserRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_CHROME;
  }

  ChromeToolbarType GetChromeToolbarType(
      CefRefPtr<CefBrowserView> /*browser_view*/) override {
    return show_toolbar_ ? CEF_CTT_NORMAL : CEF_CTT_NONE;
  }

  bool OnPopupBrowserViewCreated(
      CefRefPtr<CefBrowserView> /*browser_view*/,
      CefRefPtr<CefBrowserView> popup_browser_view,
      bool is_devtools) override {
    if (!is_devtools && popup_browser_view) {
      if (auto popup_browser = popup_browser_view->GetBrowser()) {
        if (auto* deferred = ArkoDeferredNewTabPopupClient::FindForBrowserId(
                popup_browser->GetIdentifier())) {
          CefRefPtr<ArkoDeferredHiddenPopupWindowDelegate> win_delegate =
              new ArkoDeferredHiddenPopupWindowDelegate(popup_browser_view,
                                                        deferred);
          CefWindow::CreateTopLevelWindow(win_delegate);
          return true;
        }
      }
    }
    return false;
  }

 private:
  bool show_toolbar_ = false;
  IMPLEMENT_REFCOUNTING(ArkoChromeBrowserViewDelegate);
};

class ArkoExplicitStandaloneClient : public CefClient {
 public:
  ArkoExplicitStandaloneClient() = default;

 private:
  IMPLEMENT_REFCOUNTING(ArkoExplicitStandaloneClient);
};

class ArkoStandaloneChromeWindowDelegate : public CefWindowDelegate {
 public:
  ArkoStandaloneChromeWindowDelegate(CefRefPtr<CefBrowserView> browser_view,
                                     const std::string& title,
                                     int32_t width,
                                     int32_t height)
      : browser_view_(browser_view),
        title_(title),
        width_(std::max(320, width)),
        height_(std::max(280, height)) {}

  cef_runtime_style_t GetWindowRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_CHROME;
  }

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window->AddChildView(browser_view_);
    if (!title_.empty()) {
      window->SetTitle(title_);
    }
    window->CenterWindow(CefSize(width_, height_));
    window->Show();
    browser_view_->RequestFocus();
  }

  void OnWindowDestroyed(CefRefPtr<CefWindow> /*window*/) override {
    browser_view_ = nullptr;
  }

  CefRect GetInitialBounds(CefRefPtr<CefWindow> /*window*/) override {
    return CefRect(0, 0, width_, height_);
  }

  bool IsFrameless(CefRefPtr<CefWindow> /*window*/) override { return false; }
  bool WithStandardWindowButtons(CefRefPtr<CefWindow> /*window*/) override { return true; }
  bool CanClose(CefRefPtr<CefWindow> /*window*/) override { return true; }
  cef_state_t AcceptsFirstMouse(CefRefPtr<CefWindow> /*window*/) override { return STATE_ENABLED; }

 private:
  CefRefPtr<CefBrowserView> browser_view_;
  std::string title_;
  int32_t width_;
  int32_t height_;
  IMPLEMENT_REFCOUNTING(ArkoStandaloneChromeWindowDelegate);
};

class ArkoEmbeddedChromeWindowDelegate : public CefWindowDelegate {
 public:
  ArkoEmbeddedChromeWindowDelegate(CefRefPtr<CefBrowserView> browser_view,
                                   ArkoCefContainerView* container_view,
                                   bool is_shadow_agent)
      : browser_view_(browser_view),
        container_view_(container_view),
        is_shadow_agent_(is_shadow_agent) {}

  void DetachContainer() { container_view_ = nil; }

  cef_runtime_style_t GetWindowRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_CHROME;
  }

  cef_show_state_t GetInitialShowState(CefRefPtr<CefWindow> /*window*/) override {
    if (is_shadow_agent_) {
      return CEF_SHOW_STATE_HIDDEN;
    }
    ArkoCefContainerView* container = container_view_;
    const bool ready_on_screen = container != nil &&
                                 container.window != nil &&
                                 container.window.isVisible &&
                                 !container.isHiddenOrHasHiddenAncestor;
    return ready_on_screen ? CEF_SHOW_STATE_NORMAL : CEF_SHOW_STATE_HIDDEN;
  }

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window->AddChildView(browser_view_);

    ArkoCefContainerView* container = container_view_;
    const bool ready_on_screen = !is_shadow_agent_ &&
                                 container != nil &&
                                 container.window != nil &&
                                 container.window.isVisible &&
                                 !container.isHiddenOrHasHiddenAncestor;
    if (ready_on_screen) {
      window->Show();
    }

    id raw_handle = (__bridge id)window->GetWindowHandle();
    NSWindow* cef_nswin = nil;
    if ([raw_handle isKindOfClass:[NSWindow class]]) {
      cef_nswin = (NSWindow*)raw_handle;
    } else if ([raw_handle isKindOfClass:[NSView class]]) {
      cef_nswin = [(NSView*)raw_handle window];
    }

    if (cef_nswin) {
      cef_nswin.hasShadow = NO;
      cef_nswin.movable = NO;
      cef_nswin.opaque = NO;
      cef_nswin.backgroundColor = [NSColor clearColor];
      cef_nswin.collectionBehavior |=
          (NSWindowCollectionBehaviorIgnoresCycle |
           NSWindowCollectionBehaviorTransient |
           NSWindowCollectionBehaviorFullScreenAuxiliary);

      if (cef_nswin.contentView) {
        cef_nswin.contentView.wantsLayer = YES;
        cef_nswin.contentView.layer.cornerRadius = 10.0;
        if (@available(macOS 11.0, *)) {
          cef_nswin.contentView.layer.cornerCurve = kCACornerCurveContinuous;
        }
        cef_nswin.contentView.layer.masksToBounds = YES;
      }

      if (is_shadow_agent_) {
        // Offscreen Background Shadow Agent: zero visual footprint, zero mouse/focus capture!
        cef_nswin.alphaValue = 0.0;
        cef_nswin.ignoresMouseEvents = YES;
        [cef_nswin setFrame:NSMakeRect(-16000, -16000, 1280, 840) display:NO];
        [cef_nswin orderOut:nil];
        return;
      }
    }

    if (container && cef_nswin) {
      if (!ready_on_screen) {
        CefRefPtr<CefWindow> deferred_win = window;
        container.onFirstVisibleShow = ^{
          if (deferred_win) {
            deferred_win->Show();
          }
        };
      }
      container.hostedChromeWindow = cef_nswin;
      [container syncEmbeddedChromeWindow];
    }
  }

  void OnWindowDestroyed(CefRefPtr<CefWindow> /*window*/) override {
    ArkoCefContainerView* container = container_view_;
    if (container) {
      container.onFirstVisibleShow = nil;
      container.hostedChromeWindow = nil;
    }
    browser_view_ = nullptr;
  }

  CefRect GetInitialBounds(CefRefPtr<CefWindow> /*window*/) override {
    if (is_shadow_agent_) {
      return CefRect(-16000, -16000, 1280, 840);
    }
    ArkoCefContainerView* container = container_view_;
    if (container && container.bounds.size.width > 16 &&
        container.bounds.size.height > 16) {
      return CefRect(0, 0, static_cast<int>(container.bounds.size.width),
                     static_cast<int>(container.bounds.size.height));
    }
    return CefRect(0, 0, 1200, 800);
  }

  bool IsFrameless(CefRefPtr<CefWindow> /*window*/) override { return true; }
  bool WithStandardWindowButtons(CefRefPtr<CefWindow> /*window*/) override { return false; }
  bool CanResize(CefRefPtr<CefWindow> /*window*/) override { return false; }
  bool CanClose(CefRefPtr<CefWindow> /*window*/) override { return true; }
  cef_state_t AcceptsFirstMouse(CefRefPtr<CefWindow> /*window*/) override {
    return is_shadow_agent_ ? STATE_DISABLED : STATE_ENABLED;
  }

 private:
  CefRefPtr<CefBrowserView> browser_view_;
  __weak ArkoCefContainerView* container_view_ = nil;
  bool is_shadow_agent_ = false;
  IMPLEMENT_REFCOUNTING(ArkoEmbeddedChromeWindowDelegate);
};

// ============================================================================
// 3. Per-Surface Client, Isolated World CDP, Network Ring-Buffer & Input Engine
// ============================================================================

struct MappedAxBackendNode {
  std::string session_id;
  int32_t backend_node_id = 0;
  bool is_sensitive = false;
};

struct MultiFrameAxHarvestJob {
  int64_t request_id = 0;
  int pending_cdp_calls = 0;
  NSMutableArray<NSDictionary*>* __strong merged_nodes = nil;
};

struct TrackedNetworkJsonCandidate {
  std::string url;
  std::string method = "GET";
  int32_t status = 200;
  std::string mime_type;
};

enum class PendingCdpActionStage {
  kScrollWheel,
  kScrollIntoView,
  kResolveNode,
  kGetBoxModel,
  kFinalDispatch
};

struct PendingCdpAction {
  int64_t request_id = 0;
  std::string session_id;
  std::string action;
  int32_t backend_node_id = 0;
  std::string value_utf8;
  bool press_enter = false;
  PendingCdpActionStage stage = PendingCdpActionStage::kScrollIntoView;
};

class ArkoSurfaceClient;

class ArkoDevToolsObserver : public CefDevToolsMessageObserver {
 public:
  explicit ArkoDevToolsObserver(ArkoSurfaceClient* owner) : owner_(owner) {}
  void DetachOwner() { owner_ = nullptr; }

  bool OnDevToolsMessage(CefRefPtr<CefBrowser> browser,
                         const void* message,
                         size_t message_size) override;

 private:
  ArkoSurfaceClient* owner_ = nullptr;
  IMPLEMENT_REFCOUNTING(ArkoDevToolsObserver);
};

class ArkoSurfaceClient : public CefClient,
                          public CefLifeSpanHandler,
                          public CefDisplayHandler,
                          public CefLoadHandler,
                          public CefRequestHandler,
                          public CefPermissionHandler,
                          public CefDownloadHandler,
                          public CefFindHandler,
                          public CefCommandHandler,
                          public CefKeyboardHandler {
 public:
  explicit ArkoSurfaceClient(ArkoCefSurfaceOpaque* owner);
  ~ArkoSurfaceClient() override;

  void DetachOwner();
  void SetLoadingCounted(bool is_loading);
  void CancelPendingAsyncCdpJobs(const char* reason);
  CefRefPtr<CefBrowser> browser() const { return browser_; }
  ArkoNetworkApiRingRef net_api_ring() const { return net_api_ring_; }

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefPermissionHandler> GetPermissionHandler() override { return this; }
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefFindHandler> GetFindHandler() override { return this; }
  CefRefPtr<CefCommandHandler> GetCommandHandler() override { return this; }
  CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeDevToolsPopup(CefRefPtr<CefBrowser> /*browser*/,
                             CefWindowInfo& /*windowInfo*/,
                             CefRefPtr<CefClient>& client,
                             CefBrowserSettings& /*settings*/,
                             CefRefPtr<CefDictionaryValue>& /*extra_info*/,
                             bool* use_default_window) override {
    client = new ArkoExplicitStandaloneClient();
    if (use_default_window) {
      *use_default_window = true;
    }
  }
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     int popup_id,
                     const CefString& target_url,
                     const CefString& target_frame_name,
                     CefLifeSpanHandler::WindowOpenDisposition target_disposition,
                     bool user_gesture,
                     const CefPopupFeatures& popupFeatures,
                     CefWindowInfo& windowInfo,
                     CefRefPtr<CefClient>& client,
                     CefBrowserSettings& settings,
                     CefRefPtr<CefDictionaryValue>& extra_info,
                     bool* no_javascript_access) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;

  void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString& title) override;
  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override;
  void OnLoadingProgressChange(CefRefPtr<CefBrowser> browser, double progress) override;
  void OnFaviconURLChange(CefRefPtr<CefBrowser> browser,
                          const std::vector<CefString>& icon_urls) override;
  void OnFullscreenModeChange(CefRefPtr<CefBrowser> browser, bool fullscreen) override;

  bool OnRequestMediaAccessPermission(
      CefRefPtr<CefBrowser> browser,
      CefRefPtr<CefFrame> frame,
      const CefString& requesting_origin,
      uint32_t requested_permissions,
      CefRefPtr<CefMediaAccessCallback> callback) override;
  bool OnShowPermissionPrompt(
      CefRefPtr<CefBrowser> browser,
      uint64_t prompt_id,
      const CefString& requesting_origin,
      uint32_t requested_permissions,
      CefRefPtr<CefPermissionPromptCallback> callback) override;

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool isLoading,
                            bool canGoBack,
                            bool canGoForward) override;
  void OnLoadEnd(CefRefPtr<CefBrowser> browser,
                 CefRefPtr<CefFrame> frame,
                 int httpStatusCode) override;

  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        const CefString& target_url,
                        CefRequestHandler::WindowOpenDisposition target_disposition,
                        bool user_gesture) override;

  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
      CefRefPtr<CefBrowser> browser,
      CefRefPtr<CefFrame> /*frame*/,
      CefRefPtr<CefRequest> request,
      bool is_navigation,
      bool is_download,
      const CefString& request_initiator,
      bool& /*disable_default_handling*/) override {
    if (is_navigation || is_download || !request || !IsAdblockEnabledFast()) {
      return nullptr;
    }
    const std::string req_url = request->GetURL().ToString();
    if (req_url.empty()) {
      return nullptr;
    }
    // Prefer `request_initiator` directly on the IO thread to avoid crossing
    // `browser->GetMainFrame()` internal frame locks on every subresource request.
    std::string page_url = request_initiator.ToString();
    if (page_url.empty() && browser) {
      if (auto main_frame = browser->GetMainFrame()) {
        page_url = main_frame->GetURL().ToString();
      }
    }
    if (ShouldBlockThirdPartyTrackerURL(req_url, page_url)) {
      return SharedCancelResourceRequestHandler();
    }
    return nullptr;
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> /*browser*/,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> /*request*/,
                      bool /*user_gesture*/,
                      bool /*is_redirect*/) override {
    if (frame && frame->IsMain()) {
      if (net_api_ring_) {
        arko_net_ring_clear(net_api_ring_);
      }
      inflight_net_requests_.clear();
      pending_net_body_calls_.clear();
    }
    return false;
  }

  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> /*browser*/,
                                 TerminationStatus /*status*/,
                                 int /*error_code*/,
                                 const CefString& /*error_string*/) override {
    SetLoadingCounted(false);
    CancelPendingAsyncCdpJobs("renderer_terminated");
  }

  bool OnBeforeDownload(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefDownloadItem> download_item,
                        const CefString& suggested_name,
                        CefRefPtr<CefBeforeDownloadCallback> callback) override;
  void OnDownloadUpdated(CefRefPtr<CefBrowser> browser,
                         CefRefPtr<CefDownloadItem> download_item,
                         CefRefPtr<CefDownloadItemCallback> callback) override;

  void OnFindResult(CefRefPtr<CefBrowser> browser,
                    int identifier,
                    int count,
                    const CefRect& selectionRect,
                    int activeMatchOrdinal,
                    bool finalUpdate) override;

  bool OnChromeCommand(CefRefPtr<CefBrowser> browser,
                       int command_id,
                       cef_window_open_disposition_t disposition) override;

  bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser,
                     const CefKeyEvent& event,
                     CefEventHandle os_event,
                     bool* is_keyboard_shortcut) override;

  void InjectBootstrapIntoIsolatedWorld();
  void EvaluateJsViaCdpAsync(int64_t request_id,
                             const std::string& js_code,
                             bool fire_and_forget,
                             bool isolated_world);
  void RefreshIsolatedBootstrapRegistration();

  void CaptureAxSnapshotAsync(int64_t request_id);
  void CaptureScreenshotAsync(int64_t request_id);
  void ExecuteAxActionAsync(int64_t request_id,
                            const std::string& action,
                            int32_t ref_id,
                            const std::string& value_utf8,
                            bool press_enter);
  void EnsureNetworkCaptureEnabledIfPossible();
  bool HandleRawDevToolsMessage(CefRefPtr<CefBrowser> browser,
                                const void* message,
                                size_t message_size);

 private:
  struct PendingJsEvalJob {
    int64_t request_id = 0;
    std::string wrapped_expression;
    bool fire_and_forget = false;
    bool awaiting_isolated_world = false;
  };

  bool EnsureIsolatedBridgeAttached(CefRefPtr<CefBrowserHost> host);
  bool EnsureAgentSemanticsAttached(CefRefPtr<CefBrowserHost> host);
  bool EnsureNetworkCaptureAttached(CefRefPtr<CefBrowserHost> host);
  int SendCdpCommand(CefRefPtr<CefBrowserHost> host,
                     const std::string& session_id,
                     const std::string& method,
                     NSDictionary* params);
  void FinalizeAxHarvestJobIfReady(int64_t job_id);
  void EmitSnapshotFromResidentAxCache(int64_t request_id);

  ArkoCefSurfaceOpaque* owner_ = nullptr;
  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<ArkoDevToolsObserver> devtools_observer_;
  CefRefPtr<CefRegistration> devtools_registration_;
  ArkoAxTreeCacheRef ax_cache_ = nullptr;
  ArkoNetworkApiRingRef net_api_ring_ = nullptr;
  bool isolated_bridge_enabled_ = false;
  bool ax_semantics_enabled_ = false;
  bool network_capture_enabled_ = false;
  bool counted_as_loading_ = false;
  int next_raw_cdp_id_ = 1;
  int isolated_context_id_ = 0;
  std::string main_frame_cdp_id_;
  std::string registered_bootstrap_script_id_;

  std::unordered_set<std::string> attached_oopif_sessions_;
  std::unordered_map<int64_t, MultiFrameAxHarvestJob> ax_harvest_jobs_;
  std::unordered_map<int, std::pair<int64_t, std::string>> pending_ax_tree_calls_;
  std::unordered_map<int, PendingCdpAction> pending_cdp_actions_;
  std::unordered_map<int, PendingJsEvalJob> pending_js_eval_calls_;
  std::unordered_map<int, int64_t> pending_screenshot_calls_;
  std::unordered_map<std::string, TrackedNetworkJsonCandidate> inflight_net_requests_;
  std::unordered_map<int, TrackedNetworkJsonCandidate> pending_net_body_calls_;
  std::unordered_map<int32_t, MappedAxBackendNode> ax_node_map_;
  std::unordered_map<uint32_t, std::string> download_paths_;

  IMPLEMENT_REFCOUNTING(ArkoSurfaceClient);
};

bool ArkoDevToolsObserver::OnDevToolsMessage(CefRefPtr<CefBrowser> browser,
                                             const void* message,
                                             size_t message_size) {
  if (owner_) {
    return owner_->HandleRawDevToolsMessage(browser, message, message_size);
  }
  return false;
}

}  // namespace

struct ArkoCefSurfaceOpaque {
  std::string tab_id;
  std::string partition_id;
  std::string initial_start_url;
  std::string pending_url;
  std::string bootstrap_script;
  bool is_dark = true;
  bool is_shadow_agent = false;
  bool pending_focus = false;
  bool currently_visible = true;
  uint64_t visibility_generation = 0;
  double zoom_factor = 1.0;
  bool audio_muted = false;
  ArkoCefContainerView* __strong container_view = nil;
  CefRefPtr<ArkoSurfaceClient> client;
  CefRefPtr<CefBrowserView> chrome_browser_view;
  CefRefPtr<CefWindow> chrome_window;
  CefRefPtr<ArkoEmbeddedChromeWindowDelegate> chrome_window_delegate;
};

namespace {

std::vector<ArkoCefSurfaceOpaque*> g_live_surfaces;
// Keeps up to 3 most-recently-used background foreground tabs Viz-warm in VRAM for 18s
// so clicking back and forth across active tabs presents Frame 0 at 0ms with zero blank flash!
constexpr size_t kMaxMruWarmHiddenCefSurfaces = 3;
constexpr int64_t kMruHiddenGraceNanoseconds = 18LL * NSEC_PER_SEC;
std::vector<ArkoCefSurfaceOpaque*> g_mru_warm_hidden_surfaces;

void RemoveFromMruWarmHiddenRing(ArkoCefSurfaceOpaque* surf) {
  auto it = std::find(g_mru_warm_hidden_surfaces.begin(),
                      g_mru_warm_hidden_surfaces.end(), surf);
  if (it != g_mru_warm_hidden_surfaces.end()) {
    g_mru_warm_hidden_surfaces.erase(it);
  }
}

void ApplyDeferredWasHiddenNow(ArkoCefSurfaceOpaque* surf) {
  if (!surf || surf->currently_visible) return;
  RemoveFromMruWarmHiddenRing(surf);
  if (surf->client) {
    if (auto browser = surf->client->browser()) {
      if (auto host = browser->GetHost()) {
        host->WasHidden(true);
      }
    }
  }
}

void HandleMruSurfaceVisibilityChange(ArkoCefSurfaceOpaque* surf, bool visible) {
  if (!surf) return;
  surf->currently_visible = visible;
  const uint64_t gen = ++surf->visibility_generation;

  if (visible) {
    RemoveFromMruWarmHiddenRing(surf);
    if (surf->client) {
      if (auto browser = surf->client->browser()) {
        if (auto host = browser->GetHost()) {
          host->WasHidden(false);
        }
      }
    }
    return;
  }

  if (surf->is_shadow_agent) {
    ApplyDeferredWasHiddenNow(surf);
    return;
  }

  RemoveFromMruWarmHiddenRing(surf);
  g_mru_warm_hidden_surfaces.push_back(surf);
  while (g_mru_warm_hidden_surfaces.size() > kMaxMruWarmHiddenCefSurfaces) {
    ArkoCefSurfaceOpaque* evicted = g_mru_warm_hidden_surfaces.front();
    g_mru_warm_hidden_surfaces.erase(g_mru_warm_hidden_surfaces.begin());
    if (evicted && evicted != surf) {
      evicted->visibility_generation++;
      ApplyDeferredWasHiddenNow(evicted);
    }
  }

  dispatch_after(
      dispatch_time(DISPATCH_TIME_NOW, kMruHiddenGraceNanoseconds),
      dispatch_get_main_queue(), ^{
        auto live_it =
            std::find(g_live_surfaces.begin(), g_live_surfaces.end(), surf);
        if (live_it == g_live_surfaces.end()) return;
        if (!surf->currently_visible && surf->visibility_generation == gen) {
          ApplyDeferredWasHiddenNow(surf);
        }
      });
}

void EmitAxSnapshotCallback(int64_t request_id, bool ok, const std::string& json) {
  if (!g_callbacks.on_ax_snapshot_result) return;
  const std::string json_copy = json;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_ax_snapshot_result) {
      g_callbacks.on_ax_snapshot_result(g_callbacks.context, request_id, ok,
                                        json_copy.c_str());
    }
  });
}

void EmitAxActionCallback(int64_t request_id, bool ok, const std::string& detail) {
  if (!g_callbacks.on_ax_action_result) return;
  const std::string detail_copy = detail;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_ax_action_result) {
      g_callbacks.on_ax_action_result(g_callbacks.context, request_id, ok,
                                      detail_copy.c_str());
    }
  });
}

bool LooksLikeJsonMime(NSString* mime) {
  if (!mime || mime.length == 0) return false;
  NSString* lower = [mime lowercaseString];
  return [lower rangeOfString:@"application/json"].location != NSNotFound ||
         [lower rangeOfString:@"+json"].location != NSNotFound ||
         [lower rangeOfString:@"graphql"].location != NSNotFound;
}

ArkoSurfaceClient::ArkoSurfaceClient(ArkoCefSurfaceOpaque* owner)
    : owner_(owner),
      ax_cache_(arko_ax_cache_create()),
      net_api_ring_(arko_net_ring_create(12)) {}

ArkoSurfaceClient::~ArkoSurfaceClient() {
  SetLoadingCounted(false);
  DetachOwner();
  if (ax_cache_) {
    arko_ax_cache_destroy(ax_cache_);
    ax_cache_ = nullptr;
  }
  if (net_api_ring_) {
    arko_net_ring_destroy(net_api_ring_);
    net_api_ring_ = nullptr;
  }
}

void ArkoSurfaceClient::SetLoadingCounted(bool is_loading) {
  if (counted_as_loading_ == is_loading) return;
  counted_as_loading_ = is_loading;
  if (is_loading) {
    g_loading_surface_count.fetch_add(1, std::memory_order_relaxed);
    ScheduleMessagePumpWorkOnMainRunLoop(8);
  } else {
    const int prev =
        g_loading_surface_count.fetch_sub(1, std::memory_order_relaxed);
    if (prev <= 1) {
      g_loading_surface_count.store(0, std::memory_order_relaxed);
    }
  }
}

void ArkoSurfaceClient::CancelPendingAsyncCdpJobs(const char* reason) {
  const std::string err_msg = (reason && *reason != '\0') ? reason : "canceled";
  for (const auto& kv : ax_harvest_jobs_) {
    EmitAxSnapshotCallback(kv.first, false, "{}");
  }
  ax_harvest_jobs_.clear();
  pending_ax_tree_calls_.clear();

  for (const auto& kv : pending_cdp_actions_) {
    EmitAxActionCallback(kv.second.request_id, false, err_msg);
  }
  pending_cdp_actions_.clear();

  if (g_callbacks.on_js_eval_result) {
    for (const auto& kv : pending_js_eval_calls_) {
      if (!kv.second.fire_and_forget && kv.second.request_id > 0) {
        const int64_t rid = kv.second.request_id;
        dispatch_async(dispatch_get_main_queue(), ^{
          if (g_callbacks.on_js_eval_result) {
            g_callbacks.on_js_eval_result(g_callbacks.context, rid, false,
                                          err_msg.c_str());
          }
        });
      }
    }
  }
  pending_js_eval_calls_.clear();

  if (g_callbacks.on_screenshot_result) {
    for (const auto& kv : pending_screenshot_calls_) {
      const int64_t rid = kv.second;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (g_callbacks.on_screenshot_result) {
          g_callbacks.on_screenshot_result(g_callbacks.context, rid, false, "");
        }
      });
    }
  }
  pending_screenshot_calls_.clear();
  inflight_net_requests_.clear();
  pending_net_body_calls_.clear();
}

void ArkoSurfaceClient::DetachOwner() {
  SetLoadingCounted(false);
  owner_ = nullptr;
  if (devtools_observer_) {
    devtools_observer_->DetachOwner();
    devtools_observer_ = nullptr;
  }
  devtools_registration_ = nullptr;
}

int ArkoSurfaceClient::SendCdpCommand(CefRefPtr<CefBrowserHost> host,
                                      const std::string& session_id,
                                      const std::string& method,
                                      NSDictionary* params) {
  if (!host || method.empty()) return 0;
  @autoreleasepool {
    const int msg_id = next_raw_cdp_id_++;
    NSMutableDictionary* envelope = [NSMutableDictionary dictionaryWithCapacity:4];
    envelope[@"id"] = @(msg_id);
    envelope[@"method"] = [NSString stringWithUTF8String:method.c_str()];
    if (params) {
      envelope[@"params"] = params;
    }
    if (!session_id.empty()) {
      envelope[@"sessionId"] = [NSString stringWithUTF8String:session_id.c_str()];
    }
    NSData* json_data =
        [NSJSONSerialization dataWithJSONObject:envelope options:0 error:nil];
    if (!json_data || json_data.length == 0) {
      return 0;
    }
    if (!host->SendDevToolsMessage(json_data.bytes, json_data.length)) {
      return 0;
    }
    return msg_id;
  }
}

void ArkoSurfaceClient::RefreshIsolatedBootstrapRegistration() {
  if (!browser_ || !owner_) return;
  auto host = browser_->GetHost();
  if (!host || !isolated_bridge_enabled_) return;

  if (!registered_bootstrap_script_id_.empty()) {
    NSString* prevId =
        [NSString stringWithUTF8String:registered_bootstrap_script_id_.c_str()];
    if (prevId && prevId.length > 0) {
      SendCdpCommand(host, "", "Page.removeScriptToEvaluateOnNewDocument",
                     @{@"identifier" : prevId});
    }
    registered_bootstrap_script_id_.clear();
  }

  if (!owner_->bootstrap_script.empty()) {
    NSString* srcNs =
        [NSString stringWithUTF8String:owner_->bootstrap_script.c_str()];
    if (srcNs && srcNs.length > 0) {
      const int reg_id = SendCdpCommand(
          host, "", "Page.addScriptToEvaluateOnNewDocument", @{
            @"source" : srcNs,
            @"worldName" : @"arko_isolated",
            @"runImmediately" : @YES
          });
      if (reg_id > 0) {
        pending_js_eval_calls_[reg_id] =
            PendingJsEvalJob{-1, "__REGISTER_BOOTSTRAP__", true, false};
      }
    }
  }
}

bool ArkoSurfaceClient::EnsureIsolatedBridgeAttached(CefRefPtr<CefBrowserHost> host) {
  if (!host) return false;
  if (!devtools_registration_) {
    devtools_observer_ = new ArkoDevToolsObserver(this);
    devtools_registration_ = host->AddDevToolsMessageObserver(devtools_observer_);
  }
  if (!isolated_bridge_enabled_) {
    // Keep foreground browsing 100% native-speed: enable ONLY lightweight main-target
    // `Page` + `Runtime` for `arko_isolated` script injection & bridge binding.
    // Heavy `Accessibility`, `Target.setAutoAttach`, and `Network` domains stay OFF until needed!
    SendCdpCommand(host, "", "Page.enable", nil);
    SendCdpCommand(host, "", "Runtime.enable", nil);
    // Eliminate V8's default 200-frame async Promise stack trace capture & custom formatter overhead while `Runtime` is enabled!
    SendCdpCommand(host, "", "Runtime.setMaxCallStackSizeToCapture",
                   @{@"size" : @0});
    SendCdpCommand(host, "", "Runtime.setCustomObjectFormatterEnabled",
                   @{@"enabled" : @NO});
    SendCdpCommand(host, "", "Runtime.addBinding", @{
      @"name" : @"__arkoIsolatedHostBridge",
      @"executionContextName" : @"arko_isolated"
    });
    isolated_bridge_enabled_ = true;
    RefreshIsolatedBootstrapRegistration();
    if (owner_ && owner_->is_shadow_agent) {
      EnsureNetworkCaptureAttached(host);
    }
  }
  return devtools_registration_ != nullptr;
}

bool ArkoSurfaceClient::EnsureAgentSemanticsAttached(CefRefPtr<CefBrowserHost> host) {
  if (!EnsureIsolatedBridgeAttached(host)) return false;
  if (!ax_semantics_enabled_) {
    host->SetAccessibilityState(STATE_ENABLED);
    SendCdpCommand(host, "", "Accessibility.enable", nil);
    SendCdpCommand(host, "", "Target.setAutoAttach", @{
      @"autoAttach" : @YES,
      @"waitForDebuggerOnStart" : @NO,
      @"flatten" : @YES
    });
    ax_semantics_enabled_ = true;
  }
  return true;
}

bool ArkoSurfaceClient::EnsureNetworkCaptureAttached(CefRefPtr<CefBrowserHost> host) {
  if (!EnsureIsolatedBridgeAttached(host)) return false;
  if (!network_capture_enabled_) {
    SendCdpCommand(host, "", "Network.enable", @{
      @"maxResourceBufferSize" : @(524288),
      @"maxTotalBufferSize" : @(2097152)
    });
    network_capture_enabled_ = true;
  }
  return true;
}

void ArkoSurfaceClient::EnsureNetworkCaptureEnabledIfPossible() {
  if (!browser_) return;
  if (auto host = browser_->GetHost()) {
    EnsureNetworkCaptureAttached(host);
  }
}

void ArkoSurfaceClient::EvaluateJsViaCdpAsync(int64_t request_id,
                                              const std::string& js_code,
                                              bool fire_and_forget,
                                              bool isolated_world) {
  CEF_REQUIRE_UI_THREAD();
  auto host = browser_ ? browser_->GetHost() : nullptr;
  if (!EnsureIsolatedBridgeAttached(host)) {
    if (!fire_and_forget && g_callbacks.on_js_eval_result) {
      g_callbacks.on_js_eval_result(g_callbacks.context, request_id, false,
                                    "DevTools not attached");
    }
    return;
  }

  std::string trimmed(js_code);
  while (!trimmed.empty() &&
         std::isspace(static_cast<unsigned char>(trimmed.front()))) {
    trimmed.erase(trimmed.begin());
  }
  while (!trimmed.empty() &&
         std::isspace(static_cast<unsigned char>(trimmed.back()))) {
    trimmed.pop_back();
  }
  while (!trimmed.empty() && trimmed.back() == ';') {
    trimmed.pop_back();
  }

  const bool is_stmt_block =
      trimmed.rfind("return ", 0) == 0 ||
      trimmed.rfind("const ", 0) == 0 ||
      trimmed.rfind("let ", 0) == 0 ||
      trimmed.rfind("var ", 0) == 0;

  std::ostringstream expr;
  if (fire_and_forget) {
    expr << "(async () => { try { " << js_code << " } catch (_) {} })()";
  } else {
    expr << "(async () => {\n";
    if (is_stmt_block) {
      expr << "  const __v = await (async () => {\n" << js_code << "\n  })();\n";
    } else {
      expr << "  const __v = await (\n"
           << (trimmed.empty() ? "undefined" : trimmed) << "\n  );\n";
    }
    expr << "  return (__v === undefined || __v === null) ? \"\" : "
            "(typeof __v === \"string\" ? __v : JSON.stringify(__v));\n"
         << "})()";
  }

  const std::string wrapped = expr.str();

  if (isolated_world) {
    if (isolated_context_id_ > 0) {
      NSString* exprNs = [NSString stringWithUTF8String:wrapped.c_str()] ?: @"";
      const int msg_id = SendCdpCommand(host, "", "Runtime.evaluate", @{
        @"expression" : exprNs,
        @"contextId" : @(isolated_context_id_),
        @"awaitPromise" : @YES,
        @"returnByValue" : @YES
      });
      if (msg_id > 0) {
        pending_js_eval_calls_[msg_id] =
            PendingJsEvalJob{request_id, wrapped, fire_and_forget, false};
        return;
      }
    } else if (!main_frame_cdp_id_.empty()) {
      NSString* fidNs =
          [NSString stringWithUTF8String:main_frame_cdp_id_.c_str()] ?: @"";
      const int cw_id = SendCdpCommand(host, "", "Page.createIsolatedWorld", @{
        @"frameId" : fidNs,
        @"worldName" : @"arko_isolated",
        @"grantUniveralAccess" : @YES
      });
      if (cw_id > 0) {
        pending_js_eval_calls_[cw_id] =
            PendingJsEvalJob{request_id, wrapped, fire_and_forget, true};
        return;
      }
    }
  }

  NSString* exprNs = [NSString stringWithUTF8String:wrapped.c_str()] ?: @"";
  const int msg_id = SendCdpCommand(host, "", "Runtime.evaluate", @{
    @"expression" : exprNs,
    @"awaitPromise" : @YES,
    @"returnByValue" : @YES
  });
  if (msg_id > 0) {
    pending_js_eval_calls_[msg_id] =
        PendingJsEvalJob{request_id, wrapped, fire_and_forget, false};
  } else if (!fire_and_forget && g_callbacks.on_js_eval_result) {
    g_callbacks.on_js_eval_result(g_callbacks.context, request_id, false,
                                  "Runtime.evaluate dispatch failed");
  }
}

void ArkoSurfaceClient::EmitSnapshotFromResidentAxCache(int64_t request_id) {
  constexpr int32_t kMaxRefs = 96;
  int32_t ref_ids[kMaxRefs] = {};
  int32_t backend_ids[kMaxRefs] = {};
  bool sensitive_flags[kMaxRefs] = {};
  int32_t count = 0;

  std::string out_json;
  ax_node_map_.clear();
  @autoreleasepool {
    NSMutableArray<NSString*>* session_ids =
        [NSMutableArray arrayWithCapacity:kMaxRefs];
    char* cached_ptr = arko_ax_cache_export_snapshot_with_sessions(
        ax_cache_, ref_ids, backend_ids, sensitive_flags, session_ids, kMaxRefs,
        &count);
    out_json = cached_ptr ? cached_ptr : "{}";
    arko_cef_free_utf8(cached_ptr);

    for (int32_t i = 0; i < count; ++i) {
      NSString* sidNs =
          (static_cast<NSUInteger>(i) < session_ids.count) ? session_ids[i] : @"";
      std::string sid([sidNs UTF8String] ?: "");
      ax_node_map_[ref_ids[i]] =
          MappedAxBackendNode{std::move(sid), backend_ids[i], sensitive_flags[i]};
    }
  }
  EmitAxSnapshotCallback(request_id, true, out_json);
}

void ArkoSurfaceClient::CaptureAxSnapshotAsync(int64_t request_id) {
  CEF_REQUIRE_UI_THREAD();
  auto host = browser_ ? browser_->GetHost() : nullptr;
  if (!EnsureAgentSemanticsAttached(host)) {
    EmitAxSnapshotCallback(request_id, false, "{}");
    return;
  }

  if (ax_cache_ && arko_ax_cache_is_seeded(ax_cache_) &&
      ax_harvest_jobs_.empty()) {
    EmitSnapshotFromResidentAxCache(request_id);
    return;
  }

  MultiFrameAxHarvestJob job;
  job.request_id = request_id;
  job.merged_nodes = [NSMutableArray arrayWithCapacity:128];

  std::vector<std::string> sessions;
  sessions.push_back("");
  for (const auto& sid : attached_oopif_sessions_) {
    if (!sid.empty()) {
      sessions.push_back(sid);
    }
  }

  // Request `Accessibility.getFullAXTree` directly once per target session (main + OOPIFs).
  // When `frameId` is omitted, Chromium's InspectorAccessibilityAgent walks all same-process
  // local frames in a single CDP round-trip — eliminating the extra `Page.getFrameTree` IPC
  // and preventing duplicate subtree walks across nested same-origin iframes!
  ax_harvest_jobs_[request_id] = job;
  int dispatched = 0;
  for (const auto& sid : sessions) {
    const int ax_msg = SendCdpCommand(host, sid, "Accessibility.getFullAXTree", nil);
    if (ax_msg > 0) {
      ax_harvest_jobs_[request_id].pending_cdp_calls += 1;
      pending_ax_tree_calls_[ax_msg] = {request_id, sid};
      ++dispatched;
    }
  }

  if (dispatched == 0) {
    ax_harvest_jobs_.erase(request_id);
    EmitAxSnapshotCallback(request_id, false, "{}");
  }
}

void ArkoSurfaceClient::FinalizeAxHarvestJobIfReady(int64_t job_id) {
  auto it = ax_harvest_jobs_.find(job_id);
  if (it == ax_harvest_jobs_.end() || it->second.pending_cdp_calls > 0) {
    return;
  }

  MultiFrameAxHarvestJob finished = it->second;
  ax_harvest_jobs_.erase(it);

  @autoreleasepool {
    NSArray* mergedNodes = finished.merged_nodes ?: @[];
    if (mergedNodes.count == 0) {
      EmitAxSnapshotCallback(finished.request_id, false, "{}");
      return;
    }

    if (ax_cache_) {
      NSMutableDictionary<NSString*, NSMutableArray<NSDictionary*>*>* bySession =
          [NSMutableDictionary dictionaryWithCapacity:4];
      for (NSDictionary* node in mergedNodes) {
        NSString* sidNs = [node[@"__arkoSessionId"] isKindOfClass:[NSString class]]
                              ? (NSString*)node[@"__arkoSessionId"]
                              : @"";
        if (!bySession[sidNs]) {
          bySession[sidNs] = [NSMutableArray arrayWithCapacity:64];
        }
        [bySession[sidNs] addObject:node];
      }
      for (NSString* sidNs in bySession) {
        arko_ax_cache_seed_session_nodes(
            ax_cache_, [sidNs UTF8String] ?: "", bySession[sidNs]);
      }
      if (arko_ax_cache_is_seeded(ax_cache_)) {
        EmitSnapshotFromResidentAxCache(finished.request_id);
        return;
      }
    }

    constexpr int32_t kMaxRefs = 96;
    int32_t ref_ids[kMaxRefs] = {};
    int32_t backend_ids[kMaxRefs] = {};
    bool sensitive_flags[kMaxRefs] = {};
    int32_t count = 0;
    NSMutableArray<NSString*>* session_ids =
        [NSMutableArray arrayWithCapacity:kMaxRefs];

    char* transformed = arko_cef_transform_cdp_ax_nodes_array(
        mergedNodes, "chromium_ax_tree", ref_ids, backend_ids, sensitive_flags,
        session_ids, kMaxRefs, &count);

    std::string out_json = transformed ? transformed : "{}";
    arko_cef_free_utf8(transformed);

    ax_node_map_.clear();
    for (int32_t i = 0; i < count; ++i) {
      NSString* sidNs =
          (static_cast<NSUInteger>(i) < session_ids.count) ? session_ids[i] : @"";
      std::string sid([sidNs UTF8String] ?: "");
      ax_node_map_[ref_ids[i]] =
          MappedAxBackendNode{std::move(sid), backend_ids[i], sensitive_flags[i]};
    }

    EmitAxSnapshotCallback(finished.request_id, true, out_json);
  }
}

void ArkoSurfaceClient::CaptureScreenshotAsync(int64_t request_id) {
  CEF_REQUIRE_UI_THREAD();
  auto host = browser_ ? browser_->GetHost() : nullptr;
  if (!EnsureIsolatedBridgeAttached(host)) {
    if (g_callbacks.on_screenshot_result) {
      dispatch_async(dispatch_get_main_queue(), ^{
        if (g_callbacks.on_screenshot_result) {
          g_callbacks.on_screenshot_result(g_callbacks.context, request_id,
                                           false, "");
        }
      });
    }
    return;
  }
  const int sent_id = SendCdpCommand(host, "", "Page.captureScreenshot", @{
    @"format" : @"png",
    @"captureBeyondViewport" : @NO
  });
  if (sent_id <= 0) {
    if (g_callbacks.on_screenshot_result) {
      dispatch_async(dispatch_get_main_queue(), ^{
        if (g_callbacks.on_screenshot_result) {
          g_callbacks.on_screenshot_result(g_callbacks.context, request_id,
                                           false, "");
        }
      });
    }
    return;
  }
  pending_screenshot_calls_[sent_id] = request_id;
}

void ArkoSurfaceClient::ExecuteAxActionAsync(int64_t request_id,
                                             const std::string& action,
                                             int32_t ref_id,
                                             const std::string& value_utf8,
                                             bool press_enter) {
  CEF_REQUIRE_UI_THREAD();
  auto host = browser_ ? browser_->GetHost() : nullptr;
  if (!EnsureAgentSemanticsAttached(host)) {
    EmitAxActionCallback(request_id, false, "devtools_unavailable");
    return;
  }

  if (action == "scroll") {
    double cx = 640.0;
    double cy = 420.0;
    if (owner_ && owner_->container_view) {
      NSRect b = owner_->container_view.bounds;
      if (b.size.width > 20 && b.size.height > 20) {
        cx = b.size.width * 0.5;
        cy = b.size.height * 0.5;
      }
    }
    double delta_y = 520.0;
    if (value_utf8 == "up") delta_y = -520.0;
    else if (value_utf8 == "top") delta_y = -9000.0;
    else if (value_utf8 == "bottom") delta_y = 9000.0;

    PendingCdpAction pending;
    pending.request_id = request_id;
    pending.action = action;
    pending.stage = PendingCdpActionStage::kScrollWheel;

    const int sent_id = SendCdpCommand(host, "", "Input.dispatchMouseEvent", @{
      @"type" : @"mouseWheel",
      @"x" : @(cx),
      @"y" : @(cy),
      @"deltaX" : @(0.0),
      @"deltaY" : @(delta_y)
    });
    if (sent_id <= 0) {
      EmitAxActionCallback(request_id, false, "scroll_dispatch_failed");
      return;
    }
    pending_cdp_actions_[sent_id] = pending;
    return;
  }

  if (action == "press_key") {
    NSString* keyNs = [NSString stringWithUTF8String:value_utf8.c_str()] ?: @"Enter";
    int vk = 13;
    NSString* codeNs = keyNs;
    if ([keyNs isEqualToString:@"Escape"]) vk = 27;
    else if ([keyNs isEqualToString:@"Tab"]) vk = 9;
    else if ([keyNs isEqualToString:@"ArrowDown"]) vk = 40;
    else if ([keyNs isEqualToString:@"ArrowUp"]) vk = 38;
    else if ([keyNs isEqualToString:@"ArrowLeft"]) vk = 37;
    else if ([keyNs isEqualToString:@"ArrowRight"]) vk = 39;
    else if ([keyNs isEqualToString:@"Backspace"]) vk = 8;
    else if ([keyNs isEqualToString:@" "] || [keyNs isEqualToString:@"Space"]) {
      keyNs = @" ";
      codeNs = @"Space";
      vk = 32;
    }

    SendCdpCommand(host, "", "Input.dispatchKeyEvent", @{
      @"type" : @"rawKeyDown",
      @"key" : keyNs,
      @"code" : codeNs,
      @"windowsVirtualKeyCode" : @(vk)
    });
    PendingCdpAction pending;
    pending.request_id = request_id;
    pending.action = action;
    pending.stage = PendingCdpActionStage::kFinalDispatch;
    const int final_id = SendCdpCommand(host, "", "Input.dispatchKeyEvent", @{
      @"type" : @"keyUp",
      @"key" : keyNs,
      @"code" : codeNs,
      @"windowsVirtualKeyCode" : @(vk)
    });
    if (final_id <= 0) {
      EmitAxActionCallback(request_id, false, "key_dispatch_failed");
      return;
    }
    pending_cdp_actions_[final_id] = pending;
    return;
  }

  auto it = ax_node_map_.find(ref_id);
  if (it == ax_node_map_.end() || it->second.backend_node_id <= 0) {
    EmitAxActionCallback(request_id, false, "ax_ref_not_found");
    return;
  }
  if (it->second.is_sensitive) {
    EmitAxActionCallback(request_id, false, "blocked_sensitive_ax_node");
    return;
  }

  PendingCdpAction pending;
  pending.request_id = request_id;
  pending.session_id = it->second.session_id;
  pending.action = action;
  pending.backend_node_id = it->second.backend_node_id;
  pending.value_utf8 = value_utf8;
  pending.press_enter = press_enter;
  pending.stage = PendingCdpActionStage::kScrollIntoView;

  const int sent_id = SendCdpCommand(
      host, pending.session_id, "DOM.scrollIntoViewIfNeeded",
      @{@"backendNodeId" : @(pending.backend_node_id)});
  if (sent_id <= 0) {
    EmitAxActionCallback(request_id, false, "scroll_into_view_failed");
    return;
  }
  pending_cdp_actions_[sent_id] = pending;
}

bool ArkoSurfaceClient::HandleRawDevToolsMessage(CefRefPtr<CefBrowser> browser,
                                                 const void* message,
                                                 size_t message_size) {
  CEF_REQUIRE_UI_THREAD();
  if (!message || message_size == 0) return false;

  // Fast O(1) C++ pre-filter: discard high-frequency unhandled CDP notifications
  // (`Runtime.consoleAPICalled`, `Page.lifecycleEvent`, `Network.dataReceived`, etc.)
  // before allocating Objective-C `NSData` or invoking `NSJSONSerialization` on the Main Thread!
  const std::string_view raw_sv(static_cast<const char*>(message), message_size);
  static constexpr std::string_view kMethodPrefix = "{\"method\":\"";
  if (raw_sv.size() > kMethodPrefix.size() &&
      raw_sv.compare(0, kMethodPrefix.size(), kMethodPrefix) == 0) {
    const size_t quote_end = raw_sv.find('"', kMethodPrefix.size());
    if (quote_end != std::string_view::npos) {
      const std::string_view m =
          raw_sv.substr(kMethodPrefix.size(), quote_end - kMethodPrefix.size());
      const bool handled =
          m == "Runtime.bindingCalled" ||
          m == "Runtime.executionContextCreated" ||
          m == "Runtime.executionContextDestroyed" ||
          m == "Runtime.executionContextsCleared" ||
          m == "Page.frameNavigated" ||
          m == "Target.attachedToTarget" ||
          m == "Target.detachedFromTarget" ||
          m == "Accessibility.nodesUpdated" ||
          m == "Accessibility.loadComplete" ||
          m == "Network.requestWillBeSent" ||
          m == "Network.responseReceived" ||
          m == "Network.loadingFinished";
      if (!handled) {
        return true;
      }
    }
  }

  auto host = browser ? browser->GetHost() : nullptr;

  @autoreleasepool {
    NSData* msgData = [NSData dataWithBytesNoCopy:const_cast<void*>(message)
                                           length:message_size
                                     freeWhenDone:NO];
    id parsed = [NSJSONSerialization JSONObjectWithData:msgData options:0 error:nil];
    if (![parsed isKindOfClass:[NSDictionary class]]) {
      return false;
    }
    NSDictionary* dict = (NSDictionary*)parsed;

    if ([dict[@"method"] isKindOfClass:[NSString class]]) {
      NSString* method = (NSString*)dict[@"method"];
      NSDictionary* params = [dict[@"params"] isKindOfClass:[NSDictionary class]]
                                 ? (NSDictionary*)dict[@"params"]
                                 : nil;
      NSString* eventSessionNs = [dict[@"sessionId"] isKindOfClass:[NSString class]]
                                     ? (NSString*)dict[@"sessionId"]
                                     : @"";
      std::string event_sid([eventSessionNs UTF8String] ?: "");

      if ([method isEqualToString:@"Target.attachedToTarget"] && params) {
        NSString* sidNs = [params[@"sessionId"] isKindOfClass:[NSString class]]
                              ? (NSString*)params[@"sessionId"]
                              : nil;
        if (sidNs && sidNs.length > 0 && host) {
          std::string sid([sidNs UTF8String]);
          attached_oopif_sessions_.insert(sid);
          SendCdpCommand(host, sid, "Page.enable", nil);
          if (ax_semantics_enabled_) {
            SendCdpCommand(host, sid, "Accessibility.enable", nil);
          }
          SendCdpCommand(host, sid, "Target.setAutoAttach", @{
            @"autoAttach" : @YES,
            @"waitForDebuggerOnStart" : @NO,
            @"flatten" : @YES
          });
        }
      } else if ([method isEqualToString:@"Target.detachedFromTarget"] && params) {
        NSString* sidNs = [params[@"sessionId"] isKindOfClass:[NSString class]]
                              ? (NSString*)params[@"sessionId"]
                              : nil;
        if (sidNs && sidNs.length > 0) {
          std::string sid([sidNs UTF8String]);
          attached_oopif_sessions_.erase(sid);
          if (ax_cache_) {
            arko_ax_cache_invalidate_session(ax_cache_, sid.c_str());
          }
        }
      } else if ([method isEqualToString:@"Runtime.bindingCalled"] && params &&
                 event_sid.empty()) {
        NSString* bName = [params[@"name"] isKindOfClass:[NSString class]]
                              ? (NSString*)params[@"name"]
                              : @"";
        NSString* payloadNs = [params[@"payload"] isKindOfClass:[NSString class]]
                                  ? (NSString*)params[@"payload"]
                                  : nil;
        if ([bName isEqualToString:@"__arkoIsolatedHostBridge"] && payloadNs &&
            owner_ && !owner_->tab_id.empty() &&
            g_callbacks.on_page_bridge_message) {
          const std::string tid = owner_->tab_id;
          const std::string body([payloadNs UTF8String] ?: "");
          dispatch_async(dispatch_get_main_queue(), ^{
            if (g_callbacks.on_page_bridge_message) {
              g_callbacks.on_page_bridge_message(g_callbacks.context,
                                                 tid.c_str(), body.c_str());
            }
          });
        }
      } else if ([method isEqualToString:@"Runtime.executionContextCreated"] &&
                 params && event_sid.empty()) {
        NSDictionary* ctx = [params[@"context"] isKindOfClass:[NSDictionary class]]
                                ? (NSDictionary*)params[@"context"]
                                : nil;
        if (ctx) {
          NSString* ctxName = [ctx[@"name"] isKindOfClass:[NSString class]]
                                  ? (NSString*)ctx[@"name"]
                                  : @"";
          if ([ctxName isEqualToString:@"arko_isolated"] &&
              [ctx[@"id"] isKindOfClass:[NSNumber class]]) {
            NSDictionary* aux = [ctx[@"auxData"] isKindOfClass:[NSDictionary class]]
                                    ? (NSDictionary*)ctx[@"auxData"]
                                    : nil;
            NSString* ctxFrame = (aux && [aux[@"frameId"] isKindOfClass:[NSString class]])
                                     ? (NSString*)aux[@"frameId"]
                                     : @"";
            if (main_frame_cdp_id_.empty() ||
                main_frame_cdp_id_ == std::string([ctxFrame UTF8String] ?: "")) {
              isolated_context_id_ = [((NSNumber*)ctx[@"id"]) intValue];
            }
          }
        }
      } else if ([method isEqualToString:@"Runtime.executionContextDestroyed"] &&
                 params && event_sid.empty()) {
        if ([params[@"executionContextId"] isKindOfClass:[NSNumber class]]) {
          const int dead_id =
              [((NSNumber*)params[@"executionContextId"]) intValue];
          if (dead_id == isolated_context_id_) {
            isolated_context_id_ = 0;
          }
        }
      } else if ([method isEqualToString:@"Runtime.executionContextsCleared"] &&
                 event_sid.empty()) {
        isolated_context_id_ = 0;
      } else if ([method isEqualToString:@"Page.frameNavigated"] && params &&
                 event_sid.empty()) {
        NSDictionary* frameDict =
            [params[@"frame"] isKindOfClass:[NSDictionary class]]
                ? (NSDictionary*)params[@"frame"]
                : nil;
        if (frameDict && frameDict[@"parentId"] == nil) {
          if ([frameDict[@"id"] isKindOfClass:[NSString class]]) {
            main_frame_cdp_id_ =
                std::string([((NSString*)frameDict[@"id"]) UTF8String] ?: "");
          }
          if (ax_cache_) {
            arko_ax_cache_invalidate_session(ax_cache_, "");
          }
        }
      } else if ([method isEqualToString:@"Accessibility.nodesUpdated"] &&
                 params && ax_cache_) {
        if ([params[@"nodes"] isKindOfClass:[NSArray class]]) {
          arko_ax_cache_apply_delta_nodes(
              ax_cache_, event_sid.c_str(), (NSArray*)params[@"nodes"]);
        }
      } else if ([method isEqualToString:@"Accessibility.loadComplete"] &&
                 params && ax_cache_) {
        if ([params[@"root"] isKindOfClass:[NSDictionary class]]) {
          NSArray* singleRoot = @[ (NSDictionary*)params[@"root"] ];
          if (!arko_ax_cache_apply_delta_nodes(
                  ax_cache_, event_sid.c_str(), singleRoot)) {
            arko_ax_cache_seed_session_nodes(
                ax_cache_, event_sid.c_str(), singleRoot);
          }
        }
      } else if ([method isEqualToString:@"Network.requestWillBeSent"] &&
                 params && event_sid.empty()) {
        NSString* reqIdNs = [params[@"requestId"] isKindOfClass:[NSString class]]
                                ? (NSString*)params[@"requestId"]
                                : nil;
        NSDictionary* reqDict = [params[@"request"] isKindOfClass:[NSDictionary class]]
                                    ? (NSDictionary*)params[@"request"]
                                    : nil;
        if (reqIdNs && reqDict) {
          NSString* urlNs = [reqDict[@"url"] isKindOfClass:[NSString class]]
                                ? (NSString*)reqDict[@"url"]
                                : @"";
          NSString* mNs = [reqDict[@"method"] isKindOfClass:[NSString class]]
                              ? (NSString*)reqDict[@"method"]
                              : @"GET";
          if (urlNs.length > 0 && [urlNs hasPrefix:@"http"]) {
            if (inflight_net_requests_.size() > 128) {
              inflight_net_requests_.clear();
            }
            TrackedNetworkJsonCandidate cand;
            cand.url = std::string([urlNs UTF8String] ?: "");
            cand.method = std::string([mNs UTF8String] ?: "GET");
            inflight_net_requests_[std::string([reqIdNs UTF8String])] = std::move(cand);
          }
        }
      } else if ([method isEqualToString:@"Network.responseReceived"] &&
                 params && event_sid.empty()) {
        NSString* reqIdNs = [params[@"requestId"] isKindOfClass:[NSString class]]
                                ? (NSString*)params[@"requestId"]
                                : nil;
        NSDictionary* respDict = [params[@"response"] isKindOfClass:[NSDictionary class]]
                                     ? (NSDictionary*)params[@"response"]
                                     : nil;
        if (reqIdNs && respDict) {
          std::string req_id([reqIdNs UTF8String]);
          NSString* mimeNs = [respDict[@"mimeType"] isKindOfClass:[NSString class]]
                                 ? (NSString*)respDict[@"mimeType"]
                                 : @"";
          const int status = [respDict[@"status"] isKindOfClass:[NSNumber class]]
                                 ? [((NSNumber*)respDict[@"status"]) intValue]
                                 : 0;
          if (status >= 200 && status < 300 && LooksLikeJsonMime(mimeNs)) {
            auto& cand = inflight_net_requests_[req_id];
            if (cand.url.empty() && [respDict[@"url"] isKindOfClass:[NSString class]]) {
              cand.url = std::string([((NSString*)respDict[@"url"]) UTF8String] ?: "");
            }
            cand.status = status;
            cand.mime_type = std::string([mimeNs UTF8String] ?: "application/json");
          } else {
            inflight_net_requests_.erase(req_id);
          }
        }
      } else if ([method isEqualToString:@"Network.loadingFinished"] &&
                 params && event_sid.empty() && host) {
        NSString* reqIdNs = [params[@"requestId"] isKindOfClass:[NSString class]]
                                ? (NSString*)params[@"requestId"]
                                : nil;
        if (reqIdNs) {
          std::string req_id([reqIdNs UTF8String]);
          auto it = inflight_net_requests_.find(req_id);
          if (it != inflight_net_requests_.end() && !it->second.mime_type.empty()) {
            TrackedNetworkJsonCandidate cand = std::move(it->second);
            inflight_net_requests_.erase(it);
            const int body_msg = SendCdpCommand(
                host, "", "Network.getResponseBody", @{@"requestId" : reqIdNs});
            if (body_msg > 0) {
              if (pending_net_body_calls_.size() > 64) {
                pending_net_body_calls_.clear();
              }
              pending_net_body_calls_[body_msg] = std::move(cand);
            }
          } else if (it != inflight_net_requests_.end()) {
            inflight_net_requests_.erase(it);
          }
        }
      }
      return true;
    }

    if (![dict[@"id"] isKindOfClass:[NSNumber class]]) {
      return true;
    }
    const int message_id = [((NSNumber*)dict[@"id"]) intValue];
    const bool success = (dict[@"error"] == nil);
    NSDictionary* resultDict = [dict[@"result"] isKindOfClass:[NSDictionary class]]
                                   ? (NSDictionary*)dict[@"result"]
                                   : nil;

    // 1. Handle `Network.getResponseBody` Structured JSON/GraphQL Ring-Buffer Capture
    auto net_it = pending_net_body_calls_.find(message_id);
    if (net_it != pending_net_body_calls_.end()) {
      TrackedNetworkJsonCandidate cand = std::move(net_it->second);
      pending_net_body_calls_.erase(net_it);
      if (success && resultDict && net_api_ring_ &&
          [resultDict[@"body"] isKindOfClass:[NSString class]]) {
        const bool is_b64 = [resultDict[@"base64Encoded"] isKindOfClass:[NSNumber class]] &&
                            [((NSNumber*)resultDict[@"base64Encoded"]) boolValue];
        if (!is_b64) {
          NSString* bodyNs = (NSString*)resultDict[@"body"];
          if (bodyNs.length > 2) {
            arko_net_ring_record(net_api_ring_, cand.url.c_str(),
                                 cand.method.c_str(), cand.status,
                                 cand.mime_type.c_str(),
                                 [bodyNs UTF8String] ?: "");
          }
        }
      }
      return true;
    }

    // 2. Handle Stealth Isolated World Registration & `Runtime.evaluate`
    auto js_it = pending_js_eval_calls_.find(message_id);
    if (js_it != pending_js_eval_calls_.end()) {
      PendingJsEvalJob js_job = js_it->second;
      pending_js_eval_calls_.erase(js_it);

      if (js_job.request_id == -1 &&
          js_job.wrapped_expression == "__REGISTER_BOOTSTRAP__") {
        if (success && resultDict &&
            [resultDict[@"identifier"] isKindOfClass:[NSString class]]) {
          registered_bootstrap_script_id_ = std::string(
              [((NSString*)resultDict[@"identifier"]) UTF8String] ?: "");
        }
        return true;
      }

      if (js_job.awaiting_isolated_world) {
        int ctx_id = 0;
        if (success && resultDict &&
            [resultDict[@"executionContextId"] isKindOfClass:[NSNumber class]]) {
          ctx_id = [((NSNumber*)resultDict[@"executionContextId"]) intValue];
          isolated_context_id_ = ctx_id;
        }
        if (host && ctx_id > 0) {
          if (owner_ && !owner_->bootstrap_script.empty()) {
            NSString* bootNs =
                [NSString stringWithUTF8String:owner_->bootstrap_script.c_str()];
            if (bootNs && bootNs.length > 0) {
              SendCdpCommand(host, "", "Runtime.evaluate", @{
                @"expression" : bootNs,
                @"contextId" : @(ctx_id),
                @"returnByValue" : @YES
              });
            }
          }
          NSString* exprNs =
              [NSString stringWithUTF8String:js_job.wrapped_expression.c_str()] ?: @"";
          const int eval_id = SendCdpCommand(host, "", "Runtime.evaluate", @{
            @"expression" : exprNs,
            @"contextId" : @(ctx_id),
            @"awaitPromise" : @YES,
            @"returnByValue" : @YES
          });
          if (eval_id > 0) {
            js_job.awaiting_isolated_world = false;
            pending_js_eval_calls_[eval_id] = js_job;
            return true;
          }
        }
        if (!js_job.fire_and_forget && g_callbacks.on_js_eval_result) {
          dispatch_async(dispatch_get_main_queue(), ^{
            if (g_callbacks.on_js_eval_result) {
              g_callbacks.on_js_eval_result(g_callbacks.context,
                                            js_job.request_id, false,
                                            "Failed to create isolated world");
            }
          });
        }
        return true;
      }

      if (js_job.fire_and_forget) {
        return true;
      }

      bool eval_ok = success && (resultDict != nil) &&
                     (resultDict[@"exceptionDetails"] == nil);
      std::string out_val;
      if (eval_ok) {
        NSDictionary* remoteObj =
            [resultDict[@"result"] isKindOfClass:[NSDictionary class]]
                ? (NSDictionary*)resultDict[@"result"]
                : nil;
        if (remoteObj && remoteObj[@"value"] != nil &&
            remoteObj[@"value"] != [NSNull null]) {
          id v = remoteObj[@"value"];
          if ([v isKindOfClass:[NSString class]]) {
            out_val = std::string([((NSString*)v) UTF8String] ?: "");
          } else if ([v isKindOfClass:[NSNumber class]]) {
            if (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID()) {
              out_val = [((NSNumber*)v) boolValue] ? "true" : "false";
            } else {
              out_val = std::string([[((NSNumber*)v) stringValue] UTF8String] ?: "");
            }
          } else if ([NSJSONSerialization isValidJSONObject:v]) {
            NSData* vd = [NSJSONSerialization dataWithJSONObject:v options:0 error:nil];
            if (vd) {
              out_val.assign(static_cast<const char*>(vd.bytes), vd.length);
            }
          }
        }
      } else {
        out_val = "JS evaluation exception";
        if (resultDict &&
            [resultDict[@"exceptionDetails"] isKindOfClass:[NSDictionary class]]) {
          NSDictionary* ex = (NSDictionary*)resultDict[@"exceptionDetails"];
          if ([ex[@"text"] isKindOfClass:[NSString class]]) {
            out_val = std::string([((NSString*)ex[@"text"]) UTF8String] ?: "");
          }
        }
      }

      if (g_callbacks.on_js_eval_result) {
        const int64_t rid = js_job.request_id;
        dispatch_async(dispatch_get_main_queue(), ^{
          if (g_callbacks.on_js_eval_result) {
            g_callbacks.on_js_eval_result(g_callbacks.context, rid, eval_ok,
                                          out_val.c_str());
          }
        });
      }
      return true;
    }

    // 3. Handle `Accessibility.getFullAXTree` Result
    auto ax_it = pending_ax_tree_calls_.find(message_id);
    if (ax_it != pending_ax_tree_calls_.end()) {
      const int64_t job_id = ax_it->second.first;
      const std::string sid = ax_it->second.second;
      pending_ax_tree_calls_.erase(ax_it);

      auto job_it = ax_harvest_jobs_.find(job_id);
      if (job_it == ax_harvest_jobs_.end()) return true;
      job_it->second.pending_cdp_calls -= 1;

      if (success && resultDict &&
          [resultDict[@"nodes"] isKindOfClass:[NSArray class]]) {
        NSString* sidNs = [NSString stringWithUTF8String:sid.c_str()] ?: @"";
        for (id nodeItem in (NSArray*)resultDict[@"nodes"]) {
          if (![nodeItem isKindOfClass:[NSDictionary class]]) continue;
          NSDictionary* nd = (NSDictionary*)nodeItem;
          // Skip ignored/inlineTextBox nodes before mutableCopy allocation (~85% fewer ObjC copies!)
          if ([nd[@"ignored"] isKindOfClass:[NSNumber class]] &&
              [nd[@"ignored"] boolValue]) {
            continue;
          }
          NSMutableDictionary* tagged = [nd mutableCopy];
          tagged[@"__arkoSessionId"] = sidNs;
          [job_it->second.merged_nodes addObject:tagged];
        }
      }

      FinalizeAxHarvestJobIfReady(job_id);
      return true;
    }

    // 5. Handle `Page.captureScreenshot` Result
    auto ss_it = pending_screenshot_calls_.find(message_id);
    if (ss_it != pending_screenshot_calls_.end()) {
      const int64_t req_id = ss_it->second;
      pending_screenshot_calls_.erase(ss_it);
      std::string b64_png;
      if (success && resultDict &&
          [resultDict[@"data"] isKindOfClass:[NSString class]]) {
        b64_png = std::string([((NSString*)resultDict[@"data"]) UTF8String] ?: "");
      }
      const bool shot_ok = !b64_png.empty();
      if (g_callbacks.on_screenshot_result) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (g_callbacks.on_screenshot_result) {
            g_callbacks.on_screenshot_result(g_callbacks.context, req_id,
                                             shot_ok, b64_png.c_str());
          }
        });
      }
      return true;
    }

    // 6. Handle Multi-Step Hardware Input Pipeline
    auto act_it = pending_cdp_actions_.find(message_id);
    if (act_it == pending_cdp_actions_.end()) {
      return true;
    }

    PendingCdpAction pending = act_it->second;
    pending_cdp_actions_.erase(act_it);

    if (!host) {
      EmitAxActionCallback(pending.request_id, false, "browser_host_closed");
      return true;
    }

    switch (pending.stage) {
      case PendingCdpActionStage::kScrollWheel: {
        EmitAxActionCallback(pending.request_id, success, "cdp_mouse_wheel");
        return true;
      }

      case PendingCdpActionStage::kScrollIntoView: {
        pending.stage = PendingCdpActionStage::kResolveNode;
        const int sent_id = SendCdpCommand(
            host, pending.session_id, "DOM.resolveNode",
            @{@"backendNodeId" : @(pending.backend_node_id)});
        if (sent_id <= 0) {
          EmitAxActionCallback(pending.request_id, false, "resolve_node_failed");
          return true;
        }
        pending_cdp_actions_[sent_id] = pending;
        return true;
      }

      case PendingCdpActionStage::kResolveNode: {
        if (!success) {
          EmitAxActionCallback(pending.request_id, false, "stale_backend_node");
          return true;
        }
        pending.stage = PendingCdpActionStage::kGetBoxModel;
        const int sent_id = SendCdpCommand(
            host, pending.session_id, "DOM.getBoxModel",
            @{@"backendNodeId" : @(pending.backend_node_id)});
        if (sent_id <= 0) {
          EmitAxActionCallback(pending.request_id, false, "get_box_model_failed");
          return true;
        }
        pending_cdp_actions_[sent_id] = pending;
        return true;
      }

      case PendingCdpActionStage::kGetBoxModel: {
        if (!success || !resultDict) {
          EmitAxActionCallback(pending.request_id, false, "box_model_unavailable");
          return true;
        }
        double cx = 0.0;
        double cy = 0.0;
        if (!arko_cef_extract_cdp_box_model_center_dict(resultDict, &cx, &cy)) {
          EmitAxActionCallback(pending.request_id, false, "invalid_box_quad");
          return true;
        }

        if (pending.action == "hover") {
          pending.stage = PendingCdpActionStage::kFinalDispatch;
          const int hover_id = SendCdpCommand(
              host, pending.session_id, "Input.dispatchMouseEvent", @{
                @"type" : @"mouseMoved",
                @"x" : @(cx),
                @"y" : @(cy)
              });
          if (hover_id <= 0) {
            EmitAxActionCallback(pending.request_id, false, "hover_failed");
            return true;
          }
          pending_cdp_actions_[hover_id] = pending;
          return true;
        }

        const int click_count = (pending.action == "double_click") ? 2 : 1;
        SendCdpCommand(host, pending.session_id, "Input.dispatchMouseEvent", @{
          @"type" : @"mouseMoved",
          @"x" : @(cx),
          @"y" : @(cy)
        });
        SendCdpCommand(host, pending.session_id, "Input.dispatchMouseEvent", @{
          @"type" : @"mousePressed",
          @"x" : @(cx),
          @"y" : @(cy),
          @"button" : @"left",
          @"buttons" : @(1),
          @"clickCount" : @(click_count)
        });

        NSDictionary* releaseParams = @{
          @"type" : @"mouseReleased",
          @"x" : @(cx),
          @"y" : @(cy),
          @"button" : @"left",
          @"buttons" : @(0),
          @"clickCount" : @(click_count)
        };

        if (pending.action == "click" || pending.action == "double_click") {
          pending.stage = PendingCdpActionStage::kFinalDispatch;
          const int final_id = SendCdpCommand(
              host, pending.session_id, "Input.dispatchMouseEvent", releaseParams);
          if (final_id <= 0) {
            EmitAxActionCallback(pending.request_id, false, "mouse_release_failed");
            return true;
          }
          pending_cdp_actions_[final_id] = pending;
          return true;
        }

        if (pending.action == "fill") {
          SendCdpCommand(host, pending.session_id, "Input.dispatchMouseEvent", releaseParams);
          SendCdpCommand(host, pending.session_id, "DOM.focus",
                         @{@"backendNodeId" : @(pending.backend_node_id)});

          SendCdpCommand(host, pending.session_id, "Input.dispatchKeyEvent", @{
            @"type" : @"rawKeyDown",
            @"modifiers" : @(4),
            @"key" : @"a",
            @"code" : @"KeyA",
            @"windowsVirtualKeyCode" : @(65),
            @"commands" : @[ @"selectAll" ]
          });
          SendCdpCommand(host, pending.session_id, "Input.dispatchKeyEvent", @{
            @"type" : @"keyUp",
            @"key" : @"a",
            @"code" : @"KeyA",
            @"windowsVirtualKeyCode" : @(65)
          });

          NSString* valNs =
              [NSString stringWithUTF8String:pending.value_utf8.c_str()] ?: @"";
          if (!pending.press_enter) {
            pending.stage = PendingCdpActionStage::kFinalDispatch;
            const int final_id = SendCdpCommand(
                host, pending.session_id, "Input.insertText", @{@"text" : valNs});
            if (final_id <= 0) {
              EmitAxActionCallback(pending.request_id, false, "insert_text_failed");
              return true;
            }
            pending_cdp_actions_[final_id] = pending;
            return true;
          }

          SendCdpCommand(host, pending.session_id, "Input.insertText", @{@"text" : valNs});
          SendCdpCommand(host, pending.session_id, "Input.dispatchKeyEvent", @{
            @"type" : @"rawKeyDown",
            @"key" : @"Enter",
            @"code" : @"Enter",
            @"text" : @"\r",
            @"unmodifiedText" : @"\r",
            @"windowsVirtualKeyCode" : @(13),
            @"nativeVirtualKeyCode" : @(36)
          });

          pending.stage = PendingCdpActionStage::kFinalDispatch;
          const int final_id = SendCdpCommand(
              host, pending.session_id, "Input.dispatchKeyEvent", @{
                @"type" : @"keyUp",
                @"key" : @"Enter",
                @"code" : @"Enter",
                @"windowsVirtualKeyCode" : @(13),
                @"nativeVirtualKeyCode" : @(36)
              });
          if (final_id <= 0) {
            EmitAxActionCallback(pending.request_id, false, "enter_key_failed");
            return true;
          }
          pending_cdp_actions_[final_id] = pending;
          return true;
        }

        EmitAxActionCallback(pending.request_id, false, "unsupported_ax_action");
        return true;
      }

      case PendingCdpActionStage::kFinalDispatch: {
        EmitAxActionCallback(pending.request_id, success, "cdp_hardware_dispatched");
        return true;
      }
    }
  }
  return true;
}

void ArkoSurfaceClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  CEF_REQUIRE_UI_THREAD();
  browser_ = browser;
  if (!owner_) return;

  // Dispatch any pending navigation URL FIRST so Chromium's network IO thread begins
  // DNS/TLS/HTTP3 fetch before any DevTools JSON commands touch the renderer!
  bool has_immediate_real_nav =
      (!owner_->initial_start_url.empty() &&
       owner_->initial_start_url != "about:blank");
  if (!owner_->pending_url.empty()) {
    const std::string target = owner_->pending_url;
    owner_->pending_url.clear();
    if (target != "about:blank") {
      has_immediate_real_nav = true;
    }
    if (auto main_frame = browser_->GetMainFrame()) {
      main_frame->LoadURL(target);
    }
  }

  if (auto host = browser_->GetHost()) {
    if (!has_immediate_real_nav || owner_->is_shadow_agent) {
      // Idle `about:blank` warm-pool surface or shadow agent: pre-register isolated bridge immediately!
      EnsureIsolatedBridgeAttached(host);
    } else {
      // Cold foreground navigation: yield current RunLoop turn so WindowServer attach & HTTP request fly out at 0ms!
      CefRefPtr<ArkoSurfaceClient> weak_self = this;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (!weak_self || !weak_self->owner_ || !weak_self->browser_) return;
        if (auto live_host = weak_self->browser_->GetHost()) {
          weak_self->EnsureIsolatedBridgeAttached(live_host);
        }
      });
    }
    if (!owner_->is_shadow_agent && owner_->container_view) {
      [owner_->container_view syncEmbeddedChromeWindow];
    }
    if (owner_->audio_muted || owner_->is_shadow_agent) {
      host->SetAudioMuted(true);
    }
    if (std::abs(owner_->zoom_factor - 1.0) > 0.001) {
      const double level = std::log(owner_->zoom_factor) / std::log(1.2);
      host->SetZoomLevel(level);
    }
    if (owner_->pending_focus && !owner_->is_shadow_agent) {
      owner_->pending_focus = false;
      if (NSApp.isActive && owner_->container_view) {
        NSWindow* childWin = owner_->container_view.hostedChromeWindow;
        if (childWin && childWin.isVisible && !childWin.ignoresMouseEvents &&
            !childWin.isKeyWindow && childWin.canBecomeKeyWindow) {
          [childWin makeKeyWindow];
        }
      }
      host->SetFocus(true);
      if (owner_->chrome_browser_view) {
        owner_->chrome_browser_view->RequestFocus();
      }
    }
  }
}

bool ArkoSurfaceClient::OnBeforePopup(
    CefRefPtr<CefBrowser> /*browser*/,
    CefRefPtr<CefFrame> /*frame*/,
    int /*popup_id*/,
    const CefString& target_url,
    const CefString& /*target_frame_name*/,
    CefLifeSpanHandler::WindowOpenDisposition target_disposition,
    bool /*user_gesture*/,
    const CefPopupFeatures& popupFeatures,
    CefWindowInfo& windowInfo,
    CefRefPtr<CefClient>& client,
    CefBrowserSettings& /*settings*/,
    CefRefPtr<CefDictionaryValue>& /*extra_info*/,
    bool* /*no_javascript_access*/) {
  CEF_REQUIRE_UI_THREAD();
  const std::string url_str = target_url.ToString();

  // Shadow Agent tabs absorb `target="_blank"` navigations in-place instead of spawning UI windows!
  if (owner_ && owner_->is_shadow_agent) {
    if (!url_str.empty() && url_str != "about:blank" && browser_) {
      if (auto main_frame = browser_->GetMainFrame()) {
        main_frame->LoadURL(url_str);
      }
    }
    return true;
  }

  const bool has_popup_dimensions =
      target_disposition == CEF_WOD_NEW_POPUP ||
      popupFeatures.widthSet != 0 ||
      popupFeatures.heightSet != 0;
  const bool is_blank_target = url_str.empty() || url_str == "about:blank";

  // Deferred `const w = window.open('', '_blank'); await api(); w.location.href = url` buttons:
  // keep hidden offscreen until the first URL assignment, then route `GET` http(s) loads to Peek!
  if (!has_popup_dimensions && is_blank_target && owner_ && !owner_->tab_id.empty()) {
    const bool in_bg = (target_disposition == CEF_WOD_NEW_BACKGROUND_TAB);
    client = new ArkoDeferredNewTabPopupClient(owner_->tab_id, in_bg);
    windowInfo.runtime_style = CEF_RUNTIME_STYLE_CHROME;
    return false;
  }

  if (has_popup_dimensions || is_blank_target) {
    const int w = popupFeatures.widthSet ? std::max(360, popupFeatures.width) : 520;
    const int h = popupFeatures.heightSet ? std::max(420, popupFeatures.height) : 680;
    const int x = popupFeatures.xSet ? popupFeatures.x : 180;
    const int y = popupFeatures.ySet ? popupFeatures.y : 120;
    windowInfo.bounds = CefRect(x, y, w, h);
    windowInfo.runtime_style = CEF_RUNTIME_STYLE_CHROME;
    client = nullptr;
    return false;
  }

  if (owner_ && !owner_->tab_id.empty() && g_callbacks.on_open_new_tab) {
    const std::string tid = owner_->tab_id;
    const bool in_bg = (target_disposition == CEF_WOD_NEW_BACKGROUND_TAB);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_callbacks.on_open_new_tab) {
        g_callbacks.on_open_new_tab(g_callbacks.context, tid.c_str(),
                                    url_str.c_str(), in_bg);
      }
    });
  }
  return true;
}

bool ArkoSurfaceClient::OnOpenURLFromTab(
    CefRefPtr<CefBrowser> /*browser*/,
    CefRefPtr<CefFrame> /*frame*/,
    const CefString& target_url,
    CefRequestHandler::WindowOpenDisposition target_disposition,
    bool /*user_gesture*/) {
  CEF_REQUIRE_UI_THREAD();
  const std::string url_str = target_url.ToString();
  if (url_str.empty()) {
    return false;
  }
  const bool opens_new_tab_or_window =
      target_disposition == CEF_WOD_NEW_FOREGROUND_TAB ||
      target_disposition == CEF_WOD_NEW_BACKGROUND_TAB ||
      target_disposition == CEF_WOD_NEW_WINDOW ||
      target_disposition == CEF_WOD_OFF_THE_RECORD;
  if (!opens_new_tab_or_window) {
    return false;
  }

  if (owner_ && owner_->is_shadow_agent) {
    if (url_str != "about:blank" && browser_) {
      if (auto main_frame = browser_->GetMainFrame()) {
        main_frame->LoadURL(url_str);
      }
    }
    return true;
  }

  if (owner_ && !owner_->tab_id.empty() && g_callbacks.on_open_new_tab) {
    const std::string tid = owner_->tab_id;
    const bool in_bg = (target_disposition == CEF_WOD_NEW_BACKGROUND_TAB);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_callbacks.on_open_new_tab) {
        g_callbacks.on_open_new_tab(g_callbacks.context, tid.c_str(),
                                    url_str.c_str(), in_bg);
      }
    });
    return true;
  }
  return false;
}

void ArkoSurfaceClient::OnBeforeClose(CefRefPtr<CefBrowser> /*browser*/) {
  CEF_REQUIRE_UI_THREAD();
  SetLoadingCounted(false);
  CancelPendingAsyncCdpJobs("browser_closed");
  if (devtools_observer_) {
    devtools_observer_->DetachOwner();
    devtools_observer_ = nullptr;
  }
  devtools_registration_ = nullptr;
  browser_ = nullptr;
}

void ArkoSurfaceClient::OnTitleChange(CefRefPtr<CefBrowser> /*browser*/,
                                      const CefString& title) {
  CEF_REQUIRE_UI_THREAD();
  if (!owner_ || owner_->tab_id.empty() || !g_callbacks.on_title_change) return;
  const std::string tid = owner_->tab_id;
  const std::string t = title.ToString();
  if (t.empty()) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_title_change) {
      g_callbacks.on_title_change(g_callbacks.context, tid.c_str(), t.c_str());
    }
  });
}

void ArkoSurfaceClient::OnAddressChange(CefRefPtr<CefBrowser> browser,
                                        CefRefPtr<CefFrame> frame,
                                        const CefString& url) {
  CEF_REQUIRE_UI_THREAD();
  if (!frame || !frame->IsMain() || !owner_ || owner_->tab_id.empty() ||
      !g_callbacks.on_url_change) {
    return;
  }
  const std::string tid = owner_->tab_id;
  const std::string u = url.ToString();
  const bool back = browser->CanGoBack();
  const bool fwd = browser->CanGoForward();
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_url_change) {
      g_callbacks.on_url_change(g_callbacks.context, tid.c_str(), u.c_str(), back, fwd);
    }
  });
}

void ArkoSurfaceClient::OnLoadingProgressChange(CefRefPtr<CefBrowser> browser,
                                                double progress) {
  CEF_REQUIRE_UI_THREAD();
  if (!owner_ || owner_->tab_id.empty() || !g_callbacks.on_loading_state) return;
  const std::string tid = owner_->tab_id;
  const bool loading = browser->IsLoading();
  const bool back = browser->CanGoBack();
  const bool fwd = browser->CanGoForward();
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_loading_state) {
      g_callbacks.on_loading_state(g_callbacks.context, tid.c_str(), loading,
                                   progress, back, fwd);
    }
  });
}

void ArkoSurfaceClient::OnFaviconURLChange(
    CefRefPtr<CefBrowser> /*browser*/,
    const std::vector<CefString>& icon_urls) {
  CEF_REQUIRE_UI_THREAD();
  if (!owner_ || owner_->tab_id.empty() || icon_urls.empty() ||
      !g_callbacks.on_favicon_change) {
    return;
  }
  const std::string tid = owner_->tab_id;
  auto score_icon_url = [](const std::string& raw) -> int {
    if (raw.empty()) return -1;
    std::string lower = raw;
    for (char& c : lower) {
      if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    if (lower.find(".svg") != std::string::npos) return 95;
    if (lower.find("64x64") != std::string::npos ||
        lower.find("48x48") != std::string::npos ||
        lower.find("96x96") != std::string::npos ||
        lower.find("128x128") != std::string::npos) return 90;
    if (lower.find("32x32") != std::string::npos ||
        lower.find("@2x") != std::string::npos) return 82;
    if (lower.find("apple-touch-icon") != std::string::npos ||
        lower.find("180x180") != std::string::npos ||
        lower.find("192x192") != std::string::npos) return 75;
    if (lower.find("16x16") != std::string::npos) return 20;
    if (lower.find(".png") != std::string::npos) return 60;
    return 40;
  };
  std::string best_icon;
  int best_score = -1;
  for (const auto& candidate : icon_urls) {
    std::string s = candidate.ToString();
    int sc = score_icon_url(s);
    if (sc > best_score) {
      best_score = sc;
      best_icon = std::move(s);
    }
  }
  if (best_icon.empty()) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_favicon_change) {
      g_callbacks.on_favicon_change(g_callbacks.context, tid.c_str(),
                                    best_icon.c_str());
    }
  });
}

void ArkoSurfaceClient::OnFullscreenModeChange(CefRefPtr<CefBrowser> /*browser*/,
                                               bool fullscreen) {
  CEF_REQUIRE_UI_THREAD();
  if (!owner_ || owner_->is_shadow_agent || !owner_->container_view) return;
  NSView* view = owner_->container_view;
  dispatch_async(dispatch_get_main_queue(), ^{
    NSWindow* win = view.window;
    if (!win) return;
    const bool is_win_fs =
        (win.styleMask & NSWindowStyleMaskFullScreen) == NSWindowStyleMaskFullScreen;
    if (fullscreen != is_win_fs) {
      [win toggleFullScreen:nil];
    }
  });
}

bool ArkoSurfaceClient::OnRequestMediaAccessPermission(
    CefRefPtr<CefBrowser> /*browser*/,
    CefRefPtr<CefFrame> /*frame*/,
    const CefString& requesting_origin,
    uint32_t requested_permissions,
    CefRefPtr<CefMediaAccessCallback> callback) {
  CEF_REQUIRE_UI_THREAD();
  if (owner_ && owner_->is_shadow_agent) {
    callback->Cancel();
    return true;
  }
  const std::string origin = requesting_origin.ToString();
  const bool is_secure =
      origin.rfind("https://", 0) == 0 ||
      origin.rfind("http://localhost", 0) == 0 ||
      origin.rfind("http://127.0.0.1", 0) == 0;
  if (!is_secure) {
    callback->Cancel();
    return true;
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    NSAlert* alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = @"Allow Camera / Microphone Access?";
    alert.informativeText = [NSString
        stringWithFormat:@"%s wants to use your media devices in Arko.",
                         origin.c_str()];
    [alert addButtonWithTitle:@"Allow"];
    [alert addButtonWithTitle:@"Block"];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
      callback->Continue(requested_permissions);
    } else {
      callback->Cancel();
    }
  });
  return true;
}

bool ArkoSurfaceClient::OnShowPermissionPrompt(
    CefRefPtr<CefBrowser> /*browser*/,
    uint64_t /*prompt_id*/,
    const CefString& requesting_origin,
    uint32_t /*requested_permissions*/,
    CefRefPtr<CefPermissionPromptCallback> callback) {
  CEF_REQUIRE_UI_THREAD();
  if (owner_ && owner_->is_shadow_agent) {
    callback->Continue(CEF_PERMISSION_RESULT_DENY);
    return true;
  }
  const std::string origin = requesting_origin.ToString();
  dispatch_async(dispatch_get_main_queue(), ^{
    NSAlert* alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = @"Allow Site Permission?";
    alert.informativeText = [NSString
        stringWithFormat:@"%s is requesting browser permissions.",
                         origin.c_str()];
    [alert addButtonWithTitle:@"Allow"];
    [alert addButtonWithTitle:@"Deny"];
    callback->Continue([alert runModal] == NSAlertFirstButtonReturn
                           ? CEF_PERMISSION_RESULT_ACCEPT
                           : CEF_PERMISSION_RESULT_DENY);
  });
  return true;
}

void ArkoSurfaceClient::OnLoadingStateChange(CefRefPtr<CefBrowser> /*browser*/,
                                             bool isLoading,
                                             bool canGoBack,
                                             bool canGoForward) {
  CEF_REQUIRE_UI_THREAD();
  SetLoadingCounted(isLoading);
  if (!owner_ || owner_->tab_id.empty() || !g_callbacks.on_loading_state) return;
  const std::string tid = owner_->tab_id;
  const double prog = isLoading ? 0.10 : 1.0;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_loading_state) {
      g_callbacks.on_loading_state(g_callbacks.context, tid.c_str(), isLoading,
                                   prog, canGoBack, canGoForward);
    }
  });
}

void ArkoSurfaceClient::InjectBootstrapIntoIsolatedWorld() {
  if (!owner_ || !browser_ || owner_->bootstrap_script.empty()) return;
  // Strictly evaluated inside `arko_isolated` (`isolated_world = true`) — zero Main-World exposure!
  EvaluateJsViaCdpAsync(0, owner_->bootstrap_script, true, true);
}

void ArkoSurfaceClient::OnLoadEnd(CefRefPtr<CefBrowser> /*browser*/,
                                  CefRefPtr<CefFrame> frame,
                                  int /*httpStatusCode*/) {
  CEF_REQUIRE_UI_THREAD();
  if (frame && frame->IsMain()) {
    if (browser_) {
      if (auto host = browser_->GetHost()) {
        EnsureIsolatedBridgeAttached(host);
      }
    }
    // `Page.addScriptToEvaluateOnNewDocument` (`runImmediately: YES`) already compiles & runs
    // the isolated bootstrap script automatically on document creation; only evaluate manually
    // as a fallback if `arko_isolated` hasn't reported an execution context ID yet,
    // otherwise flush any queued early page-meta messages.
    if (isolated_context_id_ == 0) {
      InjectBootstrapIntoIsolatedWorld();
    } else {
      EvaluateJsViaCdpAsync(
          0,
          "globalThis.$arko && globalThis.$arko.flushPendingHostMessages && globalThis.$arko.flushPendingHostMessages();",
          true, true);
    }
  }
}

bool ArkoSurfaceClient::OnBeforeDownload(
    CefRefPtr<CefBrowser> /*browser*/,
    CefRefPtr<CefDownloadItem> download_item,
    const CefString& suggested_name,
    CefRefPtr<CefBeforeDownloadCallback> callback) {
  CEF_REQUIRE_UI_THREAD();
  const std::string dest_path = UniqueDownloadPath(suggested_name.ToString());
  const uint32_t dl_num = download_item->GetId();
  download_paths_[dl_num] = dest_path;
  callback->Continue(dest_path, false);

  if (g_callbacks.on_download_update) {
    const std::string dl_id = "cef-dl-" + std::to_string(dl_num);
    const std::string file_name =
        std::filesystem::path(dest_path).filename().string();
    const int64_t total = std::max<int64_t>(0, download_item->GetTotalBytes());
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_callbacks.on_download_update) {
        g_callbacks.on_download_update(g_callbacks.context, dl_id.c_str(),
                                       file_name.c_str(), dest_path.c_str(), 0,
                                       total, false, false);
      }
    });
  }
  return true;
}

void ArkoSurfaceClient::OnDownloadUpdated(
    CefRefPtr<CefBrowser> /*browser*/,
    CefRefPtr<CefDownloadItem> download_item,
    CefRefPtr<CefDownloadItemCallback> callback) {
  CEF_REQUIRE_UI_THREAD();
  if (!download_item || !download_item->IsValid() ||
      !g_callbacks.on_download_update) {
    return;
  }
  const uint32_t dl_num = download_item->GetId();
  const std::string dl_id = "cef-dl-" + std::to_string(dl_num);
  std::string full_path = download_item->GetFullPath().ToString();
  if (full_path.empty()) {
    auto it = download_paths_.find(dl_num);
    if (it != download_paths_.end()) full_path = it->second;
  }
  std::string file_name =
      full_path.empty()
          ? download_item->GetSuggestedFileName().ToString()
          : std::filesystem::path(full_path).filename().string();
  if (file_name.empty()) file_name = "download";

  const int64_t received = std::max<int64_t>(0, download_item->GetReceivedBytes());
  const int64_t total = std::max<int64_t>(0, download_item->GetTotalBytes());
  const bool finished = download_item->IsComplete() ||
                        download_item->IsCanceled() ||
                        download_item->IsInterrupted();
  const bool failed = download_item->IsCanceled() || download_item->IsInterrupted();

  if (finished) {
    UnregisterActiveDownload(dl_id);
    download_paths_.erase(dl_num);
  } else if (callback) {
    RegisterActiveDownload(dl_id, callback);
  }

  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_download_update) {
      g_callbacks.on_download_update(g_callbacks.context, dl_id.c_str(),
                                     file_name.c_str(), full_path.c_str(),
                                     received, total, finished, failed);
    }
  });
}

void ArkoSurfaceClient::OnFindResult(CefRefPtr<CefBrowser> /*browser*/,
                                     int /*identifier*/,
                                     int count,
                                     const CefRect& /*selectionRect*/,
                                     int activeMatchOrdinal,
                                     bool finalUpdate) {
  CEF_REQUIRE_UI_THREAD();
  if (!owner_ || owner_->tab_id.empty() || !g_callbacks.on_find_result) return;
  const std::string tid = owner_->tab_id;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (g_callbacks.on_find_result) {
      g_callbacks.on_find_result(g_callbacks.context, tid.c_str(), count,
                                 activeMatchOrdinal, finalUpdate);
    }
  });
}

bool ArkoSurfaceClient::OnPreKeyEvent(CefRefPtr<CefBrowser> /*browser*/,
                                      const CefKeyEvent& event,
                                      CefEventHandle os_event,
                                      bool* /*is_keyboard_shortcut*/) {
  CEF_REQUIRE_UI_THREAD();
  if (!owner_ || owner_->is_shadow_agent || os_event == kNullEventHandle) {
    return false;
  }
  if (event.type != KEYEVENT_RAWKEYDOWN && event.type != KEYEVENT_KEYDOWN) {
    return false;
  }
  NSEvent* ns_event = CAST_CEF_EVENT_HANDLE_TO_NSEVENT(os_event);
  if (!ns_event || ns_event.type != NSEventTypeKeyDown) {
    return false;
  }

  const NSEventModifierFlags mods =
      ns_event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
  const bool has_cmd = (mods & NSEventModifierFlagCommand) != 0;
  const bool has_ctrl = (mods & NSEventModifierFlagControl) != 0;
  const bool has_opt = (mods & NSEventModifierFlagOption) != 0;
  const bool has_shift = (mods & NSEventModifierFlagShift) != 0;

  if (!has_cmd && !has_ctrl) {
    return false;
  }

  NSString* chars = [[ns_event charactersIgnoringModifiers] lowercaseString] ?: @"";
  // Preserve native Chromium web text editing shortcuts (`⌘C`, `⌘V`, `⌘X`, `⌘A`, `⌘Z`, `⇧⌘Z`, `⇧⌘V`, `⌥⇧⌘V`)
  if (has_cmd && !has_ctrl && !has_opt && !has_shift) {
    if ([chars isEqualToString:@"c"] || [chars isEqualToString:@"v"] ||
        [chars isEqualToString:@"x"] || [chars isEqualToString:@"a"] ||
        [chars isEqualToString:@"z"]) {
      return false;
    }
  }
  if (has_cmd && has_shift && !has_ctrl) {
    if ([chars isEqualToString:@"z"] || [chars isEqualToString:@"v"]) {
      return false;
    }
  }

  if ([NSThread isMainThread] && [NSApp mainMenu]) {
    if ([[NSApp mainMenu] performKeyEquivalent:ns_event]) {
      return true;
    }
  }
  return false;
}

bool ArkoSurfaceClient::OnChromeCommand(
    CefRefPtr<CefBrowser> /*browser*/,
    int command_id,
    cef_window_open_disposition_t /*disposition*/) {
  CEF_REQUIRE_UI_THREAD();
  const char* host_cmd = nullptr;
  switch (command_id) {
    case IDC_NEW_TAB:
      host_cmd = "new-tab";
      break;
    case IDC_NEW_WINDOW:
      host_cmd = "new-window";
      break;
    case IDC_NEW_INCOGNITO_WINDOW:
      host_cmd = "new-incognito";
      break;
    case IDC_CLOSE_TAB:
    case IDC_CLOSE_WINDOW:
      host_cmd = "close-tab";
      break;
    case IDC_RESTORE_TAB:
      host_cmd = "reopen-closed-tab";
      break;
    case IDC_FOCUS_LOCATION:
      host_cmd = "focus-location";
      break;
    case IDC_FIND:
      host_cmd = "find";
      break;
    case IDC_FIND_NEXT:
      host_cmd = "find-next";
      break;
    case IDC_FIND_PREVIOUS:
      host_cmd = "find-prev";
      break;
    case IDC_SHOW_HISTORY:
    case IDC_SHOW_BOOKMARK_MANAGER:
    case IDC_SHOW_DOWNLOADS:
      host_cmd = "open-library";
      break;
    case IDC_BOOKMARK_THIS_TAB:
      host_cmd = "bookmark-tab";
      break;
    case IDC_OPTIONS:
      host_cmd = "open-settings";
      break;
    default:
      break;
  }
  if (host_cmd != nullptr) {
    if (owner_ && !owner_->tab_id.empty() && g_callbacks.on_page_bridge_message) {
      const std::string tid = owner_->tab_id;
      const std::string payload =
          std::string("{\"type\":\"host-command\",\"command\":\"") + host_cmd + "\"}";
      dispatch_async(dispatch_get_main_queue(), ^{
        if (g_callbacks.on_page_bridge_message) {
          g_callbacks.on_page_bridge_message(g_callbacks.context, tid.c_str(),
                                             payload.c_str());
        }
      });
    }
    return true;
  }
  return false;
}

void TeardownMountedSurfaceBrowser(ArkoCefSurfaceOpaque* surface) {
  if (!surface) return;
  RemoveFromMruWarmHiddenRing(surface);
  surface->visibility_generation++;
  if (surface->chrome_window_delegate) {
    surface->chrome_window_delegate->DetachContainer();
    surface->chrome_window_delegate = nullptr;
  }
  if (surface->container_view) {
    [surface->container_view detachEmbeddedChromeWindow];
  }
  if (surface->client) {
    surface->client->DetachOwner();
    surface->client = nullptr;
  }
  if (surface->chrome_window) {
    surface->chrome_window->Close();
    surface->chrome_window = nullptr;
  }
  surface->chrome_browser_view = nullptr;
}

void MountPureChromeSurfaceBrowser(ArkoCefSurfaceOpaque* surf,
                                   const std::string& start_url) {
  TeardownMountedSurfaceBrowser(surf);
  surf->initial_start_url = start_url;
  surf->client = new ArkoSurfaceClient(surf);

  if (surf->container_view) {
    ArkoCefSurfaceOpaque* raw_surf = surf;
    surf->container_view.onVisibilityChanged = ^(BOOL visible) {
      auto live_it =
          std::find(g_live_surfaces.begin(), g_live_surfaces.end(), raw_surf);
      if (live_it == g_live_surfaces.end()) return;
      HandleMruSurfaceVisibilityChange(raw_surf, visible ? true : false);
    };
  }

  CefBrowserSettings browser_settings;
  browser_settings.background_color =
      surf->is_dark ? CefColorSetARGB(255, 17, 17, 19)
                    : CefColorSetARGB(255, 255, 255, 255);

  CefRefPtr<CefRequestContext> req_ctx = AcquirePartitionContext(surf->partition_id);
  CefRefPtr<ArkoChromeBrowserViewDelegate> view_delegate =
      new ArkoChromeBrowserViewDelegate(false);
  CefRefPtr<CefBrowserView> browser_view = CefBrowserView::CreateBrowserView(
      surf->client, start_url, browser_settings, nullptr, req_ctx, view_delegate);
  if (browser_view) {
    surf->chrome_browser_view = browser_view;
    CefRefPtr<ArkoEmbeddedChromeWindowDelegate> win_delegate =
        new ArkoEmbeddedChromeWindowDelegate(
            browser_view, surf->container_view, surf->is_shadow_agent);
    surf->chrome_window_delegate = win_delegate;
    surf->chrome_window = CefWindow::CreateTopLevelWindow(win_delegate);
  }
}

}  // namespace

namespace arko_cef_internal {

void DestroyAllLiveSurfaces() {
  auto copy = g_live_surfaces;
  for (ArkoCefSurfaceOpaque* surf : copy) {
    arko_cef_surface_destroy(surf);
  }
  g_live_surfaces.clear();
}

bool HasAnyLoadingLiveSurface() {
  return g_loading_surface_count.load(std::memory_order_relaxed) > 0;
}

}  // namespace arko_cef_internal

extern "C" {

using namespace arko_cef_internal;

const char* arko_cef_surface_runtime_style(ArkoCefSurfaceRef surface) {
  if (!surface) return "none";
  return surface->is_shadow_agent ? "chrome_shadow" : "chrome";
}

ArkoCefSurfaceRef arko_cef_surface_create_ex(const char* tab_id,
                                             const char* partition_id,
                                             const char* initial_url,
                                             const char* bootstrap_isolated_script,
                                             bool is_dark,
                                             bool is_shadow_agent) {
  if (!g_cef_initialized.load(std::memory_order_acquire)) {
    return nullptr;
  }

  auto* surf = new ArkoCefSurfaceOpaque();
  surf->tab_id = tab_id ? tab_id : "";
  surf->partition_id = partition_id ? partition_id : "persist:default";
  surf->bootstrap_script =
      bootstrap_isolated_script ? bootstrap_isolated_script : "";
  surf->is_dark = is_dark;
  surf->is_shadow_agent = is_shadow_agent;
  if (!is_shadow_agent) {
    surf->container_view = [[ArkoCefContainerView alloc]
        initWithFrame:NSMakeRect(0, 0, 1200, 800)
               isDark:is_dark];
  }

  const std::string start_url =
      (initial_url && *initial_url != '\0') ? initial_url : "about:blank";
  MountPureChromeSurfaceBrowser(surf, start_url);

  g_live_surfaces.push_back(surf);
  ScheduleMessagePumpWorkOnMainRunLoop(0);
  return surf;
}

ArkoCefSurfaceRef arko_cef_surface_create(const char* tab_id,
                                          const char* partition_id,
                                          const char* initial_url,
                                          const char* bootstrap_isolated_script,
                                          bool is_dark) {
  const bool auto_shadow = (tab_id && std::strncmp(tab_id, "shadow-", 7) == 0);
  return arko_cef_surface_create_ex(tab_id, partition_id, initial_url,
                                    bootstrap_isolated_script, is_dark,
                                    auto_shadow);
}

void arko_cef_surface_rebind_tab_id(ArkoCefSurfaceRef surface,
                                    const char* new_tab_id) {
  if (!surface) return;
  surface->tab_id = new_tab_id ? new_tab_id : "";
}

void arko_cef_surface_set_bootstrap_script(ArkoCefSurfaceRef surface,
                                           const char* script) {
  if (!surface) return;
  const std::string next_script = script ? script : "";
  if (surface->bootstrap_script == next_script) {
    return;
  }
  surface->bootstrap_script = next_script;
  if (surface->client) {
    surface->client->RefreshIsolatedBootstrapRegistration();
  }
}

void arko_cef_surface_set_dark_theme(ArkoCefSurfaceRef surface, bool is_dark) {
  if (!surface) return;
  surface->is_dark = is_dark;
  if (surface->container_view) {
    surface->container_view.isDarkTheme = is_dark ? YES : NO;
  }
}

void* arko_cef_surface_get_nsview(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->container_view) return nullptr;
  return (__bridge void*)surface->container_view;
}

void arko_cef_surface_sync_geometry(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->container_view) return;
  [surface->container_view syncEmbeddedChromeWindow];
}

void arko_cef_surface_load_url(ArkoCefSurfaceRef surface, const char* url) {
  if (!surface || !url || *url == '\0') return;
  if (surface->client) {
    if (auto browser = surface->client->browser()) {
      if (auto main_frame = browser->GetMainFrame()) {
        main_frame->LoadURL(url);
        return;
      }
    }
  }
  surface->pending_url = url;
}

void arko_cef_surface_go_back(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->client) return;
  if (auto browser = surface->client->browser()) {
    if (browser->CanGoBack()) browser->GoBack();
  }
}

void arko_cef_surface_go_forward(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->client) return;
  if (auto browser = surface->client->browser()) {
    if (browser->CanGoForward()) browser->GoForward();
  }
}

void arko_cef_surface_reload(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->client) return;
  if (auto browser = surface->client->browser()) {
    browser->Reload();
  }
}

void arko_cef_surface_stop_loading(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->client) return;
  if (auto browser = surface->client->browser()) {
    browser->StopLoad();
  }
}

void arko_cef_surface_focus(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->client || surface->is_shadow_agent) return;
  if (NSApp.isActive && surface->container_view) {
    NSWindow* childWin = surface->container_view.hostedChromeWindow;
    if (childWin && childWin.isVisible && !childWin.ignoresMouseEvents &&
        !childWin.isKeyWindow && childWin.canBecomeKeyWindow) {
      [childWin makeKeyWindow];
    }
  }
  if (auto browser = surface->client->browser()) {
    if (auto host = browser->GetHost()) {
      host->SetFocus(true);
      if (surface->chrome_browser_view) {
        surface->chrome_browser_view->RequestFocus();
      }
      return;
    }
  }
  surface->pending_focus = true;
}

void arko_cef_surface_set_audio_muted(ArkoCefSurfaceRef surface, bool muted) {
  if (!surface) return;
  surface->audio_muted = muted;
  if (surface->client) {
    if (auto browser = surface->client->browser()) {
      if (auto host = browser->GetHost()) {
        host->SetAudioMuted(muted || surface->is_shadow_agent);
      }
    }
  }
}

void arko_cef_surface_set_zoom_factor(ArkoCefSurfaceRef surface,
                                      double zoom_factor) {
  if (!surface) return;
  const double clamped = std::max(0.5, std::min(2.5, zoom_factor));
  surface->zoom_factor = clamped;
  if (surface->client) {
    if (auto browser = surface->client->browser()) {
      if (auto host = browser->GetHost()) {
        const double level = std::log(clamped) / std::log(1.2);
        host->SetZoomLevel(level);
      }
    }
  }
}

double arko_cef_surface_get_zoom_factor(ArkoCefSurfaceRef surface) {
  if (!surface) return 1.0;
  if (auto browser = surface->client ? surface->client->browser() : nullptr) {
    if (auto host = browser->GetHost()) {
      const double live_factor = std::pow(1.2, host->GetZoomLevel());
      if (std::isfinite(live_factor) && live_factor >= 0.25 && live_factor <= 5.0) {
        surface->zoom_factor = live_factor;
      }
    }
  }
  return surface->zoom_factor;
}

void arko_cef_surface_find(ArkoCefSurfaceRef surface,
                           const char* query,
                           bool forward,
                           bool find_next) {
  if (!surface || !surface->client || !query || *query == '\0') return;
  if (auto browser = surface->client->browser()) {
    if (auto host = browser->GetHost()) {
      host->Find(query, forward, false, find_next);
    }
  }
}

void arko_cef_surface_stop_finding(ArkoCefSurfaceRef surface,
                                   bool clear_selection) {
  if (!surface || !surface->client) return;
  if (auto browser = surface->client->browser()) {
    if (auto host = browser->GetHost()) {
      host->StopFinding(clear_selection);
    }
  }
}

void arko_cef_surface_print(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->client || surface->is_shadow_agent) return;
  if (auto browser = surface->client->browser()) {
    if (auto host = browser->GetHost()) {
      host->Print();
    }
  }
}

void arko_cef_surface_open_devtools(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->client) return;
  if (auto browser = surface->client->browser()) {
    if (auto host = browser->GetHost()) {
      CefWindowInfo win_info;
      CefBrowserSettings settings;
      CefRefPtr<CefClient> devtools_client = new ArkoExplicitStandaloneClient();
      host->ShowDevTools(win_info, devtools_client, settings, CefPoint());
    }
  }
}

void arko_cef_surface_eval_js_world_async(ArkoCefSurfaceRef surface,
                                          int64_t request_id,
                                          const char* js_code,
                                          bool isolated_world) {
  if (!surface || !surface->client || !js_code) {
    if (g_callbacks.on_js_eval_result) {
      g_callbacks.on_js_eval_result(g_callbacks.context, request_id, false,
                                    "Invalid surface");
    }
    return;
  }
  surface->client->EvaluateJsViaCdpAsync(request_id, js_code, false, isolated_world);
  ScheduleMessagePumpWorkOnMainRunLoop(0);
}

void arko_cef_surface_eval_js_async(ArkoCefSurfaceRef surface,
                                    int64_t request_id,
                                    const char* js_code) {
  arko_cef_surface_eval_js_world_async(surface, request_id, js_code, true);
}

void arko_cef_surface_execute_js(ArkoCefSurfaceRef surface,
                                 const char* js_code) {
  if (!surface || !js_code || *js_code == '\0') return;
  if (surface->client) {
    surface->client->EvaluateJsViaCdpAsync(0, js_code, true, true);
    ScheduleMessagePumpWorkOnMainRunLoop(0);
  }
}

void arko_cef_surface_capture_ax_snapshot_async(ArkoCefSurfaceRef surface,
                                                int64_t request_id) {
  if (!surface || !surface->client) {
    EmitAxSnapshotCallback(request_id, false, "{}");
    return;
  }
  surface->client->CaptureAxSnapshotAsync(request_id);
  ScheduleMessagePumpWorkOnMainRunLoop(0);
}

void arko_cef_surface_capture_screenshot_async(ArkoCefSurfaceRef surface,
                                               int64_t request_id) {
  if (!surface || !surface->client) {
    if (g_callbacks.on_screenshot_result) {
      g_callbacks.on_screenshot_result(g_callbacks.context, request_id, false, "");
    }
    return;
  }
  surface->client->CaptureScreenshotAsync(request_id);
  ScheduleMessagePumpWorkOnMainRunLoop(0);
}

char* arko_cef_surface_export_network_apis_json(ArkoCefSurfaceRef surface) {
  if (!surface || !surface->client || !surface->client->net_api_ring()) {
    return arko_cef_util::DuplicateCString("[]");
  }
  surface->client->EnsureNetworkCaptureEnabledIfPossible();
  return arko_net_ring_export_json(surface->client->net_api_ring());
}

void arko_cef_surface_execute_ax_action_async(ArkoCefSurfaceRef surface,
                                              int64_t request_id,
                                              const char* action,
                                              int32_t ref_id,
                                              const char* value_utf8,
                                              bool press_enter) {
  if (!surface || !surface->client || !action) {
    EmitAxActionCallback(request_id, false, "invalid_surface");
    return;
  }
  surface->client->ExecuteAxActionAsync(
      request_id, action, ref_id, value_utf8 ? value_utf8 : "", press_enter);
  ScheduleMessagePumpWorkOnMainRunLoop(0);
}

bool arko_cef_open_chrome_runtime_window(const char* url,
                                         const char* partition_id,
                                         const char* title_utf8,
                                         int32_t width,
                                         int32_t height,
                                         bool show_chrome_toolbar) {
  if (!g_cef_initialized.load(std::memory_order_acquire) || !url || *url == '\0') {
    return false;
  }
  CefRefPtr<CefRequestContext> req_ctx =
      AcquirePartitionContext(partition_id ? partition_id : "persist:default");
  CefBrowserSettings browser_settings;
  CefRefPtr<ArkoChromeBrowserViewDelegate> view_delegate =
      new ArkoChromeBrowserViewDelegate(show_chrome_toolbar);
  CefRefPtr<CefClient> explicit_client = new ArkoExplicitStandaloneClient();
  CefRefPtr<CefBrowserView> browser_view = CefBrowserView::CreateBrowserView(
      explicit_client, url, browser_settings, nullptr, req_ctx, view_delegate);
  if (!browser_view) {
    return false;
  }
  CefRefPtr<ArkoStandaloneChromeWindowDelegate> win_delegate =
      new ArkoStandaloneChromeWindowDelegate(
          browser_view, title_utf8 ? title_utf8 : "Arko Extensions", width, height);
  CefWindow::CreateTopLevelWindow(win_delegate);
  ScheduleMessagePumpWorkOnMainRunLoop(0);
  return true;
}

void arko_cef_surface_destroy(ArkoCefSurfaceRef surface) {
  if (!surface) return;
  auto it = std::find(g_live_surfaces.begin(), g_live_surfaces.end(), surface);
  if (it != g_live_surfaces.end()) {
    g_live_surfaces.erase(it);
  }
  TeardownMountedSurfaceBrowser(surface);
  if (surface->container_view) {
    [surface->container_view removeFromSuperview];
    surface->container_view = nil;
  }
  delete surface;
}

}  // extern "C"

#else  // !defined(ARKO_HAS_CEF_SDK)

extern "C" {

const char* arko_cef_surface_runtime_style(ArkoCefSurfaceRef) { return "none"; }
ArkoCefSurfaceRef arko_cef_surface_create_ex(const char*, const char*, const char*, const char*, bool, bool) { return nullptr; }
ArkoCefSurfaceRef arko_cef_surface_create(const char*, const char*, const char*, const char*, bool) { return nullptr; }
void arko_cef_surface_rebind_tab_id(ArkoCefSurfaceRef, const char*) {}
void arko_cef_surface_set_bootstrap_script(ArkoCefSurfaceRef, const char*) {}
void arko_cef_surface_set_dark_theme(ArkoCefSurfaceRef, bool) {}
void* arko_cef_surface_get_nsview(ArkoCefSurfaceRef) { return nullptr; }
void arko_cef_surface_sync_geometry(ArkoCefSurfaceRef) {}
void arko_cef_surface_load_url(ArkoCefSurfaceRef, const char*) {}
void arko_cef_surface_go_back(ArkoCefSurfaceRef) {}
void arko_cef_surface_go_forward(ArkoCefSurfaceRef) {}
void arko_cef_surface_reload(ArkoCefSurfaceRef) {}
void arko_cef_surface_stop_loading(ArkoCefSurfaceRef) {}
void arko_cef_surface_focus(ArkoCefSurfaceRef) {}
void arko_cef_surface_set_audio_muted(ArkoCefSurfaceRef, bool) {}
void arko_cef_surface_set_zoom_factor(ArkoCefSurfaceRef, double) {}
double arko_cef_surface_get_zoom_factor(ArkoCefSurfaceRef) { return 1.0; }
void arko_cef_surface_find(ArkoCefSurfaceRef, const char*, bool, bool) {}
void arko_cef_surface_stop_finding(ArkoCefSurfaceRef, bool) {}
void arko_cef_surface_print(ArkoCefSurfaceRef) {}
void arko_cef_surface_open_devtools(ArkoCefSurfaceRef) {}
void arko_cef_surface_eval_js_world_async(ArkoCefSurfaceRef, int64_t, const char*, bool) {}
void arko_cef_surface_eval_js_async(ArkoCefSurfaceRef, int64_t, const char*) {}
void arko_cef_surface_execute_js(ArkoCefSurfaceRef, const char*) {}
void arko_cef_surface_capture_ax_snapshot_async(ArkoCefSurfaceRef, int64_t) {}
void arko_cef_surface_capture_screenshot_async(ArkoCefSurfaceRef, int64_t) {}
char* arko_cef_surface_export_network_apis_json(ArkoCefSurfaceRef) {
  return arko_cef_util::DuplicateCString("[]");
}
void arko_cef_surface_execute_ax_action_async(ArkoCefSurfaceRef, int64_t, const char*, int32_t, const char*, bool) {}
bool arko_cef_open_chrome_runtime_window(const char*, const char*, const char*, int32_t, int32_t, bool) { return false; }
void arko_cef_surface_destroy(ArkoCefSurfaceRef) {}

}  // extern "C"

#endif  // defined(ARKO_HAS_CEF_SDK)
