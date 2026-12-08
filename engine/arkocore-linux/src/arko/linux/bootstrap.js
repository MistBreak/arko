(() => {
  "use strict";
  if (location.protocol !== "chrome:" || location.hostname !== "arko" || window !== window.top) return;
  if (typeof globalThis.chrome?.send !== "function" || window.__arkoHost) return;

  const bootstrap = globalThis.__arkoBootstrap ?? {};
  delete globalThis.__arkoBootstrap;
  const pending = new Map();
  const listeners = new Set();
  const beforeClose = new Set();
  const prefix = crypto.randomUUID();
  let sequence = 0;
  let disposed = false;
  const hostDeadlines = new Map([
    ["ArkoAutofill.cardNumber", 180000],
    ["ArkoCalendar.objects", 120000],
    ["ArkoCalendar.requestAccess", 120000],
    ["ArkoCalendar.sources", 60000],
    ["ArkoCli.install", 330000],
    ["ArkoLive.connect", 180000],
    ["ArkoLive.disconnect", 180000],
    ["ArkoLive.request", 180000],
    ["ArkoPasswords.export", 900000],
    ["ArkoPasswords.reveal", 180000],
    ["ArkoPasswords.unlock", 180000],
    ["ArkoPasswords.update", 180000],
    ["ArkoShell.fetchBangList", 75000],
    ["ArkoSync.chooseFolder", 900000],
    ["ArkoSync.copyRecoveryPhrase", 180000],
    ["ArkoSync.createPhrase", 180000],
    ["ArkoSync.deleteChain", 120000],
    ["ArkoSync.enterPhrase", 180000],
    ["ArkoSync.forget", 180000],
    ["ArkoSync.qrCode", 180000],
    ["ArkoSync.read", 120000],
    ["ArkoSync.recoveryWords", 180000],
    ["ArkoSync.saveRecoveryKit", 900000],
    ["ArkoSync.status", 180000],
    ["ArkoSync.unlock", 180000],
    ["ArkoSync.write", 120000],
  ]);
  const engineDeadlines = new Map([
    ["contentBlocker.removeAllowed", 90000],
  ]);

  const request = (method, args, deadline = 30000) => {
    if (disposed) return Promise.reject(new Error("The browser UI has closed"));
    if (pending.size >= 256) return Promise.reject(new Error("Too many pending native requests"));
    return new Promise((resolve, reject) => {
      const id = `${prefix}:${++sequence}`;
      const timer = setTimeout(() => {
        if (!pending.delete(id)) return;
        reject(new Error(`Native request timed out: ${method}`));
      }, deadline);
      pending.set(id, { resolve, reject, timer });
      try {
        chrome.send("arkoRequest", [id, method, args]);
      } catch (error) {
        pending.delete(id);
        clearTimeout(timer);
        reject(error);
      }
    });
  };

  Object.defineProperty(window, "__arkoReply", {
    value(id, success, result) {
      const entry = pending.get(id);
      if (!entry) return;
      pending.delete(id);
      clearTimeout(entry.timer);
      if (success) entry.resolve(result);
      else entry.reject(Object.assign(new Error(typeof result === "string" ? result : result?.message ?? "Native request failed"), {
        code: typeof result === "object" && result ? result.code ?? "ERR_ENGINE" : "ERR_ENGINE",
      }));
    },
  });

  Object.defineProperty(window, "__arkoEvent", {
    value(module, event, payload) {
      if (disposed) return;
      for (const listener of [...listeners]) {
        try {
          listener(module, event, payload);
        } catch (error) {
          console.error("[arko host] event listener failed", error);
        }
      }
    },
  });

  Object.defineProperty(window, "__arkoHost", {
    value: Object.freeze({
      bootstrap: Object.freeze(bootstrap),
      call(name, profile, args = null) {
        if (typeof name !== "string" || typeof profile !== "string" || (args !== null && typeof args !== "string")) {
          return Promise.reject(new TypeError("Invalid engine call"));
        }
        return request("engine.call", { name, profile, args }, engineDeadlines.get(name));
      },
      invoke(method, args = {}) {
        if (typeof method !== "string" || !args || typeof args !== "object" || Array.isArray(args)) {
          return Promise.reject(new TypeError("Invalid host call"));
        }
        return request("host.invoke", { method, args }, hostDeadlines.get(method));
      },
      onEvent(listener) {
        if (typeof listener !== "function") throw new TypeError("Expected an event listener");
        listeners.add(listener);
        return () => listeners.delete(listener);
      },
      onBeforeClose(listener) {
        if (typeof listener !== "function") throw new TypeError("Expected a close listener");
        beforeClose.add(listener);
        return () => beforeClose.delete(listener);
      },
    }),
  });

  addEventListener("pagehide", () => {
    for (const listener of [...beforeClose]) {
      try {
        listener();
      } catch (error) {
        console.error("[arko host] close listener failed", error);
      }
    }
    disposed = true;
    for (const { reject, timer } of pending.values()) {
      clearTimeout(timer);
      reject(new Error("The browser UI has closed"));
    }
    pending.clear();
    listeners.clear();
    beforeClose.clear();
  }, { once: true });
})();
