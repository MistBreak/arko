#import <AppKit/AppKit.h>

#define ARKOCORE_EXPORT __attribute__((visibility("default")))

NS_ASSUME_NONNULL_BEGIN

@class ArkoCoreEngine;
@class ArkoCoreProfile;
@class ArkoCoreTab;
@class ArkoCoreWindow;

@protocol ArkoCoreEngineDelegate <NSObject>
- (void)engineDidStart;
- (void)engineWillShutDown;
- (void)engineQuitCancelled;
- (nullable ArkoCoreWindow*)engineWindowForNewBrowserOfProfile:(ArkoCoreProfile*)profile
                                                        type:(NSString*)type;
- (void)engine:(ArkoCoreEngine*)engine
    permissionRequest:(NSDictionary<NSString*, id>*)request
                  tab:(ArkoCoreTab*)tab;
- (void)engine:(ArkoCoreEngine*)engine permissionRequestDismissed:(NSString*)requestId;
- (void)engine:(ArkoCoreEngine*)engine
    extensionSidePanel:(NSDictionary<NSString*, id>*)panel
                   tab:(ArkoCoreTab*)tab;
- (BOOL)engine:(ArkoCoreEngine*)engine
    extensionActionPopup:(NSDictionary<NSString*, id>*)popup
                     tab:(ArkoCoreTab*)tab;
- (BOOL)engine:(ArkoCoreEngine*)engine
    extensionActionShortcut:(NSDictionary<NSString*, id>*)shortcut
                        tab:(ArkoCoreTab*)tab;
- (BOOL)engineIsReservedKeyEvent:(NSEvent*)event;
- (BOOL)engineIsReservedKey:(NSString*)key
               unshiftedKey:(NSString*)unshiftedKey
                  modifiers:(NSEventModifierFlags)modifiers;
- (void)engine:(ArkoCoreEngine*)engine
    extensionInstallPrompt:(NSDictionary<NSString*, id>*)prompt
                   profile:(ArkoCoreProfile*)profile
                       tab:(nullable ArkoCoreTab*)tab;
- (void)engine:(ArkoCoreEngine*)engine
    extensionInstallFailed:(NSString*)message
                       tab:(nullable ArkoCoreTab*)tab;
- (void)engine:(ArkoCoreEngine*)engine
    deviceChooser:(NSDictionary<NSString*, id>*)chooser
              tab:(ArkoCoreTab*)tab;
- (void)engine:(ArkoCoreEngine*)engine
    castDialog:(NSDictionary<NSString*, id>*)dialog
           tab:(ArkoCoreTab*)tab;
- (void)engine:(ArkoCoreEngine*)engine
    castRoutes:(NSArray<NSDictionary<NSString*, NSString*>*>*)routes
       profile:(ArkoCoreProfile*)profile;
@optional
- (int)engineDidAcquireProfileAtPath:(NSString*)userDataDir;
@end

ARKOCORE_EXPORT
@interface ArkoCoreEngine : NSObject
+ (int)runWithArgc:(int)argc
              argv:(const char* _Nonnull* _Nonnull)argv
          delegate:(id<ArkoCoreEngineDelegate>)delegate;
@property(class, readonly, nullable) ArkoCoreEngine* sharedEngine;
@property(class, readonly) BOOL reportsProfileAcquisition;

@property(readonly) ArkoCoreProfile* defaultProfile;
- (void)loadProfile:(NSString*)directoryName
         completion:(void (^)(ArkoCoreProfile* _Nullable profile))completion;
- (void)quit;
@property(nonatomic, copy, nullable) NSString* pageScript;
+ (void)resolvePermission:(NSString*)requestId
                   result:(NSString*)result
                 remember:(BOOL)remember;
+ (void)resolveExtensionInstallPrompt:(NSString*)requestId accepted:(BOOL)accepted;
+ (void)startCasting:(int)dialogId sink:(NSString*)sinkId mode:(int)castMode;
+ (void)stopCasting:(int)dialogId route:(NSString*)routeId;
+ (void)closeCastDialog:(int)dialogId;
+ (void)terminateCastRoute:(NSString*)routeId;
+ (void)setAutoPictureInPicture:(BOOL)enabled;
+ (void)setPictureInPictureClosePausesVideo:(BOOL)pauses;
+ (void)setVideoUpscaling:(BOOL)enabled;
+ (void)setVideoUpscalingTestConditions:(NSDictionary<NSString*, NSNumber*>*)conditions;
@property(class, readonly) NSDictionary<NSString*, id>* videoUpscalingState;
+ (void)reservedShortcutsChanged;
+ (void)selectDevice:(int)chooserId index:(int)index;
+ (void)cancelDeviceChooser:(int)chooserId;
+ (void)refreshDeviceChooser:(int)chooserId;
+ (void)openDeviceChooserSettings:(int)chooserId;
- (void)deleteProfile:(ArkoCoreProfile*)profile
           completion:(nullable void (^)(BOOL deleted))completion;
- (void)releaseProfile:(ArkoCoreProfile*)profile;
+ (void)resolveExternalApp:(NSString*)requestId open:(BOOL)open remember:(BOOL)remember;
@property(class, readonly) NSArray<NSDictionary*>* testExternalLaunches;
@property(class, readonly) NSArray<NSDictionary*>* testChooserEvents;
+ (void)allowDesktopCapture:(NSString*)sourceId
                        tab:(ArkoCoreTab*)tab
                      frame:(nullable NSString*)frameId
                     origin:(nullable NSString*)origin
                      audio:(nullable NSString*)audio;
@property(class, readonly) NSDictionary<NSString*, NSNumber*>* desktopCaptureAudio;
@property(class) BOOL pagesPickDisplayMedia;
- (void)offTheRecordProfileFor:(ArkoCoreProfile*)profile
                    completion:(void (^)(ArkoCoreProfile* _Nullable offTheRecord,
                                         NSString* _Nullable error))completion;
@property(readonly) NSString* chromiumVersion;
@property(readonly) NSString* keepAliveState;
@property(readonly) NSString* pictureInPictureCloses;
@end

@interface ArkoCoreEngine (IdleProfiles)
- (nullable NSString*)sleepIdleProfile:(ArkoCoreProfile*)profile
                           hostedTabs:(NSArray<ArkoCoreTab*>*)tabs;
- (NSString*)unloadIdleProfile:(ArkoCoreProfile*)profile;
@end

@interface ArkoCoreEngine (CliHolds)
+ (NSInteger)holdTabsForCli:(NSArray<ArkoCoreTab*>*)tabs
                      until:(NSArray<NSNumber*>*)untilMs
                       live:(NSArray<NSNumber*>*)live
                     marked:(NSMutableIndexSet*)marked;
@end

@interface ArkoCoreEngine (Tracing)
+ (void)beginTracing:(void (^)(BOOL started))completion;
+ (void)endTracing:(BOOL)keep completion:(void (^)(NSString* _Nullable path))completion;
@property(class, readonly) BOOL isTracing;
@end

ARKOCORE_EXPORT
@interface ArkoCoreProfile : NSObject
@property(readonly) NSString* name;
@property(readonly) NSString* path;
@property(readonly) BOOL offTheRecord;
@property(readonly) BOOL destroyed;
- (nullable NSString*)loadComponentExtension:(NSString*)path;
- (void)unloadComponentExtension:(NSString*)extensionId;
- (void)warmSpareRenderer;
- (void)holdNavigationsUntilRulesetsOf:(NSString*)extensionId;
- (void)releaseNavigationHold:(NSString*)reason;
- (void)releaseNavigationHoldReady;
- (void)watchCastRoutes;
@property BOOL passwordsOffered;
@property BOOL addressesAutofilled;
@property BOOL cardsAutofilled;
@property BOOL preloadPages;
- (void)clearBrowsingData:(NSArray<NSString*>*)types
                    since:(nullable NSDate*)since
               completion:(nullable void (^)(void))completion;
@end

@interface ArkoCoreProfile (Icons)
- (void)fetchIcon:(NSString*)url
         maxBytes:(NSUInteger)maxBytes
       completion:(void (^)(NSData* _Nullable body))completion;
@end

typedef NS_ENUM(NSInteger, ArkoCoreAdoption) {
  ArkoCoreAdoptionRefused,
  ArkoCoreAdoptionAdopted,
  ArkoCoreAdoptionBusy,
};

@protocol ArkoCoreWindowDelegate <NSObject>
@optional
- (void)window:(ArkoCoreWindow*)window
    didInsertTab:(ArkoCoreTab*)tab
          opener:(nullable ArkoCoreTab*)opener
     disposition:(NSString*)disposition;
- (void)window:(ArkoCoreWindow*)window didRemoveTab:(ArkoCoreTab*)tab;
- (void)window:(ArkoCoreWindow*)window didActivateTab:(ArkoCoreTab*)tab;
- (void)window:(ArkoCoreWindow*)window
    devToolsDidChangeForTab:(ArkoCoreTab*)tab
                       view:(nullable NSView*)devToolsView;
- (void)window:(ArkoCoreWindow*)window
                    tab:(ArkoCoreTab*)tab
    didChangeFullscreen:(BOOL)fullscreen;
- (void)window:(ArkoCoreWindow*)window
    passwordPrompt:(NSDictionary<NSString*, id>*)prompt
            forTab:(ArkoCoreTab*)tab;
- (void)window:(ArkoCoreWindow*)window
    autofillPrompt:(NSDictionary<NSString*, id>*)prompt
            forTab:(ArkoCoreTab*)tab;
- (void)window:(ArkoCoreWindow*)window showRequestedActive:(BOOL)active;
- (BOOL)windowShouldClose:(ArkoCoreWindow*)window;
- (void)windowDidCancelClose:(ArkoCoreWindow*)window;
- (void)windowCanTakeTabs:(ArkoCoreWindow*)window;
- (void)window:(ArkoCoreWindow*)window
    confirmCloseWithDownloads:(int)count
                   completion:(void (^)(BOOL closeAnyway))completion;
- (BOOL)window:(ArkoCoreWindow*)window preHandleKeyEvent:(NSEvent*)event;
- (BOOL)window:(ArkoCoreWindow*)window handleKeyEvent:(NSEvent*)event;
@end

ARKOCORE_EXPORT
@interface ArkoCoreWindow : NSObject
+ (nullable NSView*)embeddedRootOfWindow:(NSWindow*)window;
+ (Class)contentViewClass;
+ (BOOL)isChromeFramelessWindow:(NSWindow*)window;
- (instancetype)initWithContentRect:(NSRect)rect;
@property(readonly) NSWindow* window;
@property(readonly) NSView* hostView;
@property(weak, nullable) id<ArkoCoreWindowDelegate> delegate;

- (ArkoCoreTab*)openTab:(NSString*)url
              profile:(ArkoCoreProfile*)profile
           foreground:(BOOL)foreground;
- (nullable ArkoCoreTab*)openExtensionView:(NSString*)url
                                 profile:(ArkoCoreProfile*)profile
                                    kind:(NSString*)kind;
@property(nonatomic, nullable) ArkoCoreProfile* activeProfile;
- (void)activateTab:(ArkoCoreTab*)tab;
- (NSArray<ArkoCoreTab*>*)tabsForProfile:(ArkoCoreProfile*)profile;
- (int)chromeWindowIdForProfile:(ArkoCoreProfile*)profile;
- (BOOL)executeChromeCommand:(int)commandId profile:(ArkoCoreProfile*)profile;
- (void)showInactive;
@property(nonatomic) BOOL actedFullScreen;
- (void)close;

- (void)prepareProfile:(ArkoCoreProfile*)profile;
- (ArkoCoreAdoption)adoptTab:(ArkoCoreTab*)tab;
- (ArkoCoreAdoption)canAdoptTab:(ArkoCoreTab*)tab;
- (nullable ArkoCoreTab*)restoreTab:(nullable NSString*)state
                          profile:(ArkoCoreProfile*)profile
                       foreground:(BOOL)foreground;
- (nullable ArkoCoreTab*)duplicateTab:(ArkoCoreTab*)source
                            profile:(ArkoCoreProfile*)profile
                         foreground:(BOOL)foreground;
- (void)placeTab:(ArkoCoreTab*)tab index:(int)index pinned:(BOOL)pinned;
@property(nonatomic) BOOL internal;
@property(nonatomic) BOOL automation;
@end

@interface ArkoCoreWindow (Picture)
+ (void)copyPictureOfChromeWindow:(NSWindow*)window
                       completion:(void (^)(CGImageRef _Nullable picture))completion;
@end

@protocol ArkoCoreTabDelegate <NSObject>
@optional
- (void)tabDidChangeTitle:(ArkoCoreTab*)tab;
- (void)tabDidChangeURL:(ArkoCoreTab*)tab;
- (void)tabDidChangeLoading:(ArkoCoreTab*)tab;
- (void)tabDidChangeProgress:(ArkoCoreTab*)tab;
- (void)tabDidChangeFavicon:(ArkoCoreTab*)tab;
- (void)tabDidChangeNavigationState:(ArkoCoreTab*)tab;
- (void)tab:(ArkoCoreTab*)tab didFindMatches:(int)count active:(int)active final:(BOOL)final;
- (void)tab:(ArkoCoreTab*)tab
    didReceivePageMessage:(NSString*)kind
                     json:(NSString*)json
                    frame:(NSString*)frameId
                     main:(BOOL)main
                   origin:(NSString*)origin;
- (void)tabWillClose:(ArkoCoreTab*)tab;
- (void)tab:(ArkoCoreTab*)tab rendererGone:(NSString*)status code:(int)code;
- (void)tab:(ArkoCoreTab*)tab didFailLoad:(NSString*)url code:(int)code description:(NSString*)text;
- (void)tab:(ArkoCoreTab*)tab didChangeStatusText:(NSString*)text;
- (void)tab:(ArkoCoreTab*)tab didRequestAppURL:(NSString*)url userGesture:(BOOL)userGesture;
- (void)tabDidChangeThemeColor:(ArkoCoreTab*)tab;
- (void)tabDidCommitDocument:(ArkoCoreTab*)tab;
- (void)tabDidGainFocus:(ArkoCoreTab*)tab;
- (void)tabDidChangeAudio:(ArkoCoreTab*)tab;
- (void)tabDidChangeSecurity:(ArkoCoreTab*)tab;
- (void)tabDidChangeZoom:(ArkoCoreTab*)tab;
- (void)tab:(ArkoCoreTab*)tab didBlockPopup:(NSDictionary<NSString*, NSString*>*)popup;
- (void)tab:(ArkoCoreTab*)tab preferredSizeDidChange:(NSSize)size;
- (void)tab:(ArkoCoreTab*)tab resizeAcknowledgedAfter:(double)milliseconds;
- (void)tab:(ArkoCoreTab*)tab externalAppRequest:(NSDictionary<NSString*, id>*)request;
- (void)tab:(ArkoCoreTab*)tab requestsActivation:(NSString*)reason;
- (void)tab:(ArkoCoreTab*)tab didChangePictureInPicture:(NSDictionary<NSString*, id>*)state;
- (void)tab:(ArkoCoreTab*)tab didShowAutofillSuggestions:(NSArray<NSDictionary<NSString*, NSString*>*>*)items;
- (void)tab:(ArkoCoreTab*)tab didBlockRequests:(int)count lastURL:(NSString*)url;
- (NSArray<NSDictionary<NSString*, NSString*>*>*)tab:(ArkoCoreTab*)tab
                         contextMenuItemsForSelection:(NSString*)text;
- (NSArray<NSDictionary<NSString*, NSString*>*>*)tab:(ArkoCoreTab*)tab
                              contextMenuItemsForPage:(NSString*)url;
- (void)tab:(ArkoCoreTab*)tab
    contextMenuCommand:(NSString*)itemId
                  text:(NSString*)selection
             modifiers:(NSDictionary<NSString*, NSNumber*>*)modifiers;
- (nullable NSString*)tab:(ArkoCoreTab*)tab linkToCopy:(NSString*)url;
- (void)tab:(ArkoCoreTab*)tab shareFromContextMenu:(NSDictionary<NSString*, id>*)share;
- (void)tab:(ArkoCoreTab*)tab didShowContextMenu:(NSArray<NSDictionary*>*)items;
- (nullable NSDictionary<NSString*, id>*)tab:(ArkoCoreTab*)tab
                              runContextMenu:(NSDictionary<NSString*, id>*)menu;
- (void)tab:(ArkoCoreTab*)tab navigationBecameDownload:(NSString*)url;
- (void)tabDidChangeDiscarded:(ArkoCoreTab*)tab;
- (void)tabBecameUnresponsive:(ArkoCoreTab*)tab;
- (void)tabBecameResponsive:(ArkoCoreTab*)tab;
- (void)tab:(ArkoCoreTab*)tab didChangeMediaAccess:(NSDictionary<NSString*, NSNumber*>*)access;
- (nullable NSArray<NSString*>*)tab:(ArkoCoreTab*)tab
                  answerFileChooser:(NSDictionary<NSString*, id>*)chooser;
@end

ARKOCORE_EXPORT
@interface ArkoCoreTab : NSObject
@property(readonly) NSView* view;
@property(readonly, weak) ArkoCoreProfile* profile;
@property(readonly) int tabId;
@property(readonly) NSString* url;
@property(readonly) NSString* title;
@property(readonly) BOOL loading;
@property(readonly) double progress;
@property(readonly, nullable) NSImage* favicon;
@property(readonly) BOOL canGoBack;
@property(readonly) BOOL canGoForward;
@property(readonly) BOOL closed;
@property(weak, nullable) id<ArkoCoreTabDelegate> delegate;

- (void)focus;
- (void)find:(NSString*)text forward:(BOOL)forward;
- (void)stopFinding;
- (void)close;
@property(readonly, nullable) NSDictionary<NSString*, id>* passwordPrompt;
- (void)resolvePasswordPrompt:(NSString*)action
                     username:(nullable NSString*)username
                     password:(nullable NSString*)password;
@property(readonly, nullable) NSDictionary<NSString*, id>* autofillPrompt;
- (void)resolveAutofillPrompt:(NSInteger)promptId action:(NSString*)action;

@property(readonly, nullable) NSString* faviconURL;
@property(readonly, nullable) NSString* themeColor;
@property(readonly) BOOL audible;
@property(nonatomic) BOOL muted;
@property(readonly) int browserId;
@property(readonly, nullable) NSString* committedOrigin;
@property(readonly, nullable) NSString* documentOrigin;
+ (nullable NSString*)originForURL:(NSString*)url;
@property(readonly) BOOL initialDocumentAccessed;
@property(readonly) BOOL committedInitial;
- (nullable id)suppressInput;
- (void)closeNow;
@property(readonly) BOOL asksBeforeLeaving;
- (void)askBeforeLeaving:(void (^)(BOOL leave))answer;
@property(nonatomic) BOOL temporary;
- (void)setTemporarySource:(nullable ArkoCoreTab*)source;
- (void)deliverHeldPageMessages;
@property(readonly) NSDictionary<NSString*, id>* securityInfo;
- (BOOL)discard;
- (NSArray<NSNumber*>*)sleepIfHiddenFor:(NSTimeInterval)seconds;
- (NSArray<NSNumber*>*)sleepIfUnusedFor:(NSTimeInterval)seconds;
@property(readonly) BOOL discarded;
- (BOOL)unloadKeepingHistory;
@property(readonly, nullable) NSString* discardReason;
@property(nonatomic) BOOL frozen;
- (void)resolveUnresponsive:(BOOL)terminate;
- (BOOL)showAutofillSuggestions:(BOOL)passwords;
@property(readonly, nullable) NSDictionary<NSString*, NSNumber*>* popupFeatures;
@property(readonly) NSSize preferredSize;
@end

@interface ArkoCoreTab (Navigation)
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stop;
- (void)loadURL:(NSString*)url userInitiated:(BOOL)userInitiated;
- (void)goToOffset:(int)offset;
- (void)reloadIgnoringCache;
- (void)loadIfNeeded;
@property(readonly) NSArray<NSDictionary<NSString*, id>*>* navigationEntries;
@property(readonly) int committedHTTPStatus;
@property(readonly) int committedDocumentCount;
@end

@interface ArkoCoreTab (Page)
- (void)executeJavaScript:(NSString*)code frame:(nullable NSString*)frameId;
- (BOOL)pageWindowDragDocumentCurrentAt:(NSTimeInterval)press;
- (void)pageWindowDragHit:(NSString*)hitTest
                 pressAt:(NSTimeInterval)press
              completion:(void (^)(BOOL eligible))completion;
- (void)evaluate:(NSString*)code completion:(void (^)(NSString* _Nullable json))completion;
- (BOOL)hasLiveFrame:(NSString*)frameId;
- (void)callPage:(NSString*)kind json:(NSString*)json;
- (void)callFrame:(NSString*)frameId kind:(NSString*)kind json:(NSString*)json;
- (void)grantUserActivationToFrame:(NSString*)frameId;
@property(nonatomic, nullable) NSColor* pageBackgroundColor;
@property(nonatomic, copy, nullable) NSString* pageColor;
@property(nonatomic, nullable) NSColor* contentsBackgroundColor;
@property(nonatomic) double zoomFactor;
- (void)zoomStep:(int)direction;
@property(readonly) double pinchScale;
@end

@interface ArkoCoreTab (Commands)
- (BOOL)executeChromeCommand:(int)command;
- (void)openBlockedPopup:(NSString*)popupId always:(BOOL)always;
- (void)showDevTools;
- (void)showDevToolsPanel:(NSString*)panel;
- (void)closeDevTools;
@property(readonly, nullable) NSView* devToolsView;
- (void)devToolsLayoutForSize:(NSSize)size
                     devTools:(NSRect*)devToolsFrame
                         page:(NSRect*)pageFrame;
- (void)devToolsCall:(NSString*)method
              params:(nullable NSDictionary*)params
             timeout:(NSTimeInterval)timeout
          completion:(void (^)(NSDictionary* _Nullable result,
                               NSString* _Nullable error))completion;
@end

@interface ArkoCoreTab (Media)
@property(readonly, nullable) NSString* mediaCaptureSourceId;
- (void)copyPicture:(NSTimeInterval)timeout completion:(void (^)(CGImageRef _Nullable picture))completion;
- (BOOL)stopCapture;
- (void)noteShownByHost:(BOOL)shown;
- (void)noteInShownSlot;
- (void)exitFullscreen;
- (void)exitExclusiveAccess;
- (void)tracePictureInPicture:(NSString*)line withInputs:(BOOL)withInputs;
- (void)exitPictureInPicture;
- (void)enterPictureInPictureForClickAt:(NSTimeInterval)clickTime
                             completion:(void (^)(NSString* route, BOOL opened))completion;
- (BOOL)shareThisTabInsteadFor:(ArkoCoreTab*)capturer;
- (BOOL)showCastDialog;
- (BOOL)devShowBluetoothChooser:(BOOL)unauthorized;
@end

@interface ArkoCoreTab (Extensions)
- (NSString*)executeExtensionAction:(NSString*)extensionId;
- (NSDictionary<NSString*, NSDictionary*>*)actionStatesForExtensions:(NSArray<NSString*>*)extensionIds;
- (nullable NSString*)sidePanelURLForExtension:(NSString*)extensionId;
@end

typedef NS_ENUM(NSInteger, ArkoCorePageScrollAck) {
  ArkoCorePageScrollAckBegin,
  ArkoCorePageScrollAckUpdate,
};

@protocol ArkoCorePageScrollObserver <NSObject>
- (void)pageView:(NSView*)view
     ackedScroll:(ArkoCorePageScrollAck)ack
        consumed:(BOOL)consumed;
- (void)pageView:(NSView*)view overscrolledAllowingHorizontal:(BOOL)allowed;
@end

ARKOCORE_EXPORT
@interface ArkoCorePageView : NSObject
+ (BOOL)isPageView:(NSView*)view;
+ (void)setScrollObserver:(nullable id<ArkoCorePageScrollObserver>)observer;
+ (BOOL)takeSwipes:(NSView*)view;
+ (BOOL)takesSwipes:(NSView*)view;
+ (BOOL)isEditingText:(NSView*)view;
@end

NS_ASSUME_NONNULL_END
