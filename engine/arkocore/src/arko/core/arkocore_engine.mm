#import "arko/core/public/ArkoCore.h"

#include <memory>
#include <sstream>
#include <string>
#include <vector>

#include "base/cancelable_callback.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/scoped_observation.h"
#include "base/path_service.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/common/chrome_paths.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "chrome/browser/apps/platform_apps/shortcut_manager.h"
#include "chrome/browser/arko/ac_cli_tab_interceptors.h"
#include "chrome/browser/arko/ac_engine.h"
#include "chrome/browser/arko/ac_tab_restore.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/delete_profile_helper.h"
#include "chrome/browser/profiles/nuke_profile_directory_utils.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_destroyer.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_manager_observer.h"
#include "chrome/browser/profiles/profile_metrics.h"
#include "chrome/browser/ui/browser.h"
#include "chrome/browser/ui/browser_window.h"
#include "chrome/browser/webauthn/chrome_authenticator_request_delegate_mac.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/keep_alive_registry/keep_alive_registry.h"
#include "components/prefs/pref_service.h"
#include "components/version_info/version_info.h"
#include "content/public/browser/browser_thread.h"
#include "arko/core/ac_browser.h"
#include "arko/core/ac_browser_window.h"
#include "arko/core/ac_cast_dialog.h"
#include "arko/core/ac_content_hooks.h"
#include "arko/core/ac_desktop_capture.h"
#include "arko/core/ac_device_chooser.h"
#include "arko/core/ac_extension_shortcuts.h"
#include "arko/core/ac_extension_view.h"
#include "arko/core/ac_external_apps.h"
#include "arko/core/ac_hooks.h"
#include "arko/core/ac_host_visibility.h"
#include "arko/core/ac_lifetime.h"
#include "arko/core/ac_main_delegate.h"
#include "arko/core/ac_page_script.h"
#include "arko/core/ac_permissions.h"
#include "arko/core/ac_picture_in_picture.h"
#include "arko/core/ac_video_upscaling.h"
#import "arko/core/arkocore_api_internal.h"
#import "arko/core/arkocore_internal.h"

extern "C" int ChromeMain(int argc, const char** argv);

namespace arkocore {

id<ArkoCoreEngineDelegate> __strong g_delegate;
ArkoCoreEngine* __strong g_engine;

NSString* NS(const std::string& s) {
  return base::SysUTF8ToNSString(s);
}

NSString* NS(const std::u16string& s) {
  return base::SysUTF16ToNSString(s);
}

}

using arkocore::g_delegate;

@protocol ArkoCoreSessionEnding <NSObject>
@optional
- (void)engineSessionWillEnd;
- (void)engineShutdownWillBegin:(BOOL)sessionEnding;
@end
using arkocore::g_engine;
using arkocore::NS;

namespace {

class OffTheRecordRelease : public arko::ProfileState {
 public:
  using ProfileState::ProfileState;

  base::CancelableOnceClosure pending;

 private:
  void Release() override { pending.Cancel(); }
};

void ReleaseOffTheRecordProfile(base::WeakPtr<Profile> profile) {
  if (!profile || arkocore::IsProfileDying(profile.get()) ||
      !g_browser_process || g_browser_process->IsShuttingDown()) {
    return;
  }
  if (profile->IsPrimaryOTRProfileWithRegularParent() &&
      !profile->IsSystemProfile() &&
      !arko::UsesBrowserOwnedPrivateProfileLifetime(profile.get())) {
    ProfileDestroyer::DestroyOTRProfileWhenAppropriate(profile.get());
  }
}

void ApplyAutoPictureInPicture(Profile* profile) {
  HostContentSettingsMapFactory::GetForProfile(profile)->SetDefaultContentSetting(
      ContentSettingsType::AUTO_PICTURE_IN_PICTURE,
      g_arko_auto_picture_in_picture_off ? CONTENT_SETTING_BLOCK : CONTENT_SETTING_ALLOW);
}

void PrepareProfilePrefs(Profile* profile) {
  if (!profile || profile->IsOffTheRecord()) {
    return;
  }
  PrefService* prefs = profile->GetPrefs();
  if (prefs->FindPreference("session.restore_on_startup")) {
    prefs->SetInteger("session.restore_on_startup", 5);
  }
  if (prefs->FindPreference("download_bubble.partial_view_enabled")) {
    prefs->SetBoolean("download_bubble.partial_view_enabled", false);
  }
  ApplyAutoPictureInPicture(profile);
}

class ProfilePrefsApplier : public ProfileManagerObserver {
 public:
  explicit ProfilePrefsApplier(ProfileManager* manager) {
    observation_.Observe(manager);
  }
  void OnProfileAdded(Profile* profile) override { PrepareProfilePrefs(profile); }
  void OnProfileManagerDestroying() override { observation_.Reset(); }

 private:
  base::ScopedObservation<ProfileManager, ProfileManagerObserver> observation_{this};
};

void StartApplyingProfilePrefs() {
  ProfileManager* manager = g_browser_process->profile_manager();
  for (Profile* profile : manager->GetLoadedProfiles()) {
    PrepareProfilePrefs(profile);
  }
  static base::NoDestructor<ProfilePrefsApplier> applier(manager);
}

void NotifyShutdownWillBegin(BOOL session_ending) {
  id<ArkoCoreEngineDelegate> delegate = g_delegate;
  if ([delegate respondsToSelector:@selector(engineShutdownWillBegin:)]) {
    [(id<ArkoCoreSessionEnding>)delegate engineShutdownWillBegin:session_ending];
  }
}


}

namespace arkocore {

void OnEngineStarted() {
  StartApplyingProfilePrefs();
  arko::StartTabHistoryCleaner();
  arko::InstallCliTabInterceptors();
  InstallPermissionPrompts();
  StartMediaCaptureObserver();
  InstallExternalAppPrompts();
  StartPictureInPictureObserver();
  StartHostVisibility();
  StartVideoUpscaling();
  [g_delegate engineDidStart];
}

int OnProfileAcquired() {
  id<ArkoCoreEngineDelegate> delegate = g_delegate;
  if (![delegate respondsToSelector:@selector(engineDidAcquireProfileAtPath:)]) {
    return 0;
  }
  base::FilePath user_data_dir;
  if (!base::PathService::Get(chrome::DIR_USER_DATA, &user_data_dir)) {
    return 1;
  }
  return [delegate engineDidAcquireProfileAtPath:base::SysUTF8ToNSString(user_data_dir.value())];
}

void OnEngineShuttingDown() {
  NotifyShutdownWillBegin(NO);
  CloseAllExtensionViews();
  WindowHost::CloseBrowserlessWindows();
  [g_delegate engineWillShutDown];
}

void OnSessionEnding() {
  NotifyShutdownWillBegin(YES);
  CloseAllExtensionViews();
  id<ArkoCoreEngineDelegate> delegate = g_delegate;
  if ([delegate respondsToSelector:@selector(engineSessionWillEnd)]) {
    [(id<ArkoCoreSessionEnding>)delegate engineSessionWillEnd];
    return;
  }
  [delegate engineWillShutDown];
}

}

extern "C" __attribute__((visibility("default"))) int ArkoCoreMain(
    int argc,
    const char** argv) {
  return ChromeMain(argc, argv);
}

@implementation ArkoCoreEngine

+ (int)runWithArgc:(int)argc
              argv:(const char**)argv
          delegate:(id<ArkoCoreEngineDelegate>)delegate {
  bool is_browser = true;
  for (int i = 1; i < argc; ++i) {
    if (strncmp(argv[i], "--type=", 7) == 0) {
      is_browser = false;
    }
  }
  if (!is_browser) {
    return ChromeMain(argc, argv);
  }

  g_delegate = delegate;
  g_engine = [[ArkoCoreEngine alloc] init];
  AppShortcutManager::SuppressShortcutsForTesting();

  int rv = ChromeMain(argc, argv);
  g_delegate = nil;
  return rv;
}

+ (ArkoCoreEngine*)sharedEngine {
  return g_engine;
}

+ (BOOL)reportsProfileAcquisition {
  return YES;
}

- (ArkoCoreProfile*)defaultProfile {
  Profile* profile = ProfileManager::GetLastUsedProfileIfLoaded();
  return profile ? [ArkoCoreProfile wrapperFor:profile] : nil;
}

- (void)loadProfile:(NSString*)directoryName
         completion:(void (^)(ArkoCoreProfile*))completion {
  ProfileManager* manager = g_browser_process->profile_manager();
  base::FilePath path =
      manager->user_data_dir().Append(base::SysNSStringToUTF8(directoryName));
  if (Profile* dying = arkocore::DyingProfileAt(path)) {
    arkocore::WhenProfileGone(dying, base::BindOnce(^{
                              [self loadProfile:directoryName completion:completion];
                            }));
    return;
  }
  Profile* loaded = manager->GetProfileByPath(path);
  if (IsProfileDirectoryMarkedForDeletion(path) ||
      (loaded && arkocore::IsProfileDeleting(loaded))) {
    completion(nil);
    return;
  }
  ScopedICloudKeychainAnswerForPrefDefaults cached_passkey_default;
  manager->CreateProfileAsync(
      path, base::BindOnce(
                [](void (^completion)(ArkoCoreProfile*), Profile* profile) {
                  completion(profile && !arkocore::IsProfileDeleting(profile)
                                 ? [ArkoCoreProfile wrapperFor:profile]
                                 : nil);
                },
                completion));
}

- (void)quit {
  arkocore::QuitEngine();
}

- (NSString*)pageScript {
  const std::string& script = arkocore::GetPageScript();
  return script.empty() ? nil : NS(script);
}

- (void)setPageScript:(NSString*)pageScript {
  arkocore::SetPageScript(pageScript ? base::SysNSStringToUTF8(pageScript)
                                   : std::string());
}

+ (void)resolvePermission:(NSString*)requestId
                   result:(NSString*)result
                 remember:(BOOL)remember {
  arkocore::ResolvePermission(base::SysNSStringToUTF8(requestId),
                            base::SysNSStringToUTF8(result), remember);
}

+ (void)startCasting:(int)dialogId sink:(NSString*)sinkId mode:(int)castMode {
  arkocore::StartCasting(dialogId, base::SysNSStringToUTF8(sinkId), castMode);
}

+ (void)stopCasting:(int)dialogId route:(NSString*)routeId {
  arkocore::StopCasting(dialogId, base::SysNSStringToUTF8(routeId));
}

+ (void)reservedShortcutsChanged {
  arkocore::ReservedShortcutsChanged();
}

+ (void)setVideoUpscaling:(BOOL)enabled {
  arkocore::SetVideoUpscalingEnabled(enabled);
}

+ (void)setVideoUpscalingTestConditions:(NSDictionary<NSString*, NSNumber*>*)conditions {
  NSNumber* low_power = conditions[@"lowPower"];
  NSNumber* thermal = conditions[@"thermalPressure"];
  NSNumber* capturing = conditions[@"capturing"];
  arkocore::SetVideoUpscalingTestConditions(
      low_power ? std::optional<bool>(low_power.boolValue) : std::nullopt,
      thermal ? std::optional<bool>(thermal.boolValue) : std::nullopt,
      capturing ? std::optional<bool>(capturing.boolValue) : std::nullopt);
}

+ (NSDictionary<NSString*, id>*)videoUpscalingState {
  return arkocore::VideoUpscalingState();
}

+ (void)setPictureInPictureClosePausesVideo:(BOOL)pauses {
  g_arko_pip_close_pauses_video = pauses;
}

+ (void)setAutoPictureInPicture:(BOOL)enabled {
  g_arko_auto_picture_in_picture_off = !enabled;
  for (Profile* profile : g_browser_process->profile_manager()->GetLoadedProfiles()) {
    if (!profile->IsOffTheRecord()) {
      ApplyAutoPictureInPicture(profile);
    }
  }
}

+ (void)terminateCastRoute:(NSString*)routeId {
  arkocore::TerminateCastRoute(base::SysNSStringToUTF8(routeId));
}

+ (void)closeCastDialog:(int)dialogId {
  arkocore::CloseCastDialog(dialogId);
}

+ (void)selectDevice:(int)chooserId index:(int)index {
  arkocore::SelectDevice(chooserId, index);
}

+ (void)cancelDeviceChooser:(int)chooserId {
  arkocore::CancelDeviceChooser(chooserId);
}

+ (void)refreshDeviceChooser:(int)chooserId {
  arkocore::RefreshDeviceChooser(chooserId);
}

+ (void)openDeviceChooserSettings:(int)chooserId {
  arkocore::OpenDeviceChooserSettings(chooserId);
}

+ (void)resolveExtensionInstallPrompt:(NSString*)requestId accepted:(BOOL)accepted {
  arkocore::ResolveExtensionInstallPrompt(base::SysNSStringToUTF8(requestId), accepted);
}

- (void)deleteProfile:(ArkoCoreProfile*)profile completion:(void (^)(BOOL deleted))completion {
  Profile* chrome_profile = profile.chromeProfile;
  ProfileManager* manager = g_browser_process->profile_manager();
  if (!chrome_profile || !chrome_profile->IsRegularProfile() ||
      chrome_profile->GetPath() ==
          manager->user_data_dir().Append(ProfileManager::GetInitialProfileDir())) {
    if (completion) {
      completion(NO);
    }
    return;
  }
  arkocore::NoteProfileDeleting(chrome_profile);
  base::WeakPtr<Profile> weak = chrome_profile->GetWeakPtr();
  const base::FilePath path = chrome_profile->GetPath();
  manager->GetDeleteProfileHelper().MaybeScheduleProfileForDeletion(
      chrome_profile->GetPath(), base::DoNothing(),
      ProfileMetrics::DELETE_PROFILE_SETTINGS);
  if (weak) {
    manager->ClearFirstBrowserWindowKeepAlive(weak.get());
  }
  for (const base::TimeDelta delay : {base::Seconds(2), base::Seconds(10)}) {
    content::GetUIThreadTaskRunner({})->PostDelayedTask(
        FROM_HERE, base::BindOnce([](const base::FilePath& dir) {
          if (!IsProfileDirectoryMarkedForDeletion(dir) ||
              g_browser_process->profile_manager()->GetProfileByPath(dir)) {
            return;
          }
          base::ThreadPool::PostTask(
              FROM_HERE,
              {base::MayBlock(), base::TaskPriority::BEST_EFFORT,
               base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
              base::BindOnce(base::IgnoreResult(&base::DeletePathRecursively), dir));
        }, path),
        delay);
  }
  if (completion) {
    completion(YES);
  }
}

- (void)releaseProfile:(ArkoCoreProfile*)profile {
  Profile* chrome_profile = profile.chromeProfile;
  if (!chrome_profile || !chrome_profile->IsOffTheRecord()) {
    return;
  }
  auto& pending = arko::StateFor<OffTheRecordRelease>(chrome_profile).pending;
  pending.Reset(base::BindOnce(&ReleaseOffTheRecordProfile,
                              chrome_profile->GetWeakPtr()));
  content::GetUIThreadTaskRunner({})->PostNonNestableTask(FROM_HERE,
                                                       pending.callback());
}

+ (void)allowDesktopCapture:(NSString*)sourceId
                        tab:(ArkoCoreTab*)tab
                      frame:(NSString*)frameId
                     origin:(NSString*)origin
                      audio:(NSString*)audio {
  arkocore::AllowDesktopCapture(tab.contents, base::SysNSStringToUTF8(sourceId ?: @""),
                              base::SysNSStringToUTF8(frameId ?: @""),
                              base::SysNSStringToUTF8(origin ?: @""),
                              base::SysNSStringToUTF8(audio ?: @""));
}

+ (BOOL)pagesPickDisplayMedia {
  return arkocore::PagesPickDisplayMedia();
}

+ (void)setPagesPickDisplayMedia:(BOOL)pagesPick {
  arkocore::SetPagesPickDisplayMedia(pagesPick);
}

+ (NSDictionary<NSString*, NSNumber*>*)desktopCaptureAudio {
  return @{
    @"system" : @(arkocore::IsDesktopCaptureSystemAudioSupported()),
    @"application" : @(arkocore::IsDesktopCaptureApplicationAudioSupported()),
  };
}

+ (NSArray<NSDictionary*>*)testExternalLaunches {
  return arkocore::TestExternalLaunches();
}

+ (NSArray<NSDictionary*>*)testChooserEvents {
  return arkocore::TestChooserEvents();
}

+ (void)resolveExternalApp:(NSString*)requestId open:(BOOL)open remember:(BOOL)remember {
  arkocore::ResolveExternalApp(base::SysNSStringToUTF8(requestId), open, remember);
}

- (void)offTheRecordProfileFor:(ArkoCoreProfile*)profile
                    completion:(void (^)(ArkoCoreProfile*, NSString*))completion {
  Profile* original = profile.chromeProfile;
  if (!original || original->IsOffTheRecord()) {
    completion(nil, original ? @"not a regular profile" : @"the profile went");
    return;
  }
  Profile* current = original->GetPrimaryOTRProfile(false);
  if (current && arkocore::IsProfileDying(current)) {
    arkocore::WhenProfileGone(current, base::BindOnce(^{
                              [self offTheRecordProfileFor:profile completion:completion];
                            }));
    return;
  }
  if (current) {
    if (auto* release = arko::ExistingStateFor<OffTheRecordRelease>(current)) {
      release->pending.Cancel();
    }
  }
  ArkoCoreProfile* otr =
      [ArkoCoreProfile wrapperFor:original->GetPrimaryOTRProfile(true)];
  completion(otr, otr ? nil : @"Chrome is destroying it");
}

- (NSString*)keepAliveState {
  std::ostringstream out;
  out << *KeepAliveRegistry::GetInstance()
      << " trying_to_quit=" << browser_shutdown::IsTryingToQuit();
  return NS(out.str());
}

- (NSString*)pictureInPictureCloses {
  return NS(arkocore::PictureInPictureCloseRecord());
}

- (NSString*)chromiumVersion {
  return NS(std::string(version_info::GetVersionNumber()));
}

@end
