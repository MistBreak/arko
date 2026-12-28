#import "ArkoPictureInPictureInternal.h"
#import "ArkoPiPThrowMath.h"
#import "ACPiPHost.h"

namespace {

BOOL WhereTheThrowMathsMayPutIt(ArkoPiPController *controller, NSRect rect) {
  const auto screens = arko_pip::ThrowScreens();
  if (screens.empty()) return NO;
  const auto placed = arko_pip::ThrowRect(rect);
  if (arko_pip_throw::Shortfall(placed, screens.data(), (int)screens.size()) <= 1e-9) return YES;
  return controller.stashedEdge != ArkoPiPEdgeNone &&
         arko_pip_throw::StillPeeks(placed, arko_pip::kPeek, screens.data(), (int)screens.size());
}

}

@implementation ArkoPiPController (Placement)

+ (void)installPlacementHooks {
  SEL constrain = @selector(constrainFrameRect:toScreen:);
  arko_runtime::ReplaceMethod(NSClassFromString(@"NativeWidgetMacFramelessNSWindow"), constrain, ^id(IMP original) {
    return ^NSRect(NSWindow *window, NSRect rect, NSScreen *screen) {
      ArkoPiPController *controller = [ArkoPiPController forWindow:window];
      if (controller && WhereTheThrowMathsMayPutIt(controller, rect)) return rect;
      return ((NSRect (*)(id, SEL, NSRect, NSScreen *))original)(window, constrain, rect, screen);
    };
  });
}

@end
