#ifndef ARKO_LINUX_AC_LINUX_WINDOW_CAPTION_H_
#define ARKO_LINUX_AC_LINUX_WINDOW_CAPTION_H_

namespace views { class Widget; }

namespace arko::linux_window {

bool StartCaptionMove(views::Widget* widget);
bool CaptionDoubleClick(views::Widget* widget);

}

#endif
