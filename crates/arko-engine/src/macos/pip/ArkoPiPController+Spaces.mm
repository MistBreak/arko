#import "ArkoPictureInPictureInternal.h"

@implementation ArkoPiPController (Spaces)

- (void)activeSpaceChanged {
  ACPiPStamp *stamp = ACPiPStamp.begin;
  __weak ArkoPiPController *weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    ArkoPiPController *controller = weakSelf;
    NSWindow *window = controller.window;
    ACPiPSource *view = controller.view;
    if (!window || !view || !window.isVisible || window.isOnActiveSpace) return;
    arko_pip::NoteGesture(@"pip left behind on a Space switch window=%ld joins=%d", (long)window.windowNumber, arko_pip::JoinsFullScreenSpaces(window));
    [view emit:@"autoPictureInPictureKept" payload:[stamp onto:@{@"reason" : arko_pip::JoinsFullScreenSpaces(window) ? @"leftOnSpaceSwitchJoining" : @"leftOnSpaceSwitch"}]];
  });
}

@end
