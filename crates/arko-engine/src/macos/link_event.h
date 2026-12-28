#pragma once

#import <Foundation/Foundation.h>

namespace arko_links {

constexpr AEKeyword kBringsAppForward = 'aapd';

inline bool OpenedInBackground(NSAppleEventDescriptor *event, bool active) {
  if (active || [event paramDescriptorForKeyword:kBringsAppForward].booleanValue) return false;
  return ![event attributeDescriptorForKeyword:keyReplyRequestedAttr].booleanValue;
}

inline NSArray<NSNumber *> *Pointer(NSPoint pointer) { return @[ @(pointer.x), @(pointer.y) ]; }

}
