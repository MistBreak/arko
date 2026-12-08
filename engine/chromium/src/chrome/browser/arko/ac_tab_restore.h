// Copyright 2026 Ardia. Apache-2.0.

#ifndef CHROME_BROWSER_ARKO_AC_TAB_RESTORE_H_
#define CHROME_BROWSER_ARKO_AC_TAB_RESTORE_H_

namespace content {
class WebContents;
}

namespace arko {

void StartTabHistoryCleaner();
bool CanKeepTabHistory(content::WebContents* contents);
bool KeepTabHistory(content::WebContents* contents);
bool KeepTabHistoryWhenClosed(content::WebContents* contents);

}

#endif
