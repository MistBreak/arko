#!/usr/bin/env bash
set -uo pipefail
usage='usage: scripts/engine/linux-fixtures.sh [--shard I/N] [--jobs N] [--logs DIR]'
jobs=$(nproc)
logs=""
shard=1
shards=1
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) echo "$usage"; exit 0 ;;
    --jobs) jobs=$2; shift 2 ;;
    --logs) logs=$2; shift 2 ;;
    --shard) case "$2" in */*) shard=${2%/*}; shards=${2#*/} ;; *) echo "$usage" >&2; exit 64 ;; esac; shift 2 ;;
    *) echo "$usage" >&2; exit 64 ;;
  esac
done
if ! [[ "$shard" =~ ^[0-9]+$ && "$shards" =~ ^[0-9]+$ ]] || [ "$shard" -lt 1 ] || [ "$shard" -gt "$shards" ]; then
  echo "$usage" >&2
  exit 64
fi
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1
[ -n "$logs" ] || logs=$(mktemp -d)
mkdir -p "$logs"
export PYTHONDONTWRITEBYTECODE=1
failed=()
names=()

start() {
  local name=$1
  shift
  names+=("$name")
  (
    started=$(date +%s)
    timeout 900 "$@" >"$logs/$name.log" 2>&1
    echo "$? $(( $(date +%s) - started ))" >"$logs/$name.status"
  ) &
}

report() {
  wait
  local name status seconds
  for name in "${names[@]}"; do
    read -r status seconds <"$logs/$name.status"
    if [ "$status" -eq 0 ]; then
      echo "ok    ${seconds}s  $name"
    else
      echo "FAIL  ${seconds}s  $name (exit $status, $logs/$name.log)"
      tail -40 "$logs/$name.log" | sed 's/^/      /'
      failed+=("$name")
    fi
  done
  names=()
}

mine() {
  awk -v shard="$shard" -v shards="$shards" '(NR - 1) % shards == shard - 1'
}

start arkocore-linux-bootstrap node --test engine/arkocore-linux/tests/bootstrap.test.mjs
suites=$(printf '%s\n' patches-build-tests:engine/patches/build/tests chromium-arko-tests:engine/chromium/src/chrome/browser/arko/tests arkocore-desktop-tests:engine/arkocore-desktop/tests | mine)
for suite in $suites; do
  start "${suite%%:*}" python3 -m unittest discover -s "${suite#*:}"
done
report

modules=$(cd engine/arkocore-linux/tests && ls test_*.py | sed 's/\.py$//' | mine)
if [ -n "$modules" ]; then
  started=$(date +%s)
  results=$(cd engine/arkocore-linux/tests && printf '%s\n' $modules | xargs -P "$jobs" -I{} sh -c \
    'begun=$(date +%s); timeout 600 python3 -m unittest {} >"$1/arkocore-linux-{}.log" 2>&1; echo "$? {} $(( $(date +%s) - begun ))"' sh "$logs")
  module_failures=$(awk '$1 != 0 { print $2 }' <<<"$results")
  if [ -z "$module_failures" ]; then
    echo "ok    $(( $(date +%s) - started ))s  arkocore-linux-tests ($(wc -l <<<"$results") modules, shard $shard of $shards)"
    sort -k3,3nr <<<"$results" | awk 'NR <= 5 { print "        " $3 "s  " $2 }'
  else
    for module in $module_failures; do
      echo "FAIL  arkocore-linux-tests $module ($logs/arkocore-linux-$module.log)"
      tail -40 "$logs/arkocore-linux-$module.log" | sed 's/^/      /'
      failed+=("arkocore-linux-$module")
    done
  fi
fi

if [ "${#failed[@]}" -gt 0 ]; then
  echo "failed: ${failed[*]}"
  exit 1
fi
echo "all Linux engine fixtures passed (shard $shard of $shards)"
