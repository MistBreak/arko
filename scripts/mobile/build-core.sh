#!/bin/bash
# Builds the iPhone Rust core into packages/mobile-core/ArkoMobileFFI.xcframework and regenerates the Swift bindings.
# Usage: scripts/mobile/build-core.sh [--force] [--device-only|--sim-only] [--profile <name>] [--check|--print-hash]
# Honors CARGO_TARGET_DIR, ARKO_MOBILE_PROFILE, ARKO_MOBILE_SIM_ONLY and TMPDIR. Skips the build when no input changed since the last run.
# --check builds nothing and fails when the XCFramework is missing or older than the Rust inputs.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
package="$root/packages/mobile-core"
force=0
check=0
print_hash=0
profile="${ARKO_MOBILE_PROFILE:-mobile}"
if [[ "${ARKO_MOBILE_SIM_ONLY:-0}" == "1" ]]; then
  targets=(aarch64-apple-ios-sim)
else
  targets=(aarch64-apple-ios aarch64-apple-ios-sim)
fi
while (($#)); do
  case "$1" in
    --force) force=1 ;;
    --device-only) targets=(aarch64-apple-ios) ;;
    --sim-only) targets=(aarch64-apple-ios-sim) ;;
    --profile) shift; profile="${1:?--profile needs a value}" ;;
    --profile=*) profile="${1#--profile=}" ;;
    --check) check=1 ;;
    --print-hash) print_hash=1 ;;
    -h|--help) sed -n '2,5p' "$0"; exit 0 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
  shift
done

case "$profile" in
  dev) profile_dir=debug ;;
  *) profile_dir="$profile" ;;
esac

. "$root/scripts/lib/cargo-path.sh"
arko_cargo_on_path cargo rustc

target_dir="${CARGO_TARGET_DIR:-$root/target}"
work=""
bindgen_build=""
cleanup() {
  if [[ -n "$bindgen_build" ]]; then
    kill -- "-$bindgen_build" 2>/dev/null || true
    wait "$bindgen_build" 2>/dev/null || true
  fi
  if [[ -n "$work" ]]; then
    rm -rf "$work"
  fi
}
trap cleanup EXIT
hash_file="$package/.inputs-hash"
framework="$package/ArkoMobileFFI.xcframework"
generated="$package/Sources/ArkoMobile/ArkoMobile.swift"

inputs_hash() {
  local omnibox_inputs=(packages/core/src/tlds.ts packages/core/src/bangList.json) rustc_version
  cd "$root"
  rustc_version=$(arko_rustc_version) || return 1
  {
    printf '%s\n' "$profile" "${targets[@]}" "$rustc_version"
    git ls-files -s -- Cargo.toml Cargo.lock rust-toolchain.toml scripts/mobile/build-core.sh scripts/lib/cargo-path.sh \
      crates/arko-mobile crates/arko-flight-recorder crates/arko-mobile-store crates/arko-mobile-sync crates/arko-mobile-ux crates/arko-browsing-core crates/arko-omnibox crates/arko-content-rules crates/arko-theme \
      crates/arko-sync-merge crates/arko-sync-protocol crates/arko-uniffi-bindgen packages/core-rs "${omnibox_inputs[@]}"
    git diff --no-ext-diff -- Cargo.toml Cargo.lock crates packages/core-rs scripts/mobile/build-core.sh scripts/lib/cargo-path.sh "${omnibox_inputs[@]}"
    git ls-files --others --exclude-standard -- crates packages/core-rs | while read -r file; do
      shasum -a 256 "$file"
    done
  } | shasum -a 256 | cut -d' ' -f1
}

if [[ $print_hash -eq 1 ]]; then
  inputs_hash
  exit 0
fi

if [[ $check -eq 1 ]]; then
  if [[ "${ARKO_MOBILE_PREBUILT:-0}" == "1" ]]; then
    if [[ ! -d "$framework" || ! -f "$generated" || ! -f "$hash_file" ]]; then
      echo "error: the prebuilt mobile core is incomplete. Run scripts/mobile/build-core.sh, then build again."
      exit 1
    fi
    echo "mobile core is prebuilt"
    exit 0
  fi
  if ! command -v rustc >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
    echo "warning: can't check the mobile core without rustc and git; build it with scripts/mobile/build-core.sh"
    exit 0
  fi
  if [[ ! -d "$framework" || ! -f "$generated" || ! -f "$hash_file" ]]; then
    echo "error: the mobile core isn't built. Run scripts/mobile/build-core.sh, then build again."
    exit 1
  fi
  wanted="$(inputs_hash)"
  if [[ "$(cat "$hash_file")" != "$wanted" ]]; then
    echo "error: ArkoMobileFFI.xcframework is older than the Rust sources. Run scripts/mobile/build-core.sh, then build again."
    exit 1
  fi
  echo "mobile core is up to date ($wanted)"
  exit 0
fi

wanted="$(inputs_hash)"
if [[ $force -eq 0 && -f "$hash_file" && -d "$framework" && -f "$generated" && "$(cat "$hash_file")" == "$wanted" ]]; then
  echo "mobile core is up to date ($wanted)"
  exit 0
fi

export IPHONEOS_DEPLOYMENT_TARGET=18.0
export SOURCE_DATE_EPOCH=0
export ZERO_AR_DATE=1
export CARGO_INCREMENTAL="${CARGO_INCREMENTAL:-0}"
export CARGO_NET_GIT_FETCH_WITH_CLI="${CARGO_NET_GIT_FETCH_WITH_CLI:-true}"
export CARGO_NET_RETRY="${CARGO_NET_RETRY:-5}"
export CARGO_HTTP_TIMEOUT="${CARGO_HTTP_TIMEOUT:-30}"
export GIT_HTTP_LOW_SPEED_LIMIT="${GIT_HTTP_LOW_SPEED_LIMIT:-1000}"
export GIT_HTTP_LOW_SPEED_TIME="${GIT_HTTP_LOW_SPEED_TIME:-30}"
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$root=/arko --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo"

cd "$root"
set -m
cargo build --locked --config 'profile.dev.package."*".opt-level=0' -p arko-uniffi-bindgen &
bindgen_build=$!
set +m
for target in "${targets[@]}"; do
  cargo build --locked --profile "$profile" --target "$target" -p arko-mobile
done
wait "$bindgen_build"
bindgen_build=""
bindgen="$target_dir/debug/uniffi-bindgen-swift"

tmp_root="${TMPDIR:-/tmp}"
tmp_root="${tmp_root%/}"
work="$(mktemp -d "$tmp_root/arko-mobile-core.XXXXXX")"
mkdir -p "$work/generated" "$work/headers/ArkoMobileFFI"
bindgen_lib="$target_dir/${targets[0]}/$profile_dir/libarko_mobile.a"
"$bindgen" --swift-sources --headers -c crates/arko-mobile/uniffi-roots.toml "$bindgen_lib" "$work/generated"
cp "$work/generated/arko_mobileFFI.h" "$work/headers/ArkoMobileFFI/"
printf 'module ArkoMobileFFI {\n    header "arko_mobileFFI.h"\n    export *\n}\n' > "$work/headers/ArkoMobileFFI/module.modulemap"

libraries=()
for target in "${targets[@]}"; do
  libraries+=(-library "$target_dir/$target/$profile_dir/libarko_mobile.a" -headers "$work/headers")
done
xcodebuild -create-xcframework "${libraries[@]}" -output "$work/ArkoMobileFFI.xcframework" >/dev/null
lock="$(git rev-parse --absolute-git-dir)/mobile-core.lock"
lockf -s -k -t 120 "$lock" /bin/bash -euc '
  work=$1 framework=$2 generated=$3 hash_file=$4 wanted=$5
  mkdir -p "$(dirname "$generated")"
  rm -f "$hash_file"
  rm -rf "$framework"
  mv "$work/ArkoMobileFFI.xcframework" "$framework"
  mv "$work/generated/ArkoMobile.swift" "$generated"
  printf "%s\n" "$wanted" > "$hash_file"
' publish "$work" "$framework" "$generated" "$hash_file" "$wanted"

for target in "${targets[@]}"; do
  size="$(stat -f %z "$target_dir/$target/$profile_dir/libarko_mobile.a")"
  echo "$target libarko_mobile.a $((size / 1048576)) MiB"
done
echo "built $framework"
