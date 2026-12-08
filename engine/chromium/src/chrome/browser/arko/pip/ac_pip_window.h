// Copyright 2026 Ardia. Apache-2.0.

#ifndef CHROME_BROWSER_ARKO_PIP_AC_PIP_WINDOW_H_
#define CHROME_BROWSER_ARKO_PIP_AC_PIP_WINDOW_H_

#include <memory>
#include <optional>

#include "base/memory/raw_ptr.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "chrome/browser/ui/views/overlay/video_overlay_window_views.h"

extern bool g_arko_pip_close_pauses_video;

class ArkoProgressBar;

namespace content {
class VideoPictureInPictureWindowController;
}

class ArkoVideoOverlayWindow : public VideoOverlayWindowViews {
 public:
  explicit ArkoVideoOverlayWindow(
      content::VideoPictureInPictureWindowController* controller);
  ArkoVideoOverlayWindow(const ArkoVideoOverlayWindow&) = delete;
  ArkoVideoOverlayWindow& operator=(const ArkoVideoOverlayWindow&) =
      delete;
  ~ArkoVideoOverlayWindow() override;

  void ShowInactive() override;
  void SetForcedTucking(bool tuck) override;
  void Hide() override;
  void SetMediaPosition(const media_session::MediaPosition& position) override;
  void OnNativeWidgetMove() override;
  void OnNativeWidgetDestroyed() override;
  void OnNativeWidgetSizeChanged(const gfx::Size& new_size) override;
  void OnUpdateControlsBounds() override;
  void UpdateControlsVisibility(bool is_visible, bool should_animate) override;
  gfx::Rect GetProgressViewBounds() override;

 private:
  gfx::Rect GetWorkAreaForWindow() const override;
  gfx::Rect CalculateAndUpdateWindowBounds() override;
  void SetUpViews() override;

  void OnCloseButtonPressed();
  void HideIdleControlsUnlessPointerOnControl();
  void MaybeSaveBounds();
  void SavePendingBounds();
  void FinishHide();

  raw_ptr<ArkoProgressBar> ac_progress_bar_ = nullptr;
  base::TimeDelta ac_hide_fade_;
  base::OneShotTimer ac_hide_timer_;
  std::optional<gfx::Rect> ac_pending_bounds_;
  std::optional<gfx::Rect> ac_opening_work_area_;
  base::OneShotTimer ac_save_bounds_timer_;
};

std::unique_ptr<VideoOverlayWindowViews> NewArkoVideoOverlayWindow(
    content::VideoPictureInPictureWindowController* controller);

#endif
