#ifndef ARKO_CORE_AC_PAGE_VIEW_H_
#define ARKO_CORE_AC_PAGE_VIEW_H_

#import <Cocoa/Cocoa.h>

@protocol RenderWidgetHostViewMacDelegate;

namespace content {
class RenderWidgetHost;
}

namespace arkocore {

NSObject<RenderWidgetHostViewMacDelegate>* CreatePageViewDelegate(
    content::RenderWidgetHost* host);

}

#endif
