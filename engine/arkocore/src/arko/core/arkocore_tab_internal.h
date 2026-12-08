#ifndef ARKO_CORE_ARKOCORE_TAB_INTERNAL_H_
#define ARKO_CORE_ARKOCORE_TAB_INTERNAL_H_

#import <AppKit/AppKit.h>

#import "arko/core/public/ArkoCore.h"
#include "base/memory/raw_ptr.h"

class SkBitmap;

namespace content {
class WebContents;
}

namespace arkocore {
CGImageRef CreatePicture(const SkBitmap& bitmap);
}

@interface ArkoCoreTab () {
  raw_ptr<content::WebContents> _contents;
  int _browserId;
  NSColor* __strong _pageBackgroundColor;
}
@end

#endif
