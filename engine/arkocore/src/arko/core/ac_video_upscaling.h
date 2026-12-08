// Copyright 2026 Ardia. Apache-2.0.

#ifndef ARKO_CORE_AC_VIDEO_UPSCALING_H_
#define ARKO_CORE_AC_VIDEO_UPSCALING_H_

#include <optional>

@class NSDictionary;

namespace arkocore {

void StartVideoUpscaling();

void SetVideoUpscalingEnabled(bool enabled);

void SetVideoUpscalingTestConditions(std::optional<bool> low_power,
                                     std::optional<bool> thermal_pressure,
                                     std::optional<bool> capturing);

void VideoUpscalingInputsChanged();

NSDictionary* VideoUpscalingState();

}

#endif
