#include "arko/core/ac_installed_bubble.h"

#include "arko/core/ac_hooks.h"
#include "base/values.h"
#include "chrome/browser/arko/ac_engine.h"
#include "chrome/browser/profiles/profile.h"
#include "extensions/common/extension.h"

namespace arkocore {

namespace {

bool ExtensionInstalled(Profile* profile,
                        scoped_refptr<const extensions::Extension> extension,
                        const SkBitmap*) {
  if (profile && extension && !extension->is_app()) {
    Profile* original_profile = profile->GetOriginalProfile();
    arko::WatchExtensionActions(original_profile);
    arko::Emit("extensionInstalled", original_profile,
                base::DictValue()
                    .Set("id", extension->id())
                    .Set("name", extension->name()));
  }
  return true;
}

}

void InstallExtensionInstalledHook() {
  g_arko_extension_installed = &ExtensionInstalled;
  download_crx_util::g_arko_prompts_without_tab = true;
}

}
