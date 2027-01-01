#!/usr/bin/env bash
# With System Integrity Protection on, macOS asks before goneclean may look into some folders, and in a virtual Mac
# nobody answers. It has to end all the same, and say that copies were not checked. Only in a virtual Mac.
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] && [ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only in the virtual Mac" >&2; exit 2; }
image=$1
here=$(cd "$(dirname "$0")" && pwd)
status=0
work=$(mktemp -d)
mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/goneclean.app" /Applications/
hdiutil detach -quiet "$mount"
"$here/spotlight.sh" || { echo "FAIL Spotlight does not answer"; status=1; }
app=/Applications/Asked.app
mkdir -p "$app/Contents/MacOS"
echo 'int main(void) { return 0; }' > "$work/p.c"
clang -o "$app/Contents/MacOS/p" "$work/p.c"
printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.example.asked</string><key>CFBundleExecutable</key><string>p</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > "$app/Contents/Info.plist"
codesign --force --sign - "$app" 2> /dev/null
defaults write org.example.asked key -string v
mkdir -p "$HOME/Library/Caches/org.example.asked"
began=$(date +%s)
perl -e 'alarm 120; exec @ARGV' /Applications/goneclean.app/Contents/MacOS/goneclean show Asked > "$work/show.txt" 2>&1
code=$?
took=$(($(date +%s) - began))
cat "$work/show.txt"
echo "show ended $code after $took s"
if [ "$code" = 0 ] && [ "$took" -lt 90 ]; then echo "PASS it does not wait for ever"; else echo "FAIL it waits for ever"; status=1; fi
if grep -q "copies not checked" "$work/show.txt"; then echo "PASS it says that copies were not checked"; else echo "FAIL it does not say it"; status=1; fi
rm -rf "$app" "$HOME/Library/Caches/org.example.asked"
sudo rm -rf /Applications/goneclean.app
defaults delete org.example.asked
echo "done status $status"
exit "$status"
