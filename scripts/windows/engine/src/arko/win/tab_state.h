#ifndef ARKO_WIN_TAB_STATE_H_
#define ARKO_WIN_TAB_STATE_H_

#include <string>

#include "arko/desktop/ac_desktop_tab_observer.h"

namespace content {
class WebContents;
}

namespace arko_win {

using TabState = arko::desktop::DesktopTabObserver;

TabState* BindTab(content::WebContents* contents, std::string key);

}

#endif
