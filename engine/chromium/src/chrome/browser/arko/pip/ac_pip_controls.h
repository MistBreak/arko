// Copyright 2026 Ardia. Apache-2.0.

#ifndef CHROME_BROWSER_ARKO_PIP_AC_PIP_CONTROLS_H_
#define CHROME_BROWSER_ARKO_PIP_AC_PIP_CONTROLS_H_

#include <optional>
#include <vector>

#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/timer/timer.h"
#include "chrome/browser/ui/views/overlay/back_to_tab_button.h"
#include "chrome/browser/ui/views/overlay/close_image_button.h"
#include "chrome/browser/ui/views/overlay/overlay_controls_fade_animation.h"
#include "chrome/browser/ui/views/overlay/playback_image_button.h"
#include "services/media_session/public/cpp/media_position.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/views/view.h"

namespace gfx {
class Canvas;
}

inline constexpr int kArkoPipButtonMargin = 12;
inline constexpr int kArkoPipButtonSize = 28;

class ArkoBackToTabButton : public OverlayWindowBackToTabButton {
  METADATA_HEADER(ArkoBackToTabButton, OverlayWindowBackToTabButton)

 public:
  explicit ArkoBackToTabButton(PressedCallback callback);
  ArkoBackToTabButton(const ArkoBackToTabButton&) = delete;
  ArkoBackToTabButton& operator=(const ArkoBackToTabButton&) = delete;
  ~ArkoBackToTabButton() override;

  void Place(const gfx::Size& window_size);

 protected:
  void OnPaintBackground(gfx::Canvas* canvas) override;
  void PaintButtonContents(gfx::Canvas* canvas) override;
};

class ArkoCloseButton : public CloseImageButton {
  METADATA_HEADER(ArkoCloseButton, CloseImageButton)

 public:
  static constexpr int kWidth = 29;

  explicit ArkoCloseButton(PressedCallback callback);
  ArkoCloseButton(const ArkoCloseButton&) = delete;
  ArkoCloseButton& operator=(const ArkoCloseButton&) = delete;
  ~ArkoCloseButton() override;

  void Place(const gfx::Size& window_size);

 protected:
  void OnPaintBackground(gfx::Canvas* canvas) override;
  void PaintButtonContents(gfx::Canvas* canvas) override;
};

class ArkoPlaybackButton : public PlaybackImageButton {
  METADATA_HEADER(ArkoPlaybackButton, PlaybackImageButton)

 public:
  explicit ArkoPlaybackButton(PressedCallback callback);
  ArkoPlaybackButton(const ArkoPlaybackButton&) = delete;
  ArkoPlaybackButton& operator=(const ArkoPlaybackButton&) = delete;
  ~ArkoPlaybackButton() override;

 protected:
  void OnPaintBackground(gfx::Canvas* canvas) override;
  void PaintButtonContents(gfx::Canvas* canvas) override;
};

class ArkoProgressBar : public views::View {
  METADATA_HEADER(ArkoProgressBar, views::View)

 public:
  static constexpr int kSlopX = 4;
  static constexpr int kSlopY = 6;
  static constexpr float kBarHeight = 5;

  explicit ArkoProgressBar(base::RepeatingCallback<void(double)> seek);
  ArkoProgressBar(const ArkoProgressBar&) = delete;
  ArkoProgressBar& operator=(const ArkoProgressBar&) = delete;
  ~ArkoProgressBar() override;

  void SetMediaPosition(const media_session::MediaPosition& position);

  void Place(const gfx::Size& window_size);

  void OnPaint(gfx::Canvas* canvas) override;
  bool OnMousePressed(const ui::MouseEvent& event) override;
  bool OnMouseDragged(const ui::MouseEvent& event) override;
  void OnMouseReleased(const ui::MouseEvent& event) override;
  void OnMouseCaptureLost() override;
  ui::Cursor GetCursor(const ui::MouseEvent& event) override;

 private:
  double FractionAt(int x) const;
  void RepaintIfDrawn();

  base::RepeatingCallback<void(double)> seek_;
  media_session::MediaPosition position_;
  std::optional<double> drag_fraction_;
  bool dragging_ = false;
  base::RepeatingTimer timer_;
};

class ArkoControlsFadeAnimation : public OverlayControlsFadeAnimation {
 public:
  ArkoControlsFadeAnimation(
      const std::vector<raw_ptr<views::View>>& controls,
      Type type);
  ArkoControlsFadeAnimation(const ArkoControlsFadeAnimation&) =
      delete;
  ArkoControlsFadeAnimation& operator=(
      const ArkoControlsFadeAnimation&) = delete;
  ~ArkoControlsFadeAnimation() override;

  void AnimateToState(double state) override;
};

#endif
