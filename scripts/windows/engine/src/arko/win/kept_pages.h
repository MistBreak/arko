#ifndef ARKO_WIN_KEPT_PAGES_H_
#define ARKO_WIN_KEPT_PAGES_H_

#include <optional>
#include <string_view>
#include <vector>

#include "arko/desktop/ac_desktop_sleep_core.h"
#include "base/auto_reset.h"

namespace performance_manager {
class PageNode;
}

namespace performance_manager::policies {
extern bool (*g_arko_keeps_page)(const PageNode* page_node);
extern bool (*g_arko_memory_saver_keeps_page)(const PageNode* page_node);
}

namespace arko_win {

inline constexpr int kAnswersForm =
    arko::desktop::kDesktopKeptByPostedDocument;
inline constexpr int kRunsDownload = arko::desktop::kDesktopKeptByDownload;
inline constexpr int kOpensLivePage = arko::desktop::kDesktopKeptByOpenedPage;
inline constexpr int kUnsavedAfterUse =
    arko::desktop::kDesktopKeptByBeforeUnload;
inline constexpr int kHoldsWebLock = arko::desktop::kDesktopKeptByWebLock;
inline constexpr int kHoldsBlockingIndexedDBLock =
    arko::desktop::kDesktopKeptByIndexedDBLock;
inline constexpr int kLiveConnection = arko::desktop::kDesktopKeptByLiveWebRTC;
inline constexpr int kInspectedByAnotherClient =
    arko::desktop::kDesktopKeptByDevToolsClient;

std::vector<int> KeptBy(const performance_manager::PageNode* page);

void AskBeforeDiscards();

class OwnReasonsPausedForSleepQuestion {
 public:
  explicit OwnReasonsPausedForSleepQuestion(std::string_view method) {
    if (method == "sleepIfHidden" || method == "sleepIfUnused") {
      paused_.emplace(&performance_manager::policies::g_arko_keeps_page,
                      nullptr);
    }
  }

 private:
  std::optional<base::AutoReset<bool (*)(const performance_manager::PageNode*)>>
      paused_;
};

}

#endif
