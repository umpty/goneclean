#!/usr/bin/env bash
# The smallest window, with Spotlight off, so that every item says "copies not checked". Names must stay readable.
# Only in a virtual Mac with System Integrity Protection off, where the window may be used.
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] && [ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only in the virtual Mac" >&2; exit 2; }
image=$1
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
L="$HOME/Library"
status=0
ok() { echo "PASS $1"; }
no() { echo "FAIL $1"; status=1; }
mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/goneclean.app" /Applications/
hdiutil detach -quiet "$mount"
swiftc -swift-version 5 -suppress-warnings "$here/window.swift" -o "$work/window"
cat > "$work/p.c" << 'C'
int main(void) { return 0; }
C
clang -o "$work/p" "$work/p.c"
app=/Applications/Small.app
mkdir -p "$app/Contents/MacOS"
cp "$work/p" "$app/Contents/MacOS/p"
printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.example.small</string><key>CFBundleExecutable</key><string>p</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > "$app/Contents/Info.plist"
codesign --force --sign - "$app" 2> /dev/null
mkdir -p "$L/Application Support/org.example.small" "$L/Caches/org.example.small"
echo d > "$L/Application Support/org.example.small/f"
defaults write org.example.small key -string v
sudo mdutil -i off / > /dev/null 2>&1
sleep 3
osascript -e 'tell application "System Events" to keystroke "r" using command down' > /dev/null 2>&1
open -n /Applications/goneclean.app
sleep 12
"$work/window" select Small || no "selecting"
"$work/window" see org.example.small || no "the detail"
"$work/window" resize 817 496
sleep 2
screencapture -x "$HOME/small.png" 2> /dev/null
"$work/window" tree > "$work/tree.txt"
if "$work/window" wide org.example.small.plist 120; then ok "the name has room at the smallest size"; else no "the name has no room at the smallest size"; fi
sudo mdutil -i on / > /dev/null 2>&1
echo "done status $status"
exit "$status"
