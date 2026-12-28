#!/usr/bin/env bash
set -euo pipefail
usage='usage: scripts/linux/deb-install-test.sh <Arko-<version>-linux-<cpu>.deb> [<image>...]

Installs the .deb with apt in fresh containers (docker or podman), without its
Recommends, and checks that its dependencies resolve, the EGL, GL and Vulkan
libraries and Mesa drivers that the browser and the GPUI shell load at runtime
are installed, a build from before the browser was renamed
upgrades to it while its browser runs, and that browser relaunches through
lib/arko/chrome into lib/arko/arko, every library the arko binary needs is found, arko
--version runs, chrome-sandbox is setuid root, arko is an x-www-browser
alternative that survives a rolled-back deconfigure or remove, curl is there for the bundled CLI installer, the AppArmor profile
is written only where AppArmor reads the 4.0 ABI, and apt purge leaves the file
system as it was before the install. The images default to debian:13 and
ubuntu:24.04; ubuntu:24.04 also gets the apparmor package first, so its run
covers the profile. apt retries each download 5 times and each image pull is
tried 3 times, so one network flake does not fail the test. Images named in
ARKO_PREFETCHED_IMAGES (space-separated, set by CI after it pulls them) are
not pulled again. Set ARKO_DEB_APT_CACHE_DIR to retain downloaded packages
in separate debian-13 and ubuntu-24.04 directories for the default images.'

case "${1:-}" in
  -h|--help) echo "$usage"; exit 0 ;;
  ""|-*) echo "$usage" >&2; exit 64 ;;
esac
deb=$(realpath "$1")
shift
[ -f "$deb" ] || { echo "deb-install-test.sh: no file at $deb" >&2; exit 1; }
images=("$@")
[ ${#images[@]} -gt 0 ] || images=(debian:13 ubuntu:24.04)
engine=$(command -v docker || command -v podman || true)
[ -n "$engine" ] || { echo "deb-install-test.sh: docker or podman is required" >&2; exit 1; }

check='
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
echo force-unsafe-io > /etc/dpkg/dpkg.cfg.d/99-unsafe-io
if [ "${KEEP_APT_ARCHIVES:-}" = 1 ]; then
  rm -f /etc/apt/apt.conf.d/docker-clean
  cat >/etc/apt/apt.conf.d/99-keep-archives <<EOF
APT::Keep-Downloaded-Packages "true";
Binary::apt::APT::Keep-Downloaded-Packages "true";
EOF
fi
echo "Acquire::Retries \"5\";" > /etc/apt/apt.conf.d/80-retries
fail() { echo "FAIL $*"; exit 1; }
snapshot() {
  find / -xdev \( -path /proc -o -path /sys -o -path /dev -o -path /run -o -path /tmp -o -path /var/log \
    -o -path /var/cache/apt -o -path /var/cache/debconf -o -path /var/lib/apt -o -path /var/lib/dpkg -o -path /root \) -prune \
    -o -print | sort
  find /var/lib/dpkg/info -name "arko*" | sort
}
apt-get update -qq
echo "apt-get update finished at ${SECONDS}s"
if [ "$WITH_APPARMOR" = 1 ]; then apt-get install -y -qq --no-install-recommends apparmor >/dev/null; fi
apt-get satisfy -y -qq --no-install-recommends "$(dpkg-deb -f /pkg/arko.deb Depends)" >/tmp/deps.log 2>&1 \
  || { cat /tmp/deps.log; fail "the dependencies do not resolve"; }
echo "ok   dependencies resolve at ${SECONDS}s"
version=$(dpkg-deb -f /pkg/arko.deb Version)
dpkg-deb -R /pkg/arko.deb /tmp/prerename
lib=/tmp/prerename/usr/lib/arko
mv "$lib/arko" "$lib/chrome"
sed -i "s|^browser=\"\$here/arko\"$|browser=\"\$here/chrome\"|" "$lib/arko-launch"
grep -qx "browser=\"\$here/chrome\"" "$lib/arko-launch" || fail "could not point the pre-rename build'"'"'s launcher at chrome"
sed -i "s|^profile arko /usr/lib/arko/arko |profile arko /usr/lib/arko/chrome |" /tmp/prerename/usr/share/arko/apparmor/arko
grep -q "^profile arko /usr/lib/arko/chrome " /tmp/prerename/usr/share/arko/apparmor/arko || fail "could not attach the pre-rename build'"'"'s AppArmor profile to chrome"
sed -i -e "\| usr/lib/arko/chrome$|d" -e "s| usr/lib/arko/arko$| usr/lib/arko/chrome|" /tmp/prerename/DEBIAN/md5sums
sed -i "s|^Version: .*|Version: $version~prerename|" /tmp/prerename/DEBIAN/control
dpkg-deb --root-owner-group -Znone --build /tmp/prerename /tmp/prerename.deb >/dev/null
rm -rf /tmp/prerename
as_nobody() { setpriv --reuid=65534 --regid=65534 --clear-groups -- "$@"; }
exe_of() { as_nobody readlink "/proc/$1/exe"; }
alive() {
  local stat
  stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
  stat=${stat##*") "}
  [ -n "$stat" ] && [ "${stat%% *}" != Z ]
}
stop_browser() {
  kill "$1" 2>/dev/null || true
  for _ in $(seq 1 300); do
    if ! alive "$1"; then
      wait "$1" 2>/dev/null || true
      return 0
    fi
    sleep 0.1
  done
  kill -9 "$1" 2>/dev/null || true
  wait "$1" 2>/dev/null || true
  tail -n 20 "$2"
  fail "the browser did not stop within 30 s of SIGTERM"
}
browse() {
  mkdir -p /tmp/browser-home && chown 65534:65534 /tmp/browser-home
  HOME=/tmp/browser-home setpriv --reuid=65534 --regid=65534 --clear-groups -- "$1" --headless=new --no-sandbox --disable-dev-shm-usage \
    --user-data-dir=/tmp/browser-profile --remote-debugging-port=0 about:blank >"$2" 2>&1 &
  started=$!
  for _ in $(seq 1 60); do
    grep -q "DevTools listening on" "$2" && return 0
    alive $started || break
    sleep 1
  done
  cat "$2"
  return 1
}
snapshot >/tmp/before
apt-get install -y -qq --no-install-recommends /tmp/prerename.deb >/tmp/prerename-install.log 2>&1 || { cat /tmp/prerename-install.log; fail "the pre-rename build does not install"; }
if [ -e /etc/apparmor.d/abi/4.0 ]; then
  grep -q "^profile arko /usr/lib/arko/chrome " /etc/apparmor.d/arko || fail "the pre-rename build'"'"'s AppArmor profile is not attached to /usr/lib/arko/chrome"
fi
browse /usr/lib/arko/chrome /tmp/prerename-browser.log || fail "the pre-rename build'"'"'s browser does not start"
running=$started
apt-get install -y -qq --no-install-recommends /pkg/arko.deb >/tmp/install.log 2>&1 || { cat /tmp/install.log; fail "the upgrade from the pre-rename build does not install"; }
[ "$(dpkg-query -W -f="\${Version}" arko)" = "$version" ] || fail "dpkg says arko is $(dpkg-query -W -f="\${Version}" arko), not $version"
alive $running || { cat /tmp/prerename-browser.log; fail "the upgrade stopped the browser started before it"; }
[ "$(exe_of $running)" = "/usr/lib/arko/chrome (deleted)" ] || fail "the browser from before the upgrade runs $(exe_of $running)"
IFS= read -r -d "" relaunch </proc/$running/cmdline || true
[ "$relaunch" = /usr/lib/arko/chrome ] || fail "the browser from before the upgrade would relaunch through $relaunch, not /usr/lib/arko/chrome"
stop_browser $running /tmp/prerename-browser.log
browse "$relaunch" /tmp/relaunched-browser.log || fail "relaunching through $relaunch, the path a browser from before the rename restarts with, does not start arko"
[ "$(exe_of $started)" = /usr/lib/arko/arko ] || fail "relaunching through $relaunch runs $(exe_of $started), not /usr/lib/arko/arko"
stop_browser $started /tmp/relaunched-browser.log
echo "ok   the pre-rename build upgrades to $version; its running browser relaunches through $relaunch into /usr/lib/arko/arko"
test -f /usr/lib/arko/libarko_app.so || fail "no libarko_app.so"
test ! -e /usr/lib/arko/arko-ui || fail "retired arko-ui folder is present"
check_bins=(/usr/lib/arko/arko /usr/lib/arko/chrome_crashpad_handler /usr/lib/arko/libarko_app.so)
linked=$(LD_LIBRARY_PATH=/usr/lib/arko ldd "${check_bins[@]}" 2>&1) || fail "ldd could not inspect ${check_bins[*]}: $linked"
missing=$(grep "not found" <<<"$linked" || true)
[ -z "$missing" ] || fail "unresolved libraries: $missing"
echo "ok   libraries resolve"
for runtime in libEGL.so.1 libGL.so.1 libvulkan.so.1; do
  ldconfig -p | grep "^[[:space:]]*$runtime " >/dev/null || fail "$runtime, which the browser or the GPUI shell loads at runtime, is not installed"
done
compgen -G "/usr/share/vulkan/icd.d/*.json" >/dev/null || fail "no Vulkan driver is installed"
compgen -G "/usr/lib/$(uname -m)-linux-gnu/dri/*" >/dev/null || compgen -G "/usr/lib/$(uname -m)-linux-gnu/gbm/*" >/dev/null \
  || fail "no Mesa EGL or GL driver is installed"
echo "ok   EGL, GL and Vulkan libraries and drivers are installed"
[ "$(stat -c "%a %U" /usr/lib/arko/chrome-sandbox)" = "4755 root" ] || fail "chrome-sandbox is not setuid root"
echo "ok   chrome-sandbox is setuid root"
version=$(/usr/bin/arko --version) || fail "arko --version exited $?"
echo "ok   $version"
[ "$(/usr/lib/arko/chrome --version)" = "$version" ] || fail "/usr/lib/arko/chrome, the path a browser from before the rename relaunches, does not run arko"
echo "ok   /usr/lib/arko/chrome still runs arko"
grep -qx "Exec=/usr/bin/arko %U" /usr/share/applications/arko.desktop || fail "the desktop entry does not run /usr/bin/arko"
grep -q "^MimeType=.*application/pdf;" /usr/share/applications/arko.desktop || fail "the desktop entry does not take PDFs"
for name in arko-little arko-settings arko-import; do
  grep -qx "Exec=/usr/bin/arko %U" "/usr/share/applications/$name.desktop" || fail "$name.desktop does not run /usr/bin/arko"
  grep -qx "NoDisplay=true" "/usr/share/applications/$name.desktop" || fail "$name.desktop is not hidden"
  grep -qx "StartupWMClass=$name" "/usr/share/applications/$name.desktop" || fail "$name.desktop does not name its window class"
done
test -f /usr/share/icons/hicolor/256x256/apps/arko.png || fail "no icon"
test -f /usr/share/polkit-1/actions/dev.arko.linux.policy || fail "no polkit policy"
echo "ok   desktop entries, icon and polkit policy"
update-alternatives --query x-www-browser | grep -x "Alternative: /usr/bin/arko" >/dev/null || fail "arko is not an x-www-browser alternative"
update-alternatives --query gnome-www-browser | grep -x "Alternative: /usr/bin/arko" >/dev/null || fail "arko is not a gnome-www-browser alternative"
command -v curl >/dev/null || fail "no curl, which the bundled CLI installer needs"
echo "ok   x-www-browser and gnome-www-browser alternatives, curl"
update-alternatives --set x-www-browser /usr/bin/arko >/dev/null
/var/lib/dpkg/info/arko.prerm deconfigure in-favour other 1.0
/var/lib/dpkg/info/arko.postinst abort-deconfigure in-favour other 1.0
update-alternatives --query x-www-browser | grep -x "Status: manual" >/dev/null || fail "a rolled-back deconfigure lost the manual x-www-browser choice"
update-alternatives --query x-www-browser | grep -x "Value: /usr/bin/arko" >/dev/null || fail "a rolled-back deconfigure moved x-www-browser off arko"
/var/lib/dpkg/info/arko.prerm remove
/var/lib/dpkg/info/arko.postinst abort-remove
update-alternatives --query gnome-www-browser | grep -x "Alternative: /usr/bin/arko" >/dev/null || fail "a rolled-back remove left arko without its alternatives"
echo "ok   alternatives survive a rolled-back deconfigure and remove"
if [ -e /etc/apparmor.d/abi/4.0 ]; then
  grep -q "profile arko /usr/lib/arko/arko " /etc/apparmor.d/arko || fail "no AppArmor profile for /usr/lib/arko/arko"
  echo "ok   AppArmor profile installed"
else
  test ! -e /etc/apparmor.d/arko || fail "an AppArmor profile without the 4.0 ABI"
  echo "ok   no AppArmor profile without the 4.0 ABI"
fi
apt-get purge -y -qq arko >/dev/null
snapshot >/tmp/after
diff -u /tmp/before /tmp/after || fail "apt purge changed the files above"
echo "ok   apt purge leaves nothing behind"
echo "Install suite finished at ${SECONDS}s"
'

logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT
pids=()
for i in "${!images[@]}"; do
  image=${images[$i]}
  (
    with_apparmor=0
    [[ "$image" == ubuntu:* ]] && with_apparmor=1
    echo "== $image (AppArmor package: $([ $with_apparmor = 1 ] && echo yes || echo no))"
    pulled=0
    for attempt in 1 2 3; do
      if [[ " ${ARKO_PREFETCHED_IMAGES:-} " == *" $image "* ]] || "$engine" pull -q "$image" >/dev/null; then pulled=1; break; fi
      echo "pull $image failed (attempt $attempt of 3)"
      [ "$attempt" = 3 ] || sleep $((attempt * 10))
    done
    if [ "$pulled" = 0 ]; then
      echo "FAIL $image: could not pull it"
      exit 1
    fi
    args=(--rm -e WITH_APPARMOR=$with_apparmor -v "$deb:/pkg/arko.deb:ro")
    if [ -n "${ARKO_DEB_APT_CACHE_DIR:-}" ] && [[ "$image" == debian:13 || "$image" == ubuntu:24.04 ]]; then
      archives="$ARKO_DEB_APT_CACHE_DIR/${image/:/-}"
      mkdir -p "$archives"
      args+=(-e KEEP_APT_ARCHIVES=1 -v "$(realpath "$archives"):/var/cache/apt/archives")
    fi
    if ! "$engine" run "${args[@]}" "$image" bash -c "$check"; then
      echo "FAIL $image"
      exit 1
    fi
  ) >"$logs/$i.log" 2>&1 &
  pids+=($!)
done
status=0
for i in "${!pids[@]}"; do
  rc=0
  wait "${pids[$i]}" || rc=$?
  cat "$logs/$i.log"
  [ "$rc" = 0 ] || status=1
done
exit $status
