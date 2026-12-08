#include "arko/core/ac_seams.h"

#import <AppKit/AppKit.h>

#include <memory>

#include "base/functional/callback.h"
#include "chrome/browser/arko/ac_cli_visible_tabs.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser.h"
#include "chrome/browser/ui/browser_window.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/desktop_browser_window_capabilities.h"
#include "components/permissions/chooser_controller.h"
#include "components/sessions/content/content_live_tab.h"
#include "components/sessions/core/live_tab.h"
#include "components/sessions/core/session_id.h"
#include "components/tabs/public/tab_interface.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/extension_install_prompt_client.h"
#include "extensions/common/extension_id.h"
#include "arko/core/ac_hooks.h"
#include "arko/core/ac_browser.h"
#include "arko/core/ac_cast_dialog.h"
#include "arko/core/ac_browser_window.h"
#include "arko/core/ac_desktop_capture.h"
#include "arko/core/ac_device_chooser.h"
#include "arko/core/ac_discard_veto.h"
#include "arko/core/ac_engine_counts.h"
#include "arko/core/ac_extension_shortcuts.h"
#include "arko/core/ac_extension_view.h"
#include "arko/core/ac_host_visibility.h"
#include "arko/core/ac_installed_bubble.h"
#include "arko/core/ac_launch_switches.h"
#include "arko/core/ac_main_delegate.h"
#include "arko/core/ac_profile_acquired.h"
#include "arko/core/ac_session_ending.h"
#include "arko/core/ac_windowless_page.h"
#include "ui/base/cocoa/drag_permission.h"
#import "arko/core/arkocore_api_internal.h"
#import "arko/core/arkocore_internal.h"

namespace arkocore {

namespace {

bool HandlePasswordBubble(content::WebContents* web_contents) {
  WindowHost* host = WindowHost::ForContents(web_contents);
  return host && host->OfferPasswordSave(web_contents);
}

bool HandleExtensionSidePanel(BrowserWindowInterface* browser_window,
                              content::WebContents* web_contents,
                              const extensions::ExtensionId& extension_id,
                              bool open) {
  content::WebContents* contents = web_contents;
  if (!contents && browser_window && browser_window->GetActiveTabInterface()) {
    contents = browser_window->GetActiveTabInterface()->GetContents();
  }
  if (!WindowHost::ForContents(contents)) {
    return false;
  }
  return HostExtensionSidePanel(contents, extension_id, open);
}

bool LiveTabSkipsRestore(sessions::LiveTab* live_tab, SessionID* source) {
  if (live_tab &&
      InAutomationWindow(
          &static_cast<sessions::ContentLiveTab*>(live_tab)->GetWebContents())) {
    return true;
  }
  int32_t source_id = 0;
  if (!live_tab || !IsTemporaryTabId(live_tab->GetSessionID().id(), &source_id)) {
    return false;
  }
  if (source && source_id > 0) {
    *source = SessionID::FromSerializedValue(source_id);
  }
  return true;
}

bool OmitsFromSessionService(const BrowserWindowInterface* browser) {
  return ACBrowserWindow::IsOurs(browser);
}

bool IsHiddenFromExtensions(const BrowserWindowInterface* browser) {
  WindowHost* host = WindowHost::ForBrowser(browser);
  return host && host->internal();
}

bool KeepsWindowWithoutTabs(const BrowserWindowInterface* browser) {
  WindowHost* host = WindowHost::ForBrowser(browser);
  return host && browser->GetProfile()->IsOffTheRecord() && !host->closing() &&
         !browser_shutdown::IsTryingToQuit();
}

std::unique_ptr<BrowserWebContentsDelegate> CreateWebContentsDelegate(
    BrowserWindowInterface* browser,
    ExclusiveAccessManager& exclusive_access_manager,
    chrome::BrowserCommandController& command_controller,
    UnloadController& unload_controller,
    web_app::AppBrowserController* app_browser_controller,
    BrowserWindow& window,
    DesktopBrowserWindowCapabilities& capabilities,
    BrowserUiController& browser_ui_controller) {
  ACBrowserWindow* ours = ACBrowserWindow::FromWindow(&window);
  if (!ours) {
    return nullptr;
  }
  ours->Register(browser);
  return std::make_unique<ACWebContentsDelegate>(
      browser, exclusive_access_manager, command_controller, unload_controller,
      app_browser_controller, window, capabilities, browser_ui_controller,
      ours->host_weak());
}

const char* BrowserTypeName(const BrowserWindowInterface* browser) {
  if (DesktopBrowserWindowCapabilities::IsDocumentPictureInPicture(browser)) {
    return "picture_in_picture";
  }
  switch (browser->GetType()) {
    case BrowserWindowInterface::TYPE_NORMAL:
      return "normal";
    case BrowserWindowInterface::TYPE_POPUP:
      return "popup";
    case BrowserWindowInterface::TYPE_DEVTOOLS:
      return "devtools";
    case BrowserWindowInterface::TYPE_FLOATING:
      return "floating";
    default:
      return "app";
  }
}

BrowserWindow* WindowForChromeBrowser(Browser* browser) {
  if (ACBrowserWindow::IsOurs(browser) ||
      DesktopBrowserWindowCapabilities::IsDocumentPictureInPicture(browser)) {
    return nullptr;
  }
  ArkoCoreWindow* window = [g_delegate
      engineWindowForNewBrowserOfProfile:[ArkoCoreProfile
                                             wrapperFor:browser->GetProfile()]
                                    type:@(BrowserTypeName(browser))];
  WindowHost* host = window.host;
  return host ? host->HostChromeBrowser(browser) : nullptr;
}

bool IsReservedAccelerator(const ui::Accelerator& accelerator) {
  NSEvent* event = NSApp.currentEvent;
  return event.type == NSEventTypeKeyDown &&
         ExtensionShortcuts::AcceleratorFor(event) == accelerator &&
         [g_delegate engineIsReservedKeyEvent:event];
}

bool IsHistoryEligible(content::WebContents* contents) {
  WindowHost* host = WindowHost::ForContents(contents);
  return !host || !host->internal();
}

void DevToolsDockChanged(BrowserWindowInterface* browser,
                         content::WebContents* inspected,
                         content::WebContents* devtools) {
  if (WindowHost* host = WindowHost::ForBrowser(browser)) {
    host->DevToolsDockChanged(inspected, devtools);
  }
}

}

void InstallChromeHooks() {
  g_arko_profile_acquired = &OnProfileAcquired;
  g_arko_session_ending = &OnSessionEnding;
  g_arko_browser_window_factory = &WindowForChromeBrowser;
  g_arko_reserved_accelerator = &IsReservedAccelerator;
  g_arko_reserved_global_accelerator = &IsReservedGlobalAccelerator;
  g_arko_global_shortcuts_resumed = &GlobalShortcutsResumed;
  g_arko_history_eligible = &IsHistoryEligible;
  InstallRuleMatchedHook();
  InstallExtensionInstalledHook();
  InstallActionPopupHook();
  g_arko_password_bubble = &HandlePasswordBubble;
  g_arko_extension_install_prompt = &HostExtensionInstallPrompt;
  g_arko_device_chooser = &HandleDeviceChooser;
  g_arko_media_access_request = &AnswerNativeDisplayCapture;
  g_arko_wants_cast_dialog = &WantsCastDialog;
  g_arko_cast_dialog = &HandleCastDialog;
  g_arko_extension_side_panel = &HandleExtensionSidePanel;
  g_arko_hidden_from_extensions = &IsHiddenFromExtensions;
  g_arko_keeps_window_without_tabs = &KeepsWindowWithoutTabs;
  g_arko_devtools_dock_changed = &DevToolsDockChanged;
  g_arko_create_web_contents_delegate = &CreateWebContentsDelegate;
  g_arko_initial_main_document_accessed = &InitialMainDocumentAccessed;
  g_arko_live_tab_skips_restore = &LiveTabSkipsRestore;
  g_arko_omits_from_session_service = &OmitsFromSessionService;
  g_arko_viewless_browsers = true;
  InstallWindowlessPageGeometry();
  InstallDiscardVeto();
  InstallEngineCounts();
  arko::InstallCliVisibleTabs();
  if (TestFlag("nativeDragRefused")) {
    ui::ArkoRefuseDragSessionInitiation();
  }
}

}
