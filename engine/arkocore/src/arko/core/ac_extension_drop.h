#ifndef ARKO_CORE_AC_EXTENSION_DROP_H_
#define ARKO_CORE_AC_EXTENSION_DROP_H_

namespace content {
struct DropData;
class WebContents;
}

namespace arkocore {

bool InstallDroppedExtensions(content::WebContents* contents,
                              const content::DropData& drop);

}

#endif
