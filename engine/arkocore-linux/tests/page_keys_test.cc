#include <cassert>
#include <cstdio>

#include "arko/desktop/ac_desktop_page_keys.h"

using arko::desktop_keys::IsUnhandledEscape;
using arko::desktop_keys::PageKey;
using arko::desktop_keys::PageTakesEscape;

int main() {
  assert(IsUnhandledEscape({.raw_key_down = true, .key_code = 0x1B}));
  assert(!IsUnhandledEscape({.raw_key_down = false, .key_code = 0x1B}));
  assert(!IsUnhandledEscape({.raw_key_down = true, .key_code = 0x0D}));
  assert(!IsUnhandledEscape({.raw_key_down = true, .key_code = 0x1B, .control = true}));
  assert(!IsUnhandledEscape({.raw_key_down = true, .key_code = 0x1B, .alt = true}));
  assert(!IsUnhandledEscape({.raw_key_down = true, .key_code = 0x1B, .meta = true}));
  assert(!IsUnhandledEscape({}));
  assert(PageTakesEscape(true, true, true));
  assert(!PageTakesEscape(false, true, true));
  assert(!PageTakesEscape(true, false, true));
  assert(!PageTakesEscape(true, true, false));
  std::puts("ok");
  return 0;
}
