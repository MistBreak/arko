#ifndef ARKO_WIN_WEBUI_WEBUI_SHELL_H_
#define ARKO_WIN_WEBUI_WEBUI_SHELL_H_

#include "base/values.h"
#include "base/win/windows_types.h"

namespace arko_win {

void RegisterWebUIShell();

void InstallWebUIShellHooks();

void OpenWebUIShell();

void OpenWebUIShellWithUrls(base::ListValue urls);

void CloseWebUIShell();

bool WebUIShellPreTranslate(const MSG& msg);

}

#endif
