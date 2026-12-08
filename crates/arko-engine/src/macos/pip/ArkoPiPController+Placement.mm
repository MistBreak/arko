#import "ArkoPictureInPictureInternal.h"
#import "ArkoPiPThrowMath.h"
#import "ACPiPHost.h"

namespace {

BOOL WhereTheThrowMathsMayPutIt(NSRect rect) {
  const auto screens = arko_pip::ThrowScreens();
  return !screens.empty() && arko_pip_throw::Shortfall(arko_pip::ThrowRect(rect), screens.data(), (int)screens.size()) <= 1e-9;
}

}

@implementation ArkoPiPController (Placement)

+ (void)installPlacementHooks {
  SEL constrain = @selector(constrainFrameRect:toScreen:);
  arko_runtime::ReplaceMethod(NSClassFromString(@"NativeWidgetMacFramelessNSWindow"), constrain, ^id(IMP original) {
    return ^NSRect(NSWindow *window, NSRect rect, NSScreen *screen) {
      if ([ArkoPiPController forWindow:window] && WhereTheThrowMathsMayPutIt(rect)) return rect;
      return ((NSRect (*)(id, SEL, NSRect, NSScreen *))original)(window, constrain, rect, screen);
    };
  });
}

@end
