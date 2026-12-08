#import "arko/core/public/ArkoCore.h"

#include <vector>

#include "arko/core/ac_discard_veto.h"
#include "base/time/time.h"
#include "content/public/browser/web_contents.h"
#import "arko/core/arkocore_internal.h"

@implementation ArkoCoreEngine (CliHolds)

+ (NSInteger)holdTabsForCli:(NSArray<ArkoCoreTab*>*)tabs
                      until:(NSArray<NSNumber*>*)untilMs
                       live:(NSArray<NSNumber*>*)live
                     marked:(NSMutableIndexSet*)marked {
  std::vector<arkocore::CliHold> held;
  for (NSUInteger i = 0; i < tabs.count && i < untilMs.count; ++i) {
    held.push_back({tabs[i].contents,
                    base::Time::FromMillisecondsSinceUnixEpoch(
                        untilMs[i].doubleValue),
                    i < live.count && live[i].boolValue});
  }
  const std::vector<bool> placed = arkocore::SetCliHeldTabs(held);
  for (size_t i = 0; i < placed.size(); ++i) {
    if (placed[i]) {
      [marked addIndex:i];
    }
  }
  return arkocore::TakeCliHoldVetoes();
}

@end
