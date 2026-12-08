#ifndef ARKO_LINUX_AC_LINUX_OPEN_URLS_H_
#define ARKO_LINUX_AC_LINUX_OPEN_URLS_H_

#include <cstddef>
#include <string>
#include <string_view>
#include <vector>

namespace arko::linux_open_urls {

inline constexpr char kEventCapability[] = "ArkoShell.onOpenURLs";
inline constexpr char kListenCall[] = "ArkoShell.listenForOpenURLs";
inline constexpr const char* kOpenUrlCapabilities[] = {"ArkoShell.onOpenURLs", "ArkoShell.listenForOpenURLs"};

inline constexpr size_t kUrlBytes = 32 * 1024;
inline constexpr size_t kLaunchUrls = 64;
inline constexpr size_t kPendingUrls = 256;

struct Launch {
  std::vector<std::string> switches;
  std::vector<std::string> urls;
  bool background = false;
  bool process_startup = false;
  bool has_window = false;
};

bool SwitchKeepsChromiumOpening(std::string_view name);
bool SchemeGoesToShell(std::string_view url);
bool ShellTakesUrl(std::string_view url);
bool ShellTakesLaunch(const Launch& launch);
bool ShellOpensWindowFor(const Launch& launch);

class Inbox {
 public:
  Inbox();
  ~Inbox();
  Inbox(const Inbox&) = delete;
  Inbox& operator=(const Inbox&) = delete;

  size_t Add(const std::vector<std::string>& urls);
  std::vector<std::string> Take();
  bool empty() const { return urls_.empty(); }
  size_t pending() const { return urls_.size(); }

 private:
  std::vector<std::string> urls_;
};

}

#endif
