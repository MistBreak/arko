#!/usr/bin/env bash
set -euo pipefail

usage="usage: [ARKO_ARCH=arm64|x86_64] scripts/release/verify.sh <exported Arko.app> <archive> <version> <build number>"
app="${1:?$usage}"
archive="${2:?$usage}"
version="${3:?$usage}"
release_build="${4:?$usage}"
. "$(dirname "$0")/lib.sh"
channel="$(channel_of "$version")"
arch="$(mac_arch)" || exit 1
fwv="$(cd "$app/Contents/Frameworks/Chromium Framework.framework/Versions/Current" && pwd -P)"

echo "==> Verify"
verify_work="$(mktemp -d "${TMPDIR:-/tmp}/ac-verify.XXXXXX")"
pinned="$verify_work/pinned"
mkdir -p "$pinned"
deep_pid=""
plugins_pid=""
cleanup_verify() {
  if [ -n "$deep_pid" ]; then
    kill "$deep_pid" 2>/dev/null || true
    wait "$deep_pid" 2>/dev/null || true
  fi
  if [ -n "$plugins_pid" ]; then
    kill "$plugins_pid" 2>/dev/null || true
    wait "$plugins_pid" 2>/dev/null || true
  fi
  rm -rf "$verify_work"
}
trap cleanup_verify EXIT
codesign --verify --deep --strict "$app" > "$verify_work/deep.log" 2>&1 &
deep_pid=$!
(
  python3 -I "$root/scripts/release/official-plugins.py" fixtures "$pinned" >/dev/null \
    || { echo "error: the pinned official plugins couldn't be fetched and verified against the pin" >&2; exit 1; }
  "$root/scripts/release/official-signatures.sh" "$pinned" \
    || { echo "error: a pinned official plugin has a program whose signature is invalid or another team's" >&2; exit 1; }
) > "$verify_work/plugins.log" 2>&1 &
plugins_pid=$!
[ -d "$archive/dSYMs/Arko.app.dSYM" ] || die "the archive has no Arko.app.dSYM"
entitlements() { codesign -d --entitlements - --xml "$1" 2>/dev/null; }
info() { plutil -extract "$1" raw "$app/Contents/Info.plist" 2>/dev/null; }
[ "$(info ArkoMacApp)" = gpui ] || die "ArkoMacApp is '$(info ArkoMacApp)', not gpui"
[ "$(info CFBundleIdentifier)" = com.arko.browser ] || die "bundle id is $(info CFBundleIdentifier)"
[ "$(info CFBundleExecutable)" = Arko ] || die "executable is $(info CFBundleExecutable)"
[ "$(info CFBundleShortVersionString)" = "$version" ] || die "CFBundleShortVersionString is $(info CFBundleShortVersionString)"
[ "$(info CFBundleVersion)" = "$release_build" ] || die "CFBundleVersion is $(info CFBundleVersion), not $release_build"
[ "$(info ACUpdateChannel)" = "$channel" ] || die "ACUpdateChannel is '$(info ACUpdateChannel)', not $channel"
required_keys=(SUFeedURL SUPublicEDKey NSCameraUsageDescription NSMicrophoneUsageDescription
  NSBluetoothAlwaysUsageDescription NSLocationUsageDescription NSLocalNetworkUsageDescription
  ArkoGpuiCommit NSCalendarsFullAccessUsageDescription ACReleaseNotesURL)
for key in "${required_keys[@]}"; do
  [ -n "$(info "$key")" ] || die "Info.plist has no $key"
done
[ -d "$app/Contents/Frameworks/Sparkle.framework" ] || die "no Sparkle.framework"
release_plist="$root/crates/arko-app/resources/release/Info.plist"
release_feed="$(plutil -extract SUFeedURL raw "$release_plist")"
[ "$arch" = arm64 ] || release_feed="$(mac_feed_url "$release_feed" "$arch")"
[ "$(info SUFeedURL)" = "$release_feed" ] || die "the GPUI app's feed is $(info SUFeedURL), not the $arch release's $release_feed ($release_plist)"
[ "$(info SUPublicEDKey)" = "$(plutil -extract SUPublicEDKey raw "$release_plist")" ] || die "the GPUI app's update key isn't the release's ($release_plist)"
[ ! -e "$app/Contents/Helpers/ArkoPluginHost" ] || die "the retired plugin host is still in the app"
[ -f "$app/Contents/Resources/HSTS/subdomains.hosts" ] || [ -n "$(ls "$app/Contents/Resources/HSTS" 2>/dev/null)" ] || die "the GPUI app has no HSTS preload list"
[ ! -e "$app/Contents/Helpers/ArkoFairPlay.app" ] || die "the removed FairPlay helper is still in the app"
[ -f "$app/Contents/embedded.provisionprofile" ] || die "no Developer ID provisioning profile (keychain groups need it)"
[ ! -e "$app/Contents/Resources/Plugins" ] || [ "$(ls -A "$app/Contents/Resources/Plugins")" = "arko-chat" ] || die "the app bundles unexpected plugins; official plugins other than arko-chat are fetched on Install"
! plutil -extract ArkoBuiltInPlugins json -o /dev/null "$app/Contents/Info.plist" 2>/dev/null || die "Info.plist still lists built-in plugins"
recorded_pin="$(plutil -extract ArkoOfficialPlugins json -o - "$app/Contents/Info.plist" 2>/dev/null || true)"
[ -n "$recorded_pin" ] || die "Info.plist has no ArkoOfficialPlugins, so Install has nothing to fetch and verify against"
expected_pin="$(python3 -I "$root/scripts/release/official-plugins.py" signed-pin)"
python3 -I -c 'import json, sys; sys.exit(0 if json.loads(sys.argv[1]) == json.loads(sys.argv[2]) else 1)' "$recorded_pin" "$expected_pin" \
  || die "Info.plist's ArkoOfficialPlugins isn't apps/browser/official-plugins.json"
recorded_registry="$(plutil -extract ArkoProgramRegistry json -o - "$app/Contents/Info.plist" 2>/dev/null || true)"
[ -n "$recorded_registry" ] || die "Info.plist has no ArkoProgramRegistry"
python3 -I "$root/scripts/release/official-plugins.py" verify-registry "$recorded_registry" \
  || die "Info.plist's ArkoProgramRegistry doesn't match the pin's reserved programs and legacy installs"
[ -f "$app/Contents/Resources/Extensions/ublock/manifest.json" ] || die "no uBlock Origin in the app"
[ -f "$app/Contents/Resources/ContentRules/rulesets.json" ] || die "no WebKit content rules in the app"
for file in "$root"/LICENSE* "$root/NOTICE"; do
  cmp -s "$file" "$app/Contents/Resources/Licenses/$(basename "$file")" || die "the app lacks $(basename "$file") in Contents/Resources/Licenses"
done
designated="$(codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => //p')"
[[ "$designated" == *'identifier "com.arko.browser"'* && "$designated" == *"subject.OU] = U5L5T3NGVV"* ]] \
  || die "designated requirement: $designated"
app_ents="$(entitlements "$app")"
for group in webauthn unexportable-keys secure-payment-confirmation; do
  [[ "$app_ents" == *"U5L5T3NGVV.com.arko.browser.$group"* ]] || die "the app lacks the keychain group …$group"
done
if grants_browser_passkeys "$app/Contents/embedded.provisionprofile"; then
  [[ "$app_ents" == *web-browser.public-key-credential* ]] || die "the profile grants browser passkeys but the app isn't signed with them"
else
  [[ "$app_ents" != *web-browser.public-key-credential* ]] || die "the app is signed with com.apple.developer.web-browser.public-key-credential, which its profile doesn't grant"
fi
for helper in "$fwv"/Helpers/*"Renderer).app" "$fwv"/Helpers/*"GPU).app"; do
  [[ "$(entitlements "$helper")" == *cs.allow-jit* ]] || die "$(basename "$helper") lost allow-jit"
done
for helper in "$fwv"/Helpers/*"Alerts).app"; do
  for key in CFBundleName CFBundleDisplayName; do
    [[ "$(plutil -extract "$key" raw "$helper/Contents/Info.plist")" == Arko ]] || die "$(basename "$helper") has $key $(plutil -extract "$key" raw "$helper/Contents/Info.plist" 2>&1), not Arko: the notification prompt names it"
  done
done
python3 -I "$root/scripts/lib/rebrand_chromium_paks.py" --verify "$fwv/Resources" \
  || die "the framework's pak resources still carry upstream branding (above)"
while IFS= read -r -d '' code; do
  details="$(codesign -dvv "$code" 2>&1)"
  [[ "$details" == *"TeamIdentifier=U5L5T3NGVV"* && "$details" == *"Authority=Developer ID Application"* \
    && "$details" == *"Timestamp="* ]] || die "$code isn't Developer ID-signed with a timestamp"
  [[ "$(entitlements "$code")" != *get-task-allow* ]] || die "$code has get-task-allow"
done < <(find "$app" \( -name "*.app" -o -name "*.framework" -o -name "*.dylib" -o -name "*.xpc" -o -name "*.plugin" \
  -o -path "*/Helpers/*" -type f -perm -u+x -o -path "*/MacOS/*" -type f \) -print0)
if [ "$arch" != arm64 ]; then
  while IFS= read -r -d '' code; do
    slices="$(lipo -archs "$code" 2>/dev/null)" || continue
    [[ " $slices " == *" $arch "* ]] || die "${code#"$app/"} is $slices, with no $arch slice for the $arch app"
  done < <(find "$app" -type f -perm -u+x -print0)
  echo "every Mach-O executable in the app has a $arch slice"
fi
deep_rc=0
wait "$deep_pid" || deep_rc=$?
deep_pid=""
if [ "$deep_rc" != 0 ]; then
  cat "$verify_work/deep.log" >&2
  exit "$deep_rc"
fi
plugins_rc=0
wait "$plugins_pid" || plugins_rc=$?
plugins_pid=""
if [ "$plugins_rc" != 0 ]; then
  cat "$verify_work/plugins.log" >&2
  exit "$plugins_rc"
fi
cat "$verify_work/plugins.log"
