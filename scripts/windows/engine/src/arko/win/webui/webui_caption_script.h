#ifndef ARKO_WIN_WEBUI_WEBUI_CAPTION_SCRIPT_H_
#define ARKO_WIN_WEBUI_WEBUI_CAPTION_SCRIPT_H_

namespace arko_win {

inline constexpr char kWindowsCaptionScript[] = R"arko_caption((() => {
  "use strict";
  const host = window.__arkoHost;
  if (!host || window.__arkoWindowsCaption) return;
  Object.defineProperty(window, "__arkoWindowsCaption", { value: true });
  const selector = [
    '.arko-window-controls [role="button"][aria-label="Maximize"]',
    '.arko-window-controls [role="button"][aria-label="Restore Down"]',
    '[data-arko-window-control="zoom"]',
  ].join(", ");
  let last = "";
  let ncState = { hovered: false, pressed: false };
  const applyState = (button) => {
    if (!button) return;
    if (ncState.hovered) button.setAttribute("data-arko-nc-hover", "true");
    else button.removeAttribute("data-arko-nc-hover");
    if (ncState.pressed) button.setAttribute("data-arko-nc-pressed", "true");
    else button.removeAttribute("data-arko-nc-pressed");
  };
  const report = () => {
    const button = document.querySelector(selector);
    applyState(button);
    const box = button ? button.getBoundingClientRect() : null;
    const shown = box && box.width > 0 && box.height > 0 && getComputedStyle(button).visibility !== "hidden";
    const rect = shown ? { x: box.x, y: box.y, width: box.width, height: box.height } : null;
    const json = JSON.stringify(rect);
    if (json === last) return;
    last = json;
    host.invoke("ArkoShell.setMaximizeButton", { rect }).catch(() => { last = ""; });
  };
  if (typeof host.onEvent === "function") {
    host.onEvent((module, event, payload) => {
      if (module !== "ArkoShell" || event !== "maximizeButtonState" || !payload || typeof payload !== "object") return;
      if (payload.windowId && host.bootstrap?.windowId && payload.windowId !== host.bootstrap.windowId) return;
      ncState = { hovered: payload.hovered === true, pressed: payload.pressed === true };
      applyState(document.querySelector(selector));
    });
  }
  setInterval(report, 250);
  addEventListener("resize", report);
})();
)arko_caption";

}

#endif
