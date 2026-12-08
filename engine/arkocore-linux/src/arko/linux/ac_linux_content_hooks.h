#ifndef ARKO_LINUX_AC_LINUX_CONTENT_HOOKS_H_
#define ARKO_LINUX_AC_LINUX_CONTENT_HOOKS_H_

#include <utility>
#include <vector>

#include "content/public/browser/media_player_id.h"

namespace content {
class WebContents;

struct ArkoLinuxPictureInPictureCandidate {
  MediaPlayerId id;
  bool playing = false;
  bool muted = false;
};

std::vector<ArkoLinuxPictureInPictureCandidate> ArkoLinuxPictureInPictureCandidates(WebContents* contents);
bool ArkoLinuxRequestPictureInPicture(WebContents* contents, const MediaPlayerId& id);
}

#endif
