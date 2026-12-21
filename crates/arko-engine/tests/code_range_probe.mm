#import <Foundation/Foundation.h>

@interface ArkoProbeWindow : NSObject
@end

@implementation ArkoProbeWindow
@end

extern "C" __attribute__((noinline, disable_tail_calls)) bool ArkoProbeCallsBack(bool (*callback)(void)) {
  const bool seen = callback();
  return seen;
}
