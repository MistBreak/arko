document.documentElement.dataset.kitchenSinkInjected = "true";

globalThis.arkoPluginBridge?.send("script-loaded", { host: location.host, at: Date.now() });
