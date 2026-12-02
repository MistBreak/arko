---
name: arko-browser
description: Control the live Arko desktop browser (tabs, Spaces, Split View, deterministic [e1]..[e95] DOM inspection, clicks/form fills, JS evaluation, console logs, screenshots, and logged-in web app sessions) via the local `arko` CLI.
---

# Arko Browser Automation (`arko` CLI)

Use the `arko` CLI to inspect and operate the user's live **Arko Browser** instance, reusing their existing Spaces, open tabs, and authenticated web sessions.

## Launcher

Prefer the installed launcher (auto-launches Arko if it is not running):

```bash
arko="$HOME/.local/bin/arko"
# Fallback if ~/.local/bin/arko is not yet installed:
# arko="node $HOME/.arko/bin/arko-cli.cjs"
```

## Standard Agent Loop

Follow **status/tabs → open/switch → inspect → act → verify**:

1. **Check browser state & open tabs**
   ```bash
   "$arko" status
   "$arko" tabs
   "$arko" spaces
   ```

2. **Open or navigate to a URL / search query**
   ```bash
   "$arko" open "https://example.com"
   # Side-by-side Split View on the right pane:
   "$arko" open "http://localhost:3000" --target split-right
   ```

3. **Observe interactive elements (`[e1]..[e95]`) or read clean Markdown**
   ```bash
   "$arko" inspect
   "$arko" inspect --filter "login" --scope full
   "$arko" read
   "$arko" extract links --filter "docs"
   "$arko" extract tables
   ```

4. **Interact deterministically using `[ref]` IDs from `inspect`**
   > Always re-run `inspect` after navigation, modal open, or dropdown expansion before clicking new refs.
   ```bash
   "$arko" click e3
   "$arko" fill e5 "search keywords" --enter
   "$arko" select e7 "Option Label"
   "$arko" check e9
   "$arko" hover e4
   "$arko" press Escape
   "$arko" scroll down
   "$arko" wait "Success" --ms 3000
   ```

5. **Visual verification, console debugging & custom JS**
   ```bash
   # Saves live JPEG screenshot to disk and prints only the file path (zero Base64 bloat):
   shot_path=$("$arko" screenshot -o /tmp/arko-verify.jpg)
   # Read console.error / console.warn & HTTP 4xx/5xx failures (ideal for localhost debugging):
   "$arko" console
   # Evaluate JS expression inside the active web tab:
   "$arko" eval "({ title: document.title, path: location.pathname })"
   ```

## Multi-Tab, Space & Split View Management

```bash
"$arko" space switch work
"$arko" tab switch <tabId>
"$arko" tab close --match "bilibili"
"$arko" tab group --match "github" --title "PR Review" --color indigo
"$arko" view open_split --tab <tabId>
"$arko" view reload
```

## Zero-OAuth Logged-In App Context

Read context from web apps the user is already signed into inside Arko:

```bash
"$arko" connected github "open pull requests"
"$arko" connected gmail "unread"
"$arko" connected google-calendar
```

## Guardrails & Notes

- **Target specific tabs**: Pass `--tab <tabId>` to any command (`inspect`, `click`, `fill`, `read`, `screenshot`, `eval`, `console`) to operate on a specific tab without switching focus.
- **Sensitive Site Protection**: Banking, payment, and password-manager domains (as well as password/CVV/OTP inputs) are automatically blocked when Sensitive Site Protection is enabled in Arko Settings.
- **MCP Server Mode**: For GUI clients without shell access (e.g. Claude Desktop), configure stdio MCP with `"command": "arko", "args": ["mcp"]`.
