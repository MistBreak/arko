#ifndef ARKO_CORE_AC_MAIN_DELEGATE_H_
#define ARKO_CORE_AC_MAIN_DELEGATE_H_

#include <optional>

#include "chrome/app/chrome_main_delegate.h"

namespace arkocore {

class ACMainDelegate : public ChromeMainDelegate {
 public:
  explicit ACMainDelegate(const StartupTimestamps& timestamps);
  ~ACMainDelegate() override;

 protected:
  std::optional<int> BasicStartupComplete() override;
  std::optional<int> PostEarlyInitialization(InvokedIn invoked_in) override;
  void PreSandboxStartup() override;
  content::ContentBrowserClient* CreateContentBrowserClient() override;
  content::ContentRendererClient* CreateContentRendererClient() override;
};

void OnEngineStarted();
int OnProfileAcquired();
void OnEngineShuttingDown();
void OnSessionEnding();
void ReleaseAppKeepAlive();

}

#endif
