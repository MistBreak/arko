// Copyright 2026 Ardia. Apache-2.0.

#ifndef CHROME_BROWSER_ARKO_PIP_AC_PIP_MAC_H_
#define CHROME_BROWSER_ARKO_PIP_AC_PIP_MAC_H_

#include <optional>

#include "base/time/time.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/gfx/native_ui_types.h"

std::optional<gfx::Rect> LoadArkoPictureInPictureBounds();
void SaveArkoPictureInPictureBounds(const gfx::Rect& bounds);

void FadeOutArkoPictureInPicture(gfx::NativeWindow window,
                                      base::TimeDelta duration);
void ResetArkoPictureInPictureFade(gfx::NativeWindow window);

#endif
