#!/usr/bin/env bash
set -euo pipefail
usage="usage: [ARKO_ARCH=arm64|x86_64] scripts/release/check-packages.sh <dist> <version>  (the update zip holds exactly Arko.app with this build's id and version; the DMG holds exactly Arko.app and the Applications link)"
dist="${1:?$usage}"
version="${2:?$usage}"
root="$(cd "$(dirname "$0")/../.." && pwd -P)"
. "$root/scripts/lib/releases.sh"
stem="$(mac_asset_stem "$version")"
zip="$dist/$stem.zip"
dmg="$dist/$stem.dmg"
app_name="Arko.app"
status=0
fail() { echo "FAIL $*"; status=1; }
tops="$(zipinfo -1 "$zip" | cut -d/ -f1 | sort -u)"
[ "$tops" = "$app_name" ] || fail "$zip's top-level entries are '$(echo $tops)', not exactly $app_name (an install named otherwise, /Applications/Netnyahoo.app included, takes it by its CFBundleName, Arko)"
plist="$(mktemp)"
unzip -p "$zip" "$app_name/Contents/Info.plist" > "$plist" 2>/dev/null || fail "$zip has no $app_name/Contents/Info.plist"
[ "$(plutil -extract CFBundleIdentifier raw "$plist" 2>/dev/null)" = com.arko.browser ] || fail "$zip's app isn't com.arko.browser"
[ "$(plutil -extract CFBundleShortVersionString raw "$plist" 2>/dev/null)" = "$version" ] || fail "$zip's app isn't $version"
rm -f "$plist"
mnt="$(mktemp -d)"
hdiutil attach -nobrowse -readonly -mountpoint "$mnt" "$dmg" >/dev/null 2>&1 || fail "can't mount $dmg"
shown="$(ls "$mnt" | sort | tr '\n' ' ')"
[ "$shown" = "Applications Arko.app " ] || fail "$dmg shows '$shown', not exactly Arko.app and Applications"
[ "$(plutil -extract CFBundleShortVersionString raw "$mnt/Arko.app/Contents/Info.plist" 2>/dev/null)" = "$version" ] || fail "$dmg's Arko.app isn't $version"
hdiutil detach "$mnt" >/dev/null 2>&1 || true
[ "$status" = 0 ] && echo "packages ok: $zip holds $app_name (com.arko.browser $version); $dmg holds Arko.app"
exit "$status"
