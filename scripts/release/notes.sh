#!/usr/bin/env bash
set -euo pipefail

usage="usage: scripts/release/notes.sh <version> <notes body file> <min macOS> [--notarized] [--video <id>] [--engine-source <url>] [--app-source <commit>] [--zh-body <file>]  (prints the GitHub release notes)"
version="${1:?$usage}"
body="${2:?$usage}"
min_macos="${3:?$usage}"
shift 3
notarized=0
video=""
engine_source=""
app_source=""
zh_body=""
while [ $# -gt 0 ]; do
  case "$1" in
    --notarized) notarized=1 ;;
    --video) video="${2:?$usage}"; shift ;;
    --engine-source) engine_source="${2:?$usage}"; shift ;;
    --zh-body) zh_body="${2:?$usage}"; shift ;;
    --app-source)
      app_source="${2:?$usage}"
      shift
      [[ "$app_source" =~ ^[0-9a-f]{40}$ ]] || { echo "error: --app-source is a full commit SHA, got '$app_source'" >&2; exit 1; }
      ;;
    *) echo "error: unknown option $1 ($usage)" >&2; exit 1 ;;
  esac
  shift
done
. "$(dirname "$0")/lib.sh"

if [ -z "$zh_body" ] && [ -f "$root/apps/site/src/content/release-notes/zh/$version.md" ]; then
  zh_body="$root/apps/site/src/content/release-notes/zh/$version.md"
fi

channel="$(channel_of "$version")"
site_base="${RELEASE_NOTES_URL%/release-notes}"

if [ "$channel" = nightly ]; then
  updates_line="A nightly: every fix the day it lands, tested less than a stable release. It updates to newer nightlies and stables (Arko › Check for Updates…); Settings › General › Update channel switches back to Stable, which never downgrades. Every release's notes: $RELEASE_NOTES_URL"
  zh_updates_line="Nightly 预览版包含当日最新改动，可通过「Arko › 检查更新…」升级至后续预览版或稳定版；也可在「设置 › 通用 › 更新通道」切回稳定版。"
else
  updates_line="Earlier versions update automatically (Arko › Check for Updates…). Every release's notes: $RELEASE_NOTES_URL"
  zh_updates_line="旧版本可通过菜单「Arko › 检查更新…」自动升级。完整更新日志：$RELEASE_NOTES_URL#$version"
fi

if [ "$notarized" = 1 ]; then
  install_line="Apple Silicon, macOS $min_macos or later. Signed with Developer ID and notarized by Apple: download, drag it to Applications, open it."
  zh_install_line="支持搭载 Apple Silicon 的 Mac（macOS $min_macos 或更高版本），已完成 Apple Developer ID 签名与公证：下载并打开 DMG，将 Arko 拖入「应用程序」即可使用。"
else
  install_line="Apple Silicon, macOS $min_macos or later. Signed without Apple notarization: if macOS blocks first launch, click Done, then open System Settings › Privacy & Security › Open Anyway (or run \`xattr -dr com.apple.quarantine /Applications/Arko.app\`). On Windows 10 & 11 (x64 / Arm64), if SmartScreen appears, choose More info › Run anyway."
  zh_install_line="macOS（Apple Silicon，macOS $min_macos 或更高版本）：下载打开 DMG 并将 Arko 拖入「应用程序」；首次启动如遇系统安全拦截，请前往「系统设置 → 隐私与安全性」点击“仍要打开”（或执行 \`xattr -dr com.apple.quarantine /Applications/Arko.app\`）。Windows 10 / 11（x64 / Arm64）：首次运行安装程序如遇 SmartScreen 提示，点击「更多信息 (More info) → 仍要运行 (Run anyway)」。"
fi

source_line="This build's source, with the engine's patches and build scripts: $REPO_URL/tree/v$version (LICENSE and NOTICE there cover the licenses)."
[ -n "$app_source" ] && source_line="This build's app is the native rewrite, built from $REPO_URL/tree/$app_source; its release scripts, signing and notes are at $REPO_URL/tree/v$version (LICENSE and NOTICE in both cover the licenses)."
[ -n "$engine_source" ] && source_line="$source_line The engine's Helium and uBlock sources as built, and where Chromium's is: $engine_source"

cat "$body"
[ -n "$video" ] && printf '\n## Before and after\n\nThe fixes, filmed on the previous release and on this one: %s\n' "$site_base/release-videos/$video.mp4"
cat <<EOF

## Install

$install_line

$updates_line

## Source

$source_line

---

<details>
<summary><b>🇨🇳 简体中文说明与安装指南（点击展开）</b></summary>
EOF

if [ -n "$zh_body" ] && [ -f "$zh_body" ]; then
  printf '\n'
  awk 'BEGIN{fm=0} NR==1 && $0=="---"{fm=1; next} fm==1 && $0=="---"{fm=0; next} fm==0{print}' "$zh_body"
fi

cat <<EOF

### 安装与校验

$zh_install_line

$zh_updates_line

[中文官网]($site_base/zh/) · [中文下载页]($site_base/zh/downloads/) · [版本更新日志]($RELEASE_NOTES_URL#$version) · [构建源码]($REPO_URL/tree/v$version)

</details>
EOF
