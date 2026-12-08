#ifndef ARKO_WIN_AUTOPLAY_H_
#define ARKO_WIN_AUTOPLAY_H_

#include <string>

#include "base/values.h"

namespace content {
class WebContents;
}

namespace arko_win {

void InstallAutoplayPolicy();
void WatchAutoplay(content::WebContents* contents);
base::DictValue SetBlockAutoplayEverywhere(const base::DictValue& args);
void RunMediaCommand(content::WebContents* contents, const std::string& script);

}

#endif
