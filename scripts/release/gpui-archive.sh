#!/usr/bin/env bash
set -euo pipefail

usage="usage: GPUI_TREE=<port checkout> scripts/release/gpui-archive.sh <dist> <framework> <cargo target dir> <version> <build number> <channel> <min macOS>
  Builds the GPUI app (crates/arko-app) with the port's scripts/build-gpui-macos.sh and lays it out as
  <dist>/Arko.xcarchive, the archive the React Native build makes: Arko.app as com.arko.browser with the
  executable Arko, the release version and build number, Sparkle.framework and the update keys, and
  dSYMs/Arko.app.dSYM. The sign phase (export-sign.sh, verify.sh) takes it unchanged.
  GPUI_TREE defaults to this checkout; GPUI_SKIP_BUILD=1 packages the binaries already in the target dir;
  SPARKLE_TARBALL names a local copy of the pinned Sparkle tarball instead of downloading it.
  ARKO_ARCH=x86_64 builds the Intel app (--target x86_64-apple-darwin, the mac-x64 engine) whose SUFeedURL is
  appcast-x86_64.xml beside the release's appcast.xml; arm64, the default, is the Apple Silicon app. Every
  binary it bundles must have the build's slice."
dist="${1:?$usage}"
framework="${2:?$usage}"
target="${3:?$usage}"
version="${4:?$usage}"
build="${5:?$usage}"
channel="${6:?$usage}"
min_macos="${7:?$usage}"
. "$(dirname "$0")/lib.sh"
arch="$(mac_arch)" || exit 1
rust_target="$(mac_rust_target "$arch")"
release_dir="$target${rust_target:+/$rust_target}/release"

sparkle_version=2.9.6
sparkle_sha=52bf9e88cdd972fc0c81501377a880e90d47031bd8ca5462488f843e2609e192
gpui="$(cd "${GPUI_TREE:-$root}" && pwd -P)"
release_plist="$root/crates/arko-app/resources/release/Info.plist"
release_entitlements="$root/crates/arko-app/resources/release/Arko.entitlements"
port_entitlements="$gpui/crates/arko-app/resources/Arko.entitlements"
archive="$dist/Arko.xcarchive"
app="$archive/Products/Applications/Arko.app"
work="$(mktemp -d "${TMPDIR:-/tmp}/ac-gpui-archive.XXXXXX")"
trap 'rm -rf "$work"' EXIT

[ -x "$gpui/scripts/build-gpui-macos.sh" ] && [ -f "$gpui/crates/arko-app/Cargo.toml" ] \
  || die "$gpui holds no GPUI port (crates/arko-app, scripts/build-gpui-macos.sh): set GPUI_TREE"
[[ "$target" == /* ]] || target="$PWD/$target"

echo "==> GPUI port"
port_commit="$(git -C "$gpui" rev-parse HEAD 2>/dev/null || echo unknown)"
port_dirty="$(git -C "$gpui" status --porcelain -- version.env crates Cargo.toml Cargo.lock engine third_party 2>/dev/null | awk 'NR <= 5' || true)"
echo "port $gpui at $port_commit${port_dirty:+ + uncommitted changes}"
if [ -n "$port_dirty" ] && [ "${GPUI_ALLOW_DIRTY:-0}" != 1 ]; then
  echo "$port_dirty" >&2
  die "the GPUI port has uncommitted changes (above): a release builds a commit (GPUI_ALLOW_DIRTY=1 for a local candidate)"
fi
cmp -s "$gpui/apps/browser/official-plugins.json" "$root/apps/browser/official-plugins.json" \
  || die "the port's apps/browser/official-plugins.json (compiled into the GPUI app) isn't this release's pin"
python3 -I - "$port_entitlements" "$release_entitlements" <<'PY' || die "the port's entitlements ask for something the release doesn't sign with (above)"
import plistlib, sys
port, *release = (plistlib.load(open(path, "rb")) for path in sys.argv[1:])
granted = {key for doc in release for key in doc}
missing = sorted(set(port) - granted)
if missing:
    sys.exit("error: the release isn't signed with these (crates/arko-app/resources/release/Arko.entitlements), so the GPUI app can't ask for them: " + ", ".join(missing))
PY

echo "==> Build the GPUI app (release)"
build_args=(--release --brand release --framework "$framework" --out "$work/out")
[ "$arch" = arm64 ] || build_args+=(--arch "$arch")
[ "${GPUI_SKIP_BUILD:-0}" = 1 ] && build_args+=(--skip-build)
(cd "$gpui" && ARKO_RELEASE_VERSION="$version" CARGO_TARGET_DIR="$target" CARGO_PROFILE_RELEASE_DEBUG=line-tables-only \
  CARGO_PROFILE_RELEASE_SPLIT_DEBUGINFO=packed "$gpui/scripts/build-gpui-macos.sh" "${build_args[@]}") > "$dist/gpui-build.log" 2>&1 \
  || { grep -E -A12 "^(error|warning: unused)" "$dist/gpui-build.log" | awk 'NR <= 80' >&2; tail -15 "$dist/gpui-build.log" >&2; die "the GPUI app didn't build ($dist/gpui-build.log)"; }
built="$work/out/Arko.app"
[ -x "$built/Contents/MacOS/arko" ] || die "build-gpui-macos.sh made no Contents/MacOS/arko"
[ -f "$built/Contents/Resources/Extensions/ublock/manifest.json" ] || die "the GPUI app has no uBlock Origin (no network for ubo.sh?)"
[ -f "$built/Contents/Resources/ContentRules/rulesets.json" ] || die "the GPUI app has no WebKit content rules"
[ -d "$built/Contents/Resources/HSTS" ] || die "the GPUI app has no HSTS preload list"
[ -L "$built/Contents/Frameworks/Chromium Framework.framework" ] && die "the engine is linked, not bundled"
[ -x "$built/Contents/Frameworks/Chromium Framework.framework/Chromium Framework" ] || die "the GPUI app has no Chromium Framework"
for binary in "$built/Contents/MacOS/arko" "$built/Contents/Frameworks/Chromium Framework.framework/Chromium Framework"; do
  slices="$(lipo -archs "$binary" 2>/dev/null || true)"
  [[ " $slices " == *" $arch "* ]] || die "${binary#"$built/"} is ${slices:-not Mach-O}, with no $arch slice for the $arch app"
done

echo "==> Lay it out as the release archive"
rm -rf "$archive"
mkdir -p "$(dirname "$app")" "$archive/dSYMs"
ditto "$built" "$app"
mv "$app/Contents/MacOS/arko" "$app/Contents/MacOS/Arko"
rm -rf "$app/Contents/_CodeSignature"

echo "==> Sparkle $sparkle_version"
tarball="${SPARKLE_TARBALL:-$work/Sparkle-$sparkle_version.tar.xz}"
if [ -z "${SPARKLE_TARBALL:-}" ]; then
  curl -fsSL --retry 3 -o "$tarball" "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz" \
    || die "couldn't download Sparkle $sparkle_version"
fi
[ "$(shasum -a 256 "$tarball" | awk '{ print $1 }')" = "$sparkle_sha" ] || die "$(basename "$tarball") doesn't match its pinned SHA-256"
mkdir -p "$work/sparkle"
tar -xJf "$tarball" -C "$work/sparkle" Sparkle.framework
[ -f "$work/sparkle/Sparkle.framework/Versions/B/Sparkle" ] || die "the Sparkle tarball holds no Sparkle.framework"
ditto "$work/sparkle/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
codesign --verify --deep --strict "$app/Contents/Frameworks/Sparkle.framework" || die "Sparkle.framework's own signature doesn't verify"

echo "==> Info.plist"
plist="$app/Contents/Info.plist"
set_string() { plutil -replace "$1" -string "$2" "$plist" || die "couldn't set $1"; }
set_string CFBundleIdentifier com.arko.browser
set_string CFBundleExecutable Arko
set_string CFBundleName Arko
set_string CFBundleDisplayName Arko
set_string CFBundleShortVersionString "$version"
set_string CFBundleVersion "$build"
set_string LSMinimumSystemVersion "$min_macos"
set_string ACUpdateChannel "$channel"
set_string ArkoMacApp gpui
set_string ArkoGpuiCommit "$port_commit"
python3 -I - "$release_plist" "$plist" SUFeedURL SUPublicEDKey SUEnableAutomaticChecks SUAutomaticallyUpdate \
  SUScheduledCheckInterval ACReleaseNotesURL ACFeedbackURL ACFeedbackEmail ACVideoTourURL \
  NSCalendarsFullAccessUsageDescription CFBundleLocalizations <<'PY' || die "the update and app keys didn't carry over from crates/arko-app/resources/release/Info.plist (above)"
import plistlib, sys
source_path, target_path, *keys = sys.argv[1:]
source = plistlib.load(open(source_path, "rb"))
target = plistlib.load(open(target_path, "rb"))
for key in keys:
    if key not in source:
        sys.exit(f"error: the release Info.plist has no {key}")
    if "$(" in repr(source[key]):
        sys.exit(f"error: {key} in the release Info.plist is a build setting ({source[key]!r})")
    target[key] = source[key]
with open(target_path, "wb") as handle:
    plistlib.dump(target, handle)
PY
if [ "$arch" != arm64 ]; then
  set_string SUFeedURL "$(mac_feed_url "$(plutil -extract SUFeedURL raw "$plist")" "$arch")"
fi
plutil -lint -s "$plist" || die "the GPUI app's Info.plist doesn't read"

echo "==> Symbols"
dsym_src="$release_dir/arko.dSYM"
if [ ! -d "$dsym_src" ]; then
  dsymutil "$release_dir/arko" -o "$work/arko.dSYM" > "$dist/dsymutil.log" 2>&1 || die "no arko.dSYM and dsymutil failed ($dist/dsymutil.log)"
  dsym_src="$work/arko.dSYM"
fi
dsym="$archive/dSYMs/Arko.app.dSYM"
ditto "$dsym_src" "$dsym"
mv "$dsym/Contents/Resources/DWARF/arko" "$dsym/Contents/Resources/DWARF/Arko"
plutil -replace CFBundleIdentifier -string com.apple.xcode.dsym.com.arko.browser "$dsym/Contents/Info.plist" 2>/dev/null || true
codesign --remove-signature "$app/Contents/MacOS/Arko" 2>/dev/null || true
strip "$app/Contents/MacOS/Arko" || die "strip failed on Contents/MacOS/Arko"
binary_uuids="$(dwarfdump --uuid "$app/Contents/MacOS/Arko" | awk '{ print $2 }' | sort)"
dsym_uuids="$(dwarfdump --uuid "$dsym/Contents/Resources/DWARF/Arko" | awk '{ print $2 }' | sort)"
[ -n "$binary_uuids" ] && [ "$binary_uuids" = "$dsym_uuids" ] || die "the dSYM ($dsym_uuids) isn't the executable's ($binary_uuids)"

echo "==> Sign ad hoc (the sign phase signs it Developer ID)"
codesign --force --sign - "$app"
codesign --verify --strict "$app" || die "the archived GPUI app doesn't verify"
{
  echo "mac app gpui"
  echo "gpui port $port_commit${port_dirty:+ + uncommitted changes}"
  echo "sparkle $sparkle_version"
  [ "$arch" = arm64 ] || echo "arch $arch"
} >> "$dist/provenance.txt"
echo "archived $app (GPUI, com.arko.browser $version build $build, $channel${rust_target:+, $arch})"
