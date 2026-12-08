#ifndef ARKO_LINUX_AC_LINUX_AUTO_PIP_SERVICE_H_
#define ARKO_LINUX_AC_LINUX_AUTO_PIP_SERVICE_H_

#include "base/functional/callback_forward.h"

namespace content {
class WebContents;
}

namespace arkocore {

void SetLinuxAutoPictureInPicture(bool enabled);
void DepartWhenLinuxPageHidden(content::WebContents* contents, base::OnceClosure depart);
void ReturnBeforeLinuxPageHidden(content::WebContents* contents);

}

#endif
