#ifndef ARKO_WIN_RENDERER_EFFICIENCY_H_
#define ARKO_WIN_RENDERER_EFFICIENCY_H_

#include "base/values.h"

namespace content {
class WebContents;
}

namespace arko_win {

void StartRendererEfficiency();
void NoteTabHiddenForEfficiency(content::WebContents* contents);
base::DictValue TakeRendererEfficiencyCounts();
base::DictValue RendererEfficiencyOf(content::WebContents* contents);

}

#endif
