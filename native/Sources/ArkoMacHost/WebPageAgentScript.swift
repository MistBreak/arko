import Foundation

/// Self-contained webpage user-script injected directly by `WKWebSurfaceBackend` (zero Node/Vite build step).
/// Provides Dia-style closed Shadow DOM `<arko-browser-layer>` selection bar, `⌘J` inline-write pill,
/// adaptive top-bar color sampling, clean Reader extraction, and AX semantic node harvesting.
enum WebPageAgentScript {
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var memoizedSources: [Int: String] = [:]

    static func source(
        language: String,
        isDark: Bool,
        selectionToolbarEnabled: Bool,
        isPinnedTab: Bool = false,
        isShadowAgent: Bool = false
    ) -> String {
        let isEn = (language == "en")
        let key = (isEn ? 1 : 0)
            | (isDark ? 2 : 0)
            | (selectionToolbarEnabled ? 4 : 0)
            | (isPinnedTab ? 8 : 0)
            | (isShadowAgent ? 16 : 0)
        cacheLock.lock()
        if let hit = memoizedSources[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        let built = buildSource(
            isEn: isEn,
            isDark: isDark,
            selectionToolbarEnabled: isShadowAgent ? false : selectionToolbarEnabled,
            isPinnedTab: isPinnedTab,
            isShadowAgent: isShadowAgent
        )
        cacheLock.lock()
        memoizedSources[key] = built
        cacheLock.unlock()
        return built
    }

    private static func buildSource(
        isEn: Bool,
        isDark: Bool,
        selectionToolbarEnabled: Bool,
        isPinnedTab: Bool,
        isShadowAgent: Bool
    ) -> String {
        let langJson = isEn ? "\"en\"" : "\"zh-CN\""
        let darkBool = isDark ? "true" : "false"
        let selBool = selectionToolbarEnabled ? "true" : "false"
        let pinnedBool = isPinnedTab ? "true" : "false"
        let shadowBool = isShadowAgent ? "true" : "false"

        return """
        (() => {
          if (window !== window.top || globalThis.$arko) return;

          const state = {
            lang: \(langJson),
            isDark: \(darkBool),
            selectionEnabled: \(selBool),
            isPinnedTab: \(pinnedBool),
            isShadow: \(shadowBool),
            selectedText: "",
            activeEditable: null,
            headObserverAttached: false
          };

          const consoleRing = [];
          const pushConsoleEntry = (level, args) => {
            try {
              const msg = Array.from(args || []).map((a) => {
                if (typeof a === "string") return a;
                try { return JSON.stringify(a); } catch (_) { return String(a); }
              }).join(" ").slice(0, 600);
              if (!msg) return;
              consoleRing.push({ level, message: msg, ts: Date.now() });
              if (consoleRing.length > 60) consoleRing.shift();
            } catch (_) {}
          };
          window.addEventListener("error", (ev) => {
            if (ev?.message) pushConsoleEntry("uncaught", [ev.message]);
          });
          window.addEventListener("unhandledrejection", (ev) => {
            if (ev?.reason) pushConsoleEntry("rejection", [String(ev.reason)]);
          });
          const captureConsoleLogs = () => JSON.stringify(consoleRing);

          const applyBoostCss = (cssText) => {
            let tag = document.querySelector("style[data-arko-boost='1']");
            const clean = String(cssText || "").trim();
            if (!clean) {
              if (tag) tag.remove();
              return true;
            }
            if (!tag) {
              tag = document.createElement("style");
              tag.setAttribute("data-arko-boost", "1");
              (document.head || document.documentElement)?.appendChild(tag);
            }
            tag.textContent = clean;
            return true;
          };

          const SENSITIVE_RE = /(password|passwd|passcode|cvv|cvc|cc-number|card[-_]?number|ssn|totp|otp)/i;
          const pendingHostQueue = [];
          const flushPendingHostMessages = () => {
            if (typeof __arkoIsolatedHostBridge !== "function" || pendingHostQueue.length === 0) return 0;
            let sent = 0;
            while (pendingHostQueue.length > 0) {
              const nextMsg = pendingHostQueue.shift();
              try {
                __arkoIsolatedHostBridge(nextMsg);
                sent++;
              } catch (_) {}
            }
            return sent;
          };
          const post = (payload) => {
            try {
              if (typeof __arkoIsolatedHostBridge === "function") {
                flushPendingHostMessages();
                __arkoIsolatedHostBridge(typeof payload === "string" ? payload : JSON.stringify(payload));
                return;
              }
              if (window.webkit?.messageHandlers?.arkoPageBridge) {
                window.webkit.messageHandlers.arkoPageBridge.postMessage(payload);
                return;
              }
              const serialized = typeof payload === "string" ? payload : JSON.stringify(payload);
              if (pendingHostQueue.length >= 12) pendingHostQueue.shift();
              pendingHostQueue.push(serialized);
            } catch (_) {}
          };

          const isSensitiveElement = (el) => {
            if (!el || el.nodeType !== 1) return false;
            const type = (el.getAttribute("type") || "").toLowerCase();
            if (type === "password") return true;
            const combined = [
              el.getAttribute("name"),
              el.getAttribute("id"),
              el.getAttribute("autocomplete"),
              el.getAttribute("aria-label"),
              el.getAttribute("placeholder")
            ].filter(Boolean).join(" ");
            return SENSITIVE_RE.test(combined);
          };

          let hostEl = null;
          let shadow = null;
          let selBar = null;
          let writePill = null;
          const btnMap = new Map();

          const labels = () => state.lang === "en"
            ? { explain: "✨ Ask Arko", translate: "🌐 Translate", summarize: "📝 Summarize", quote: "💬 Quote", copy: "Copy", write: "✨ Write ⌘J" }
            : { explain: "✨ 问 Arko", translate: "🌐 翻译", summarize: "📝 提炼", quote: "💬 引用追问", copy: "复制", write: "✨ 帮写 ⌘J" };

          const syncLabelsAndTheme = () => {
            if (!shadow) return;
            const wrap = shadow.querySelector(".arko-wrap");
            if (wrap) wrap.classList.toggle("dark", !!state.isDark);
            const l = labels();
            for (const [k, btn] of btnMap.entries()) {
              if (l[k]) btn.textContent = l[k];
            }
            if (writePill) writePill.textContent = l.write;
          };

          const ensureOverlay = () => {
            if (!document.documentElement) return false;
            if (hostEl && shadow && document.documentElement.contains(hostEl)) {
              syncLabelsAndTheme();
              return true;
            }
            hostEl = document.createElement("arko-browser-layer");
            hostEl.setAttribute("aria-hidden", "true");
            hostEl.style.cssText = "position:fixed!important;inset:0!important;width:0!important;height:0!important;overflow:visible!important;z-index:2147483646!important;pointer-events:none!important;";
            shadow = hostEl.attachShadow({ mode: "closed" });

            const style = document.createElement("style");
            style.textContent = `
              :host { all: initial; }
              .arko-wrap {
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
                font-size: 12px;
                -webkit-font-smoothing: antialiased;
                user-select: none;
              }
              @keyframes arkoSpringPop {
                from { opacity: 0; transform: translate3d(0, 5px, 0) scale(0.95); }
                to { opacity: 1; transform: translate3d(0, 0, 0) scale(1); }
              }
              .arko-bar {
                position: fixed;
                display: none;
                align-items: center;
                gap: 3px;
                padding: 4px 5px;
                border-radius: 9999px;
                pointer-events: auto;
                -webkit-backdrop-filter: blur(20px) saturate(180%);
                backdrop-filter: blur(20px) saturate(180%);
                background: rgba(255, 255, 255, 0.92);
                color: #18181b;
                border: 1px solid rgba(24, 24, 27, 0.10);
                box-shadow: 0 10px 28px rgba(0, 0, 0, 0.16), 0 2px 6px rgba(0, 0, 0, 0.06);
                animation: arkoSpringPop 140ms cubic-bezier(0.22, 1, 0.36, 1) both;
              }
              .dark .arko-bar {
                background: rgba(26, 26, 32, 0.92);
                color: #f4f4f5;
                border-color: rgba(255, 255, 255, 0.14);
                box-shadow: 0 12px 32px rgba(0, 0, 0, 0.5);
              }
              .arko-btn {
                appearance: none;
                border: 0;
                background: transparent;
                color: inherit;
                font: inherit;
                font-size: 11.5px;
                font-weight: 500;
                padding: 5px 9px;
                border-radius: 9999px;
                cursor: pointer;
                white-space: nowrap;
                transition: background 120ms ease, transform 120ms ease;
              }
              .arko-btn:hover { background: rgba(99, 102, 241, 0.14); }
              .arko-btn:active { transform: scale(0.96); }
              .arko-btn-primary {
                background: #4f46e5;
                color: #fff !important;
                font-weight: 600;
              }
              .arko-btn-primary:hover { background: #4338ca !important; }
              .arko-pill {
                position: fixed;
                display: none;
                align-items: center;
                padding: 3px 9px;
                border-radius: 9999px;
                pointer-events: auto;
                cursor: pointer;
                font: inherit;
                font-size: 10.5px;
                font-weight: 600;
                background: rgba(255, 255, 255, 0.92);
                color: #4f46e5;
                border: 1px solid rgba(79, 70, 229, 0.28);
                box-shadow: 0 4px 14px rgba(79, 70, 229, 0.16);
                animation: arkoSpringPop 130ms cubic-bezier(0.22, 1, 0.36, 1) both;
              }
              .dark .arko-pill {
                background: rgba(28, 28, 38, 0.92);
                color: #a5b4fc;
                border-color: rgba(129, 140, 248, 0.35);
              }
            `;

            const wrap = document.createElement("div");
            wrap.className = "arko-wrap";
            selBar = document.createElement("div");
            selBar.className = "arko-bar";

            const l = labels();
            [
              ["explain", l.explain, true],
              ["translate", l.translate, false],
              ["summarize", l.summarize, false],
              ["quote", l.quote, false],
              ["copy", l.copy, false]
            ].forEach(([id, title, primary]) => {
              const b = document.createElement("button");
              b.type = "button";
              b.className = primary ? "arko-btn arko-btn-primary" : "arko-btn";
              b.textContent = title;
              b.addEventListener("mousedown", (e) => { e.preventDefault(); e.stopPropagation(); });
              b.addEventListener("click", (e) => {
                e.preventDefault();
                e.stopPropagation();
                const text = state.selectedText.trim();
                if (!text) return;
                if (id === "copy") {
                  navigator.clipboard?.writeText(text);
                  selBar.style.display = "none";
                  return;
                }
                post({
                  type: "selection-action",
                  action: id,
                  selection: text,
                  anchorX: state.lastSelectionX || 240,
                  anchorY: state.lastSelectionY || 120
                });
                selBar.style.display = "none";
              });
              btnMap.set(id, b);
              selBar.appendChild(b);
            });

            writePill = document.createElement("button");
            writePill.type = "button";
            writePill.className = "arko-pill";
            writePill.textContent = l.write;
            writePill.addEventListener("mousedown", (e) => { e.preventDefault(); e.stopPropagation(); });
            writePill.addEventListener("click", (e) => {
              e.preventDefault();
              e.stopPropagation();
              post({
                type: "inline-write-request",
                currentText: readEditableText(state.activeEditable),
                selectedText: readEditableSelection(state.activeEditable),
                placeholder: state.activeEditable?.getAttribute?.("placeholder") || "",
                ...(readElementRect(state.activeEditable))
              });
            });

            wrap.appendChild(selBar);
            wrap.appendChild(writePill);
            shadow.appendChild(style);
            shadow.appendChild(wrap);
            document.documentElement.appendChild(hostEl);
            syncLabelsAndTheme();
            return true;
          };

          const readEditableText = (el) => {
            if (!el) return "";
            if (el.tagName === "TEXTAREA" || el.tagName === "INPUT") return el.value || "";
            if (el.isContentEditable) return el.innerText || "";
            return "";
          };

          const readEditableSelection = (el) => {
            if (!el) return "";
            if (el.tagName === "TEXTAREA" || el.tagName === "INPUT") {
              const s = el.selectionStart ?? 0;
              const e = el.selectionEnd ?? 0;
              if (e > s) return (el.value || "").slice(s, e);
              return "";
            }
            if (el.isContentEditable) {
              return (window.getSelection()?.toString() || "").trim();
            }
            return "";
          };

          const readElementRect = (el) => {
            if (!el || !el.getBoundingClientRect) return { anchorX: 0, anchorY: 0, anchorW: 0, anchorH: 0 };
            const r = el.getBoundingClientRect();
            return {
              anchorX: Math.round(r.left),
              anchorY: Math.round(r.top),
              anchorW: Math.round(r.width),
              anchorH: Math.round(r.height)
            };
          };

          const cssColorToHex = (raw) => {
            if (!raw) return "";
            const trimmed = String(raw).trim();
            if (/^#[0-9a-fA-F]{6}$/.test(trimmed)) return trimmed.toUpperCase();
            if (/^#[0-9a-fA-F]{3}$/.test(trimmed)) {
              return ("#" + trimmed[1] + trimmed[1] + trimmed[2] + trimmed[2] + trimmed[3] + trimmed[3]).toUpperCase();
            }
            const m = trimmed.match(/rgba?\\(\\s*(\\d+)\\s*,\\s*(\\d+)\\s*,\\s*(\\d+)(?:\\s*,\\s*([0-9.]+))?\\s*\\)/i);
            if (!m) return "";
            const alpha = m[4] !== undefined ? parseFloat(m[4]) : 1;
            if (alpha < 0.15) return "";
            const toHex = (n) => Math.max(0, Math.min(255, parseInt(n, 10) || 0)).toString(16).padStart(2, "0").toUpperCase();
            return `#${toHex(m[1])}${toHex(m[2])}${toHex(m[3])}`;
          };

          let lastAudioPlaying = false;
          const checkMediaPlaying = () => {
            const media = document.querySelectorAll("video, audio");
            let playing = false;
            for (let i = 0; i < media.length; i++) {
              const m = media[i];
              if (!m.paused && !m.ended && !m.muted && m.volume > 0 && m.readyState > 2) {
                playing = true;
                break;
              }
            }
            if (playing === lastAudioPlaying) return;
            lastAudioPlaying = playing;
            post({ type: "audio-state", isPlaying: playing });
          };
          ["play", "playing", "pause", "ended", "emptied", "volumechange"].forEach((ev) => {
            document.addEventListener(ev, checkMediaPlaying, true);
          });

          document.addEventListener("mouseup", () => {
            setTimeout(() => {
              if (!state.selectionEnabled) {
                if (selBar) selBar.style.display = "none";
                return;
              }
              const sel = window.getSelection();
              const text = sel ? sel.toString().trim() : "";
              if (!text || text.length < 2 || !sel || sel.rangeCount === 0) {
                if (selBar) selBar.style.display = "none";
                return;
              }
              const anchorEl = sel.anchorNode?.nodeType === 1 ? sel.anchorNode : sel.anchorNode?.parentElement;
              if (isSensitiveElement(anchorEl)) return;
              const rect = sel.getRangeAt(0).getBoundingClientRect();
              if (rect.width === 0 && rect.height === 0) return;
              if (!ensureOverlay()) return;
              state.selectedText = text.slice(0, 4000);
              const x = Math.max(12, Math.min(window.innerWidth - 340, rect.left));
              const y = rect.top > 52 ? rect.top - 42 : rect.bottom + 8;
              state.lastSelectionX = Math.round(rect.left + rect.width / 2);
              state.lastSelectionY = Math.round(rect.bottom + 10);
              selBar.style.left = `${Math.round(x)}px`;
              selBar.style.top = `${Math.round(y)}px`;
              selBar.style.display = "inline-flex";
            }, 16);
          }, { passive: true });

          document.addEventListener("mousedown", (e) => {
            if (selBar && e.target !== hostEl) selBar.style.display = "none";
          }, { passive: true });

          document.addEventListener("focusin", (e) => {
            const t = e.target;
            if (!t || t.nodeType !== 1 || isSensitiveElement(t)) {
              if (writePill) writePill.style.display = "none";
              return;
            }
            const tag = t.tagName;
            const editable = tag === "TEXTAREA" || t.isContentEditable ||
              (tag === "INPUT" && ["text", "search", "email", "url", ""].includes((t.type || "").toLowerCase()));
            if (!editable) {
              if (writePill) writePill.style.display = "none";
              return;
            }
            state.activeEditable = t;
            if (!ensureOverlay()) return;
            const r = t.getBoundingClientRect();
            if (r.width < 120 || r.height < 26) return;
            writePill.style.left = `${Math.round(Math.min(window.innerWidth - 110, Math.max(8, r.right - 96)))}px`;
            writePill.style.top = `${Math.round(Math.max(8, r.bottom - 28))}px`;
            writePill.style.display = "inline-flex";
          }, { passive: true });

          document.addEventListener("focusout", () => {
            setTimeout(() => {
              if (writePill && document.activeElement !== state.activeEditable) {
                writePill.style.display = "none";
              }
            }, 120);
          }, { passive: true });

          let lastMetaSig = "";
          const scoreIconLink = (n) => {
            const rel = (n.getAttribute("rel") || "").toLowerCase();
            const type = (n.getAttribute("type") || "").toLowerCase();
            const sizes = (n.getAttribute("sizes") || "").toLowerCase();
            const href = (n.href || "").toLowerCase();
            if (type.includes("svg") || href.endsWith(".svg")) return 95;
            const w = parseInt(sizes.split("x")[0], 10);
            if (!Number.isNaN(w) && w > 0) {
              if (w >= 48 && w <= 192) return 90;
              if (w >= 32) return 82;
              if (w < 24) return 20;
            }
            if (rel.includes("apple-touch-icon")) return 75;
            if (href.endsWith(".png")) return 60;
            return 40;
          };
          let idleColorTimer = null;
          const emitPageMetaIfChanged = (topIcons, topColor) => {
            const sig = `${topIcons.join("|")}::${topColor}`;
            if (sig !== lastMetaSig) {
              lastMetaSig = sig;
              post({ type: "page-meta", favicons: topIcons, themeColor: topColor });
            }
          };

          const samplePageChromeMeta = () => {
            if (state.isShadow) return;
            const icons = Array.from(document.querySelectorAll('link[rel*="icon"]'))
              .filter((n) => Boolean(n.href))
              .sort((a, b) => scoreIconLink(b) - scoreIconLink(a))
              .map((n) => n.href);
            if (icons.length === 0 && location.origin.startsWith("http")) {
              icons.push(location.origin + "/favicon.ico");
            }
            const topIcons = icons.slice(0, 3);
            const metaColor = cssColorToHex(document.querySelector('meta[name="theme-color"]')?.getAttribute("content") || "");
            if (metaColor) {
              emitPageMetaIfChanged(topIcons, metaColor);
            } else {
              emitPageMetaIfChanged(topIcons, "");
              // Defer `elementFromPoint` + `getComputedStyle` fallback to browser idle time
              // so DOMContentLoaded / FCP / LCP never suffer a forced synchronous layout reflow!
              if (!idleColorTimer) {
                const runIdle = typeof requestIdleCallback === "function"
                  ? (fn) => requestIdleCallback(fn, { timeout: 600 })
                  : (fn) => setTimeout(fn, 140);
                idleColorTimer = runIdle(() => {
                  idleColorTimer = null;
                  if (!document.body) return;
                  let sampled = "";
                  const el = document.elementFromPoint(Math.min(200, window.innerWidth / 2), 6) || document.body;
                  let cur = el;
                  while (cur && cur !== document.documentElement) {
                    const hex = cssColorToHex(getComputedStyle(cur).backgroundColor);
                    if (hex) { sampled = hex; break; }
                    cur = cur.parentElement;
                  }
                  if (sampled) emitPageMetaIfChanged(topIcons, sampled);
                });
              }
            }
            checkMediaPlaying();
          };

          const observeHeadMetaMutations = () => {
            if (state.isShadow) return;
            const head = document.head;
            if (!head || state.headObserverAttached) return;
            state.headObserverAttached = true;
            let debounceId = null;
            const obs = new MutationObserver(() => {
              if (debounceId) clearTimeout(debounceId);
              debounceId = setTimeout(samplePageChromeMeta, 180);
            });
            obs.observe(head, { subtree: true, childList: true, attributes: true, attributeFilter: ["href", "content"] });
          };

          if (!state.isShadow) {
            if (document.readyState === "loading") {
              document.addEventListener("DOMContentLoaded", () => {
                samplePageChromeMeta();
                observeHeadMetaMutations();
              }, { once: true });
            } else {
              samplePageChromeMeta();
              observeHeadMetaMutations();
            }
          }

          const updateOverlayConfig = (cfg) => {
            if (!cfg) return;
            if (typeof cfg.lang === "string") state.lang = cfg.lang;
            if (typeof cfg.isDark === "boolean") state.isDark = cfg.isDark;
            if (typeof cfg.selectionEnabled === "boolean") state.selectionEnabled = cfg.selectionEnabled;
            if (typeof cfg.isPinnedTab === "boolean") state.isPinnedTab = cfg.isPinnedTab;
            syncLabelsAndTheme();
          };

          const discoverWebMCPTools = () => {
            const tools = [];
            // 1. Declarative `<script type="application/mcp+json">` or `<script type="application/webmcp+json">` manifests
            document.querySelectorAll("script[type='application/mcp+json'], script[type='application/webmcp+json']").forEach((sc) => {
              try {
                const parsed = JSON.parse(sc.textContent || "{}");
                const list = Array.isArray(parsed.tools) ? parsed.tools : (parsed.name ? [parsed] : []);
                list.slice(0, 16).forEach((t) => {
                  if (t && typeof t.name === "string") {
                    tools.push({
                      name: t.name.slice(0, 80),
                      description: String(t.description || "").slice(0, 200),
                      endpoint: String(t.endpoint || t.action || ""),
                      method: String(t.method || "POST").toUpperCase()
                    });
                  }
                });
              } catch (_) {}
            });
            // 2. Declarative `[data-mcp-tool]` / `[data-tool-name]` DOM elements
            document.querySelectorAll("[data-mcp-tool], [data-tool-name]").forEach((el, idx) => {
              if (tools.length >= 24) return;
              const name = el.getAttribute("data-mcp-tool") || el.getAttribute("data-tool-name") || `dom_tool_${idx + 1}`;
              tools.push({
                name: name.slice(0, 80),
                description: (el.getAttribute("data-mcp-description") || el.getAttribute("aria-label") || el.innerText || "").trim().slice(0, 160),
                selector: el.id ? `#${el.id}` : `[data-mcp-tool='${name}']`
              });
            });
            return tools;
          };

          const capturePageSnapshot = () => {
            const sel = (window.getSelection()?.toString() || "").trim().slice(0, 2000);
            const mainEl = document.querySelector("article, main, [role='main']") || document.body;
            const excerpt = (mainEl?.innerText || "").replace(/\\n{3,}/g, "\\n\\n").trim().slice(0, 8000);
            const candidates = Array.from(
              document.querySelectorAll("a[href], button, input, textarea, select, [role='button'], [contenteditable='true']")
            ).slice(0, 65);
            const nodes = candidates.map((el, idx) => {
              const role = (el.getAttribute("role") || el.tagName || "element").toLowerCase();
              const sensitive = isSensitiveElement(el);
              const label = (
                el.getAttribute("aria-label") ||
                el.getAttribute("placeholder") ||
                el.innerText ||
                el.value ||
                ""
              ).trim().replace(/\\s+/g, " ").slice(0, 90);
              const editable = el.tagName === "TEXTAREA" || el.tagName === "INPUT" || !!el.isContentEditable;
              return {
                id: idx + 1,
                role: sensitive ? "password" : role,
                label: label || role,
                value: sensitive ? "" : String(el.value || "").slice(0, 60),
                interactive: true,
                editable
              };
            });
            const webmcp = discoverWebMCPTools();
            return JSON.stringify({ selectedText: sel, excerpt, nodes, webmcp });
          };

          const extractReader = () => {
            const root = document.querySelector("article, main, [role='main']") || document.body;
            if (!root) return JSON.stringify({ ok: false });
            const paragraphs = Array.from(root.querySelectorAll("h1, h2, h3, p, li, blockquote, pre"))
              .map((el) => {
                const text = (el.innerText || "").trim();
                if (!text) return "";
                const tag = el.tagName.toLowerCase();
                if (tag === "h1") return `# ${text}`;
                if (tag === "h2") return `## ${text}`;
                if (tag === "h3") return `### ${text}`;
                if (tag === "li") return `- ${text}`;
                if (tag === "blockquote") return `> ${text}`;
                return text;
              })
              .filter(Boolean);
            const body = paragraphs.join("\\n\\n").slice(0, 28000);
            return JSON.stringify({
              ok: body.length > 80,
              title: document.title || location.hostname,
              url: location.href,
              content: body
            });
          };

          const queryEditableTarget = () => {
            const target = document.activeElement && document.activeElement !== document.body
              ? document.activeElement
              : state.activeEditable;
            if (!target || isSensitiveElement(target)) {
              return JSON.stringify({ ok: false });
            }
            const tag = (target.tagName || "").toUpperCase();
            const editable = tag === "TEXTAREA" || !!target.isContentEditable ||
              (tag === "INPUT" && ["text", "search", "email", "url", ""].includes((target.type || "").toLowerCase()));
            if (!editable) {
              return JSON.stringify({ ok: false });
            }
            state.activeEditable = target;
            return JSON.stringify({
              ok: true,
              currentText: readEditableText(target),
              selectedText: readEditableSelection(target),
              placeholder: target.getAttribute?.("placeholder") || "",
              ...(readElementRect(target))
            });
          };

          const extractStructuredData = (mode, selector, filterKw) => {
            const kw = String(filterKw || "").toLowerCase().trim();
            const m = String(mode || "links").toLowerCase();
            if (m === "webmcp") {
              const tools = discoverWebMCPTools();
              return JSON.stringify({ ok: true, mode: "webmcp", count: tools.length, tools });
            }
            if (m === "links") {
              const items = Array.from(document.querySelectorAll("a[href]"))
                .map((a) => ({ text: (a.innerText || a.getAttribute("aria-label") || "").trim().replace(/\\s+/g, " ").slice(0, 120), url: a.href }))
                .filter((x) => x.url && x.url.startsWith("http") && (!kw || x.text.toLowerCase().includes(kw) || x.url.toLowerCase().includes(kw)))
                .slice(0, 80);
              return JSON.stringify({ ok: true, mode: m, count: items.length, items });
            }
            if (m === "tables") {
              const tables = Array.from(document.querySelectorAll("table")).slice(0, 10).map((tb) => {
                const rows = Array.from(tb.querySelectorAll("tr")).slice(0, 40).map((tr) =>
                  Array.from(tr.querySelectorAll("th,td")).map((c) => (c.innerText || "").trim().replace(/\\s+/g, " ").slice(0, 120))
                );
                return rows;
              });
              return JSON.stringify({ ok: true, mode: m, count: tables.length, tables });
            }
            if (m === "forms") {
              const fields = Array.from(document.querySelectorAll("input, textarea, select"))
                .filter((el) => !isSensitiveElement(el))
                .slice(0, 50)
                .map((el) => ({
                  tag: el.tagName.toLowerCase(),
                  type: el.getAttribute("type") || "",
                  name: el.getAttribute("name") || el.getAttribute("id") || "",
                  label: el.getAttribute("aria-label") || el.getAttribute("placeholder") || ""
                }));
              return JSON.stringify({ ok: true, mode: m, count: fields.length, fields });
            }
            const sel = String(selector || "h1, h2, h3").trim();
            const matched = Array.from(document.querySelectorAll(sel)).slice(0, 60).map((el) => ({
              tag: el.tagName.toLowerCase(),
              text: (el.innerText || el.textContent || "").trim().replace(/\\s+/g, " ").slice(0, 300)
            }));
            return JSON.stringify({ ok: true, mode: "selector", selector: sel, count: matched.length, items: matched });
          };

          const applyInlineText = (text, mode) => {
            const target = state.activeEditable || document.activeElement;
            if (!target || isSensitiveElement(target)) return false;
            target.focus();
            if (target.tagName === "TEXTAREA" || target.tagName === "INPUT") {
              if (mode === "replace-all") {
                target.value = text;
              } else if (mode === "append") {
                target.value = (target.value ? target.value + "\\n" : "") + text;
              } else {
                const start = target.selectionStart ?? target.value.length;
                const end = target.selectionEnd ?? target.value.length;
                target.setRangeText(text, start, end, "end");
              }
              target.dispatchEvent(new Event("input", { bubbles: true }));
              target.dispatchEvent(new Event("change", { bubbles: true }));
              return true;
            }
            if (target.isContentEditable) {
              document.execCommand("insertText", false, text);
              return true;
            }
            return false;
          };

          const flashElementRing = (el) => {
            if (!el || !el.style) return;
            const prevOutline = el.style.outline;
            const prevOffset = el.style.outlineOffset;
            const prevTransition = el.style.transition;
            el.style.transition = "outline 180ms ease";
            el.style.outline = "2.5px solid #6366f1";
            el.style.outlineOffset = "3px";
            setTimeout(() => {
              el.style.outline = prevOutline;
              el.style.outlineOffset = prevOffset;
              el.style.transition = prevTransition;
            }, 950);
          };

          const executeAgentAction = (action, refId, value, pressEnter) => {
            if (action === "scroll") {
              const dir = String(value || "down").toLowerCase();
              const step = Math.round(window.innerHeight * 0.72);
              if (dir === "top") window.scrollTo({ top: 0, behavior: "smooth" });
              else if (dir === "bottom") window.scrollTo({ top: document.documentElement.scrollHeight, behavior: "smooth" });
              else if (dir === "up") window.scrollBy({ top: -step, behavior: "smooth" });
              else window.scrollBy({ top: step, behavior: "smooth" });
              return true;
            }
            if (action === "press_key") {
              const k = String(value || "Enter");
              const target = document.activeElement || document.body;
              target?.dispatchEvent(new KeyboardEvent("keydown", { key: k, code: k, bubbles: true }));
              target?.dispatchEvent(new KeyboardEvent("keyup", { key: k, code: k, bubbles: true }));
              if (k === "Enter") target?.form?.requestSubmit?.();
              return true;
            }
            const candidates = Array.from(
              document.querySelectorAll("a[href], button, input, textarea, select, [role='button'], [contenteditable='true']")
            ).slice(0, 65);
            const idx = Number(refId) - 1;
            const el = idx >= 0 && idx < candidates.length ? candidates[idx] : null;
            if (!el || isSensitiveElement(el)) return false;

            el.scrollIntoView({ block: "center", behavior: "smooth" });
            flashElementRing(el);

            if (action === "click") {
              el.focus?.();
              el.click?.();
              return true;
            }
            if (action === "double_click") {
              el.focus?.();
              el.dispatchEvent(new MouseEvent("dblclick", { bubbles: true, cancelable: true }));
              return true;
            }
            if (action === "hover") {
              el.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
              el.dispatchEvent(new MouseEvent("mouseenter", { bubbles: true }));
              return true;
            }
            if (action === "select" && el.tagName === "SELECT") {
              const targetVal = String(value || "").toLowerCase();
              const opt = Array.from(el.options).find((o) =>
                o.value.toLowerCase() === targetVal || (o.textContent || "").trim().toLowerCase() === targetVal
              );
              if (!opt) return false;
              el.value = opt.value;
              el.dispatchEvent(new Event("input", { bubbles: true }));
              el.dispatchEvent(new Event("change", { bubbles: true }));
              return true;
            }
            if (action === "check") {
              const desired = String(value || "true") !== "false";
              if ("checked" in el) {
                if (Boolean(el.checked) !== desired) el.click?.();
                el.checked = desired;
                el.dispatchEvent(new Event("change", { bubbles: true }));
                return true;
              }
              el.click?.();
              return true;
            }
            if (action === "fill") {
              const txt = String(value || "");
              el.focus?.();
              if (el.tagName === "TEXTAREA" || el.tagName === "INPUT") {
                el.value = txt;
                el.dispatchEvent(new Event("input", { bubbles: true }));
                el.dispatchEvent(new Event("change", { bubbles: true }));
              } else if (el.isContentEditable) {
                el.innerText = txt;
                el.dispatchEvent(new Event("input", { bubbles: true }));
              } else {
                return false;
              }
              if (pressEnter) {
                el.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", keyCode: 13, bubbles: true }));
                el.form?.requestSubmit?.();
              }
              return true;
            }
            return false;
          };

          // Expose strictly on the isolated world's `globalThis.$arko` (invisible to webpage Main World!)
          Object.defineProperty(globalThis, "$arko", {
            value: Object.freeze({
              captureConsoleLogs,
              applyBoostCss,
              updateOverlayConfig,
              discoverWebMCPTools,
              capturePageSnapshot,
              extractReader,
              queryEditableTarget,
              extractStructuredData,
              applyInlineText,
              executeAgentAction,
              flushPendingHostMessages
            }),
            writable: false,
            configurable: false
          });
        })();
        """
    }
}
