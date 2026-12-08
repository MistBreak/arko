(() => {
  if (window.__arkoNotificationBridge) return;
  window.__arkoNotificationBridge = true;
  document.addEventListener("arko:notification", (e) => {
    let detail = null;
    try {
      detail = JSON.parse(e.detail);
    } catch (error) {}
    if (!detail || typeof detail.type !== "string") return;
    try {
      window.webkit.messageHandlers.arko.postMessage({ kind: "notification", data: detail, frame: "notifications" });
    } catch (error) {}
  }, true);
})();
