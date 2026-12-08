// Copyright 2026 Ardia. Apache-2.0.

#ifndef ARKO_CORE_AC_RESIZE_ACKS_H_
#define ARKO_CORE_AC_RESIZE_ACKS_H_

#include "base/functional/callback.h"
#include "base/time/time.h"

namespace content {
class WebContents;
}

namespace arkocore {

using ResizeAcked = base::RepeatingCallback<void(base::TimeDelta)>;

void WatchResizeAcks(content::WebContents* contents, ResizeAcked acked);

}

#endif
