#!/usr/bin/env bash
# Bringing back after the virtual Mac restarted. `before` removes, `after` puts back. With GRANT=1 (protection off)
# goneclean gets Full Disk Access before the restart, as a person would give it.
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] && [ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only in the virtual Mac" >&2; exit 2; }
step=$1
image=${2:-}
state="$HOME/restart-state"
L="$HOME/Library"
G=/Applications/goneclean.app/Contents/MacOS/goneclean
status=0
ok() { echo "PASS $1"; }
no() { echo "FAIL $1"; status=1; }
here=$(cd "$(dirname "$0")" && pwd)

case $step in
  before)
    mkdir -p "$state"
    "$here/spotlight.sh" || no "Spotlight does not answer"
    mount=$(mktemp -d)
    hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
    cp -R "$mount/goneclean.app" /Applications/
    hdiutil detach -quiet "$mount"
    cat > "$state/p.c" << 'C'
#include <unistd.h>
int main(void) { sleep(1); return 0; }
C
    clang -o "$state/p" "$state/p.c"
    app=/Applications/Rst.app
    mkdir -p "$app/Contents/MacOS"
    cp "$state/p" "$app/Contents/MacOS/p"
    printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.example.rst</string><key>CFBundleExecutable</key><string>p</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string></dict></plist>' > "$app/Contents/Info.plist"
    codesign --force --sign - "$app" 2> /dev/null
    mkdir -p "$L/Application Support/org.example.rst" "$L/Caches/org.example.rst"
    echo data > "$L/Application Support/org.example.rst/file"
    defaults write org.example.rst key -string kept
    python3 "$here/snapshot.py" "$app" "$L/Application Support/org.example.rst" "$L/Caches/org.example.rst" "$L/Preferences/org.example.rst.plist" > "$state/before.txt"
    if [ "${GRANT:-}" = 1 ]; then
      permissions="/Library/Application Support/com.apple.TCC/TCC.db"
      for client in io.github.umpty.goneclean; do
        sudo sqlite3 "$permissions" "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags) values ('kTCCServiceSystemPolicyAllFiles', '$client', 0, 2, 4, 1, 'UNUSED', 0)"
      done
      sudo sqlite3 "$permissions" "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags) values ('kTCCServiceSystemPolicyAllFiles', '$G', 1, 2, 4, 1, 'UNUSED', 0)"
    fi
    "$G" remove Rst --yes > "$state/remove.txt" 2>&1 || no "removing"
    cat "$state/remove.txt"
    grep -q "login items stay" "$state/remove.txt" && ok "it says that login items stay" || no "it does not say that login items stay"
    if [ "${GRANT:-}" != 1 ]; then
      grep -q "Full Disk Access" "$state/remove.txt" && ok "it says that bringing back after a restart needs access" || no "it does not say that access is needed after a restart"
    fi
    [ ! -e "$app" ] && ok "removed" || no "still there"
    ;;
  after)
    uptime
    "$G" history | tee "$state/history.txt"
    "$G" put-back > "$state/put.txt" 2>&1
    code=$?
    cat "$state/put.txt"
    if [ "${GRANT:-}" = 1 ]; then
      [ "$code" = 0 ] && ok "it comes back after the restart with access" || no "it does not come back after the restart with access (exit $code)"
      python3 "$here/snapshot.py" /Applications/Rst.app "$L/Application Support/org.example.rst" "$L/Caches/org.example.rst" "$L/Preferences/org.example.rst.plist" > "$state/after.txt"
      diff "$state/before.txt" "$state/after.txt" > /dev/null && ok "all the same" || no "not the same"
    else
      if [ "$code" != 0 ]; then
        grep -q "Full Disk Access" "$state/put.txt" && ok "it says that the Trash cannot be read" || no "it does not name Full Disk Access"
        grep -q "not found" "$state/put.txt" && no "it says not found, which is not true" || ok "it never says not found"
        grep -q "cannot be read" "$state/history.txt" && ok "history says it cannot be read" || no "history does not say it"
        ls -d "$HOME/.Trash"/Rst* > /dev/null 2>&1 && ok "it is still in the Trash" || echo "NOTE the Trash cannot be listed here either"
      else
        ok "it came back, the Trash could be read after the restart"
      fi
    fi
    ;;
esac
echo "done status $status"
exit "$status"
