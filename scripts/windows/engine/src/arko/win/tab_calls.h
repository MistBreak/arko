#ifndef ARKO_WIN_TAB_CALLS_H_
#define ARKO_WIN_TAB_CALLS_H_

#include <string>

#include "arko/win/api.h"
#include "base/values.h"

namespace content {
class DevToolsAgentHostClient;
class WebContents;
}

namespace arko_win {

void UnmarkEngineDevTools(content::WebContents* contents);

const content::DevToolsAgentHostClient* EngineDevToolsClient(
    content::WebContents* contents);

bool CallTabMethod(content::WebContents* contents,
                   const std::string& method,
                   const base::DictValue& args,
                   Reply& reply);

}

#endif
