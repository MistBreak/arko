# Architecture and Code Map

Arko is a desktop and mobile browser aiming for full feature and visual parity with Dia (The Browser Company) with Arc's sidebar layout, built on Chrome's own framework (`Chromium Framework.framework`, Chromium + Helium + Arko's patch series).

## Stack

- **macOS desktop app (`crates/`)**: Rust + GPUI (Zed's GPUI tracked directly in-tree under `third_party/gpui`). Public Linux and Windows GPUI builds are tracked in #5416.
  - `arko-app`: `arko` binary, boot, windows, control socket (`control_protocol.rs`), plugins, sync, import, Sparkle updates, WebKit tabs (`src/webkit`), and WebKit page scripts (`assets/`).
  - `arko-ui`: views, layout, motion, sidebar, command bar.
  - `arko-state`: persistent store and models.
  - `arko-theme`: design tokens and layout measurements.
  - `arko-telemetry`: consent-gated metrics (`usage_counts`, timings, error events).
  - `arko-profile`: timing probes and profiler helpers.
  - `arko-shell`: Plugins v3 programmable shell, standalone of `arko-ui`/`arko-app`: a QuickJS VM per runtime on its own worker thread (100 ms turn watchdog, heap limit), in-process `oxc` TS/TSX transpile, the interned class-string/fluent style compiler, owned `Snapshot` arenas, the total `Snapshot` -> GPUI materializer (`ShellView`), `HostModule`s, the `NativeWidgetRegistry`, and the `arko-shell.d.ts` generator.
  - `arko-engine`: bridge to ArkoCore (`build.rs` compiles `src/macos/bridge.mm` against `engine/ardiacore/src/ardia/core/public/ArdiaCore.h`; `commands.rs` call table; `events.rs` events; `src/page_script.js` Chromium page script). `--mock-engine` (`ARKO_MOCK_ENGINE=1`) runs the UI without Chromium.
- **ArkoCore (`engine/`)**: Chromium framework with Arko's native layer linked in. Chromium owns the process (`NSApp` is `BrowserCrApplication`) and the app runs inside its run loop. Passwords, autofill, extensions, zoom, and search engines call Chrome's services directly through `//chrome/browser/arko` (`engine/chromium`), exported as plain C (`ac_*`); ArkoCore's window/tab layer is `//arko/core` (`engine/ardiacore`). Never script `chrome://` pages.
- **Shared cores**: `packages/core` (pure TS omnibox parsing and suggestions, shared with phone), `crates/arko-shell`, `packages/sync`, and `packages/core-rs` (Rust cores for sync, import, update, migration linked by GPUI and phone).
- **Phone (`apps/iphone`, `apps/android`, `packages/phone`)**: native iPhone and Android apps and Swift/Kotlin modules. See `apps/iphone/AGENTS.md`.
- **Site, docs, dashboard, videos**: `apps/site` (mistbreak.github.io/arko, Astro), `apps/docs` (docs.mistbreak.github.io/arko, Doccupine), `apps/dashboard` (telemetry and triage), `apps/videos` (Remotion), `infra/` (deploy configs), `extras/` (Raycast extension).
- **CLI**: `apps/browser/official-plugins.json` pins the Command Line plugin. For macOS packaging, put the Arko plugin archive in `target/arko-cli-<version>/cli-plugin-<version>-macos-arm64.tar.gz`. The bundler verifies its SHA-256 and layout before copying it into `Contents/Resources/OfficialPlugins`. Builds without the archive skip the offer. The upstream Ardia archive claims a different command.
- **Patched npm dependencies**: live in `patches/` (`patchedDependencies` in `pnpm-workspace.yaml`). To edit one: `pnpm patch <pkg>@<version> --edit-dir <scratch>`, edit, then `scripts/agent/locked pod -- pnpm patch-commit <scratch>` and inspect the diff (drop bogus `deleted file` entries if pnpm emits them, then reinstall under the same lock).

## ArkoCore Code Map

Engine files live in `engine/ardiacore/src/ardia/core` (macOS calls through `crates/arko-engine`; shared web UI calls through `apps/browser/src`).

| Concern | Engine | Shared Web UI |
| --- | --- | --- |
| Windows, tab ownership | `ac_browser.h` (`WindowHost` in `ac_window_host*.mm`, `ACWebContentsDelegate` in `ac_web_contents_delegate.mm`, `TabBridge` in `ac_tab_bridge*.mm`), `ac_browser_window*.mm` | `state/tabs/chromeTabs.ts`, `state/tabs/liveTabs.ts` |
| Tab activation | `arkocore_window.mm` `-activateTab:`, `ac_window_host_tabs.mm` `ActiveTabChanged` | same |
| Focus guard (hidden instances) | `ac_window_host.mm` (`WindowHost` activation) | `crates/arko-app/src/cli`, `boot.rs` |
| Fullscreen | `ac_browser_window_exclusive_access.mm` (`ExclusiveAccessContext`), `ac_window_host_tabs.mm` `FullscreenChanged` | `components/window/ContentCard.tsx`, `state/tabs/pageState.ts` |
| Picture in Picture | `ac_picture_in_picture.mm`; background instances hide in-process PiP windows with `ac_invisible_window.mm`, whose `alphaValue` KVO pin unregisters on `NSWindowWillCloseNotification`; Dia controls in `engine/chromium/.../arko/pip/`; auto-PiP hook in `engine/ardiacore/apply.sh` | `state/media/pip.ts` |
| Passwords and autofill | `ac_password_prompt.mm`, `ac_browser_window.h` (`ACAutofillBubbleHandler`), `ac_autofill_trigger.mm` | `components/site/Prompts.tsx`, `site/Autofill.tsx` |
| Screen and tab sharing | `arkocore_tab_media.mm` (`TabSharingDelegateFor`), `ac_desktop_capture.mm` | `components/media/ShareBar.tsx`, `SharePicker.tsx` |
| Restore and discard | `engine/chromium/.../ac_tab_restore.cc`, `ac_tab_restore_history.cc` | `state/tabs/tabLifecycle.ts`, `state/windows/windows.ts` |
| Permissions | `ac_permissions.mm` | `state/site/permissions.ts`, `Prompts.tsx` |
| Page script | `ac_page_channel.mm`, `ac_page_channel_held.mm`, `renderer/ac_content_renderer_client.cc` | `crates/arko-engine/src/page_script.js` (`onPageMessage`) |

### Call Paths and Conventions

- **macOS call path**: `crates/arko-engine/src/commands.rs` -> `src/macos/bridge.mm` -> `public/ArkoCore.h` -> `arkocore_<class>.mm` or `ac_*` export -> `ac_*.mm`; events return via `events.rs`.
- **Linux/Windows shared UI path**: `engine.call("domain.verb", args)` -> desktop host routes -> `ac_*` exports (JSON replies).
- **Engine file layout**: one class, category, or concern per file. `ArkoCore.h` classes live in `arkocore_{engine,profile,window,tab}.mm` (categories in `arkocore_tab_<category>.mm`, app delegate hooks in `arkocore_hooks.mm`). Split files share ivars via one internal header (`arkocore_*_internal.h` or `ac_<domain>_internal.h` in `arko::<domain>_internal`).
- **Adding to `ArkoCore.h`**: one form per call; declare category methods in that category; new exported classes must match `ArkoCore*` (`arkocore.exports`). App and engine ship together so call new selectors directly (no `respondsToSelector:`).
- **Adding an `ac_*` engine call**:
  1. Write `AC_PROFILE_CALL(ac_<domain>_<verb>)` (or `AC_ARGS_CALL`) in `engine/chromium/src/chrome/browser/arko/ac_<domain>.cc` (add new files to `BUILD.gn`; `ac_engine.exports` exports every `ac_*`). Private-window calls carry `offTheRecord: true` and are refused unless marked `arko::OffTheRecord::kAllow`.
  2. Rebuild incrementally (`scripts/agent/engine-build`).
  3. Wire into `crates/arko-engine` (`commands.rs`, `src/macos/bridge.mm`, `desktop.rs`, `mock.rs`).
- **Page scripts**: macOS Chromium uses `crates/arko-engine/src/page_script.js`; macOS WebKit uses `crates/arko-app/assets/webkit/*.js`; Linux engine copies `packages/arkocore/ios/page_script.js` (`engine/ardiacore-linux/copies.tsv`, an engine-key input).
- **Keyboard shortcuts**: macOS menu and defaults live in `crates/arko-state/src/commands.rs`, `crates/arko-ui/src/keybindings.rs`, and `crates/arko-app/src/app_commands.rs`.
- **High-contention shared files**: re-read right before editing and keep edits small and additive in `app_commands.rs`, `control_protocol.rs`, `settings.rs`, `ArkoCore.h`, `arkocore_*.mm`, `ac_browser*.mm`, `commands.ts`, `App.tsx`, `theme.ts`.

## Product Design Decisions

- **AI only through the plugin**: the base browser has no AI feature and runs no AI code. AI ships as a first-party Plugins v3 plugin (#2462, #2463), off until enabled, and anything it needs becomes a public extension point. Phone exceptions (Browse for Me and Pinch to Summarize) are documented in the phone docs.
- **AI plugin UX**: reuse T3 Code's chat UX (timeline, streaming markdown, reasoning, work log, composer, copy, tables) with Arko's Liquid Glass styling — only user messages and the composer use Liquid Glass; AI answers and the timeline run full width with no background; composer tab chips have equal top/left inset; the send button sits concentric inside the capsule end cap.
- **Tab and sidebar UX (overrides legacy/Dia where they differ)**:
  - Long-hovering a dragged tab over another tab opens split view; its first menu option creates a tab group (toggleable in Settings). The hover timer starts immediately on hover and does not reset when the cursor stops.
  - In split view, dragging a tab reorders it or moves it to the other pane.
  - Pressing `Cmd+1`..`Cmd+N` twice on the active tab resets it (keyboard equivalent of double-clicking a pinned/bookmarked tab).
  - Dropping a tab from one group onto a tab in another group creates a nested group.
  - Dropped tabs and groups appear immediately; any post-drop delay is a bug.
  - Horizontal tabs have two modes (`simple` and `genius`) with previews in Settings.
  - The search box animates only on open and close, never while its contents change.
  - Onboarding pages swipe with the same code and feel as the profile switcher.
  - Pinned tabs and bookmarks are distinct concepts; Chrome's bookmarks model is the reference for bookmarks.
- **Motion follows frequency**: high-frequency interactions (tab rows, pinned tiles, folders/groups, toolbar buttons, menus, command bar, tab switches) must be tactile, instant, and snappy with zero bounce, squish, overshoot, or delay. Rare large transitions (sidebar open/close, onboarding, sheets) may use longer curves, soft springs, and glass. When unsure, keep it plain.
- **Site (`apps/site`) Liquid Glass**: replace blurs with WebGL clear Liquid Glass (light borders, consistent across surfaces), never apply glass to cards, keep live refraction updating behind glass at full frame rate without open flashes, and verify on mobile and desktop.
- **Dashboard (`apps/dashboard`)**: use progressive disclosure (overview cards and counts first, details on click, rare controls collapsed) and concise English; keep triage docs updated when pipeline data changes.
- **Licensing**: Arko's own source files are Apache-2.0 (`LICENSE.Apache-2.0`); distributed builds with the engine are GPL-3.0 (`LICENSE`, `NOTICE`) because the engine carries Helium's patches.
