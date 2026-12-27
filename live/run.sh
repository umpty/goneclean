#!/usr/bin/env bash
set -euo pipefail

if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "this removes applications for real, so it only runs on a Mac that is thrown away" >&2
  exit 2
fi

image=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
library="$HOME/Library"
status=0
mkdir -p "$out"

fail() {
  echo "FAILED: $1" >&2
  status=1
}

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/goneclean.app" /Applications/
hdiutil detach -quiet "$mount"
codesign --verify --strict /Applications/goneclean.app
goneclean=/Applications/goneclean.app/Contents/MacOS/goneclean

cat > "$work/program.swift" << 'SOURCE'
import Foundation
if CommandLine.arguments.contains("wait") { while true { sleep(60) } }
UserDefaults.standard.set("made", forKey: "state")
let letter = URL.homeDirectory.appending(path: "Documents/letter.txt")
if (try? String(contentsOf: letter, encoding: .utf8)) == nil { try Data("hello".utf8).write(to: letter) }
print(try String(contentsOf: letter, encoding: .utf8))
SOURCE
swiftc -swift-version 5 "$work/program.swift" -o "$work/program"

bundle() {
  mkdir -p "$1/Contents/MacOS"
  cp "$work/program" "$1/Contents/MacOS/program"
  cat > "$1/Contents/Info.plist" << LIST
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$2</string><key>CFBundleExecutable</key><string>program</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string><key>LSUIElement</key><true/></dict></plist>
LIST
}

sandbox="$work/sandbox.plist"
echo '<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>' > "$sandbox"

bundle "/Applications/Draft Board.app" org.example.draft
codesign --force --sign - --entitlements "$sandbox" "/Applications/Draft Board.app"
bundle "/Applications/Draft.app" org.example.draftsman
codesign --force --sign - "/Applications/Draft.app"
open -W "/Applications/Draft Board.app"
open -W "/Applications/Draft.app"

mkdir -p "$library/Application Support/org.example.draft/deep" "$library/Application Support/Draft Board" \
  "$library/Caches/org.example.draft" "$library/Caches/org.example.draftsman" "$library/HTTPStorages/org.example.draft" \
  "$HOME/Documents/org.example.draft"
echo data > "$library/Application Support/org.example.draft/deep/file"
echo locked > "$library/Application Support/org.example.draft/locked"
chflags uchg "$library/Application Support/org.example.draft/locked"
chmod 600 "$library/Application Support/org.example.draft/deep/file"
xattr -w org.example.note kept "$library/Application Support/org.example.draft/deep/file"
chmod +a "everyone deny delete" "$library/Application Support/org.example.draft/deep/file"
ln -s "$HOME/Documents" "$library/Application Support/org.example.draft/way out"
echo same > "$library/Application Support/Draft Board/file"
echo mine > "$HOME/Documents/org.example.draft/letter"
defaults write org.example.draftsman key -string neighbour
defaults write org.example.draft.old key -string older
job="$library/LaunchAgents/org.example.draft.helper.plist"
mkdir -p "$library/LaunchAgents"
cat > "$job" << LIST
<plist version="1.0"><dict><key>Label</key><string>org.example.draft.helper</string><key>ProgramArguments</key><array><string>/Applications/Draft Board.app/Contents/MacOS/program</string><string>wait</string></array><key>RunAtLoad</key><true/></dict></plist>
LIST

places=("/Applications" "$HOME/Documents" "$library/LaunchAgents" "$library/Application Support/org.example.draft"
  "$library/Application Support/Draft Board" "$library/Caches/org.example.draft" "$library/Caches/org.example.draftsman"
  "$library/HTTPStorages/org.example.draft" "$library/Containers/org.example.draft" "$library/Application Scripts/org.example.draft"
  "$library/Preferences/org.example.draftsman.plist" "$library/Preferences/org.example.draft.old.plist")
snapshot() { python3 "$here/snapshot.py" "${places[@]}" > "$1"; }

sleep 3
snapshot "$work/before"
"$goneclean" show "Draft Board" | tee "$out/show.txt"
"$goneclean" remove "Draft Board" --dry-run > "$out/dry.txt" || fail "the dry run"
snapshot "$work/dry"
diff "$work/before" "$work/dry" || fail "the dry run changed something"

launchctl bootstrap "gui/$(id -u)" "$job"
sleep 1
pgrep -f "Draft Board.app.*wait" || fail "the helper does not run"
if "$goneclean" remove "Draft Board" --yes > "$out/running.txt" 2>&1; then fail "it removed what runs"; fi
tail -1 "$out/running.txt"
launchctl bootout "gui/$(id -u)/org.example.draft.helper"
sleep 1

if "$goneclean" remove "Draft Board" --yes | tee "$out/remove.txt"; then
  snapshot "$work/after"
  for path in "/Applications/Draft Board.app" "$library/Application Support/org.example.draft" "$library/Caches/org.example.draft" \
    "$library/HTTPStorages/org.example.draft" "$library/Containers/org.example.draft" "$job"; do
    if [ -e "$path" ]; then fail "$path is still there"; fi
  done
  for path in "/Applications/Draft.app" "$library/Application Support/Draft Board/file" "$library/Caches/org.example.draftsman" \
    "$HOME/Documents/org.example.draft/letter" "$library/Preferences/org.example.draft.old.plist"; do
    if [ ! -e "$path" ]; then fail "$path is gone too"; fi
  done
  "$goneclean" history
  "$goneclean" put-back || fail "putting back"
  "$goneclean" history
  snapshot "$work/back"
  # The folders that things were in have a new time. Nothing else may differ.
  diff <(grep -vE "^'(/Applications|$library/LaunchAgents)' " "$work/before") \
    <(grep -vE "^'(/Applications|$library/LaunchAgents)' " "$work/back") || fail "what is back is not the same"
  codesign --verify --strict "/Applications/Draft Board.app" || fail "the signature broke"
  open -W "/Applications/Draft Board.app" || fail "it does not start anymore"
else
  fail "the removal"
fi
[ "$(defaults read org.example.draftsman key)" = neighbour ] || fail "the settings of the neighbour"

bundle "/Applications/Locked.app" org.example.locked
defaults write org.example.locked key -string first
chflags uchg "/Applications/Locked.app"
if "$goneclean" remove Locked --yes > "$out/locked.txt" 2>&1; then fail "it removed what is locked"; fi
tail -1 "$out/locked.txt"
[ -e "$library/Preferences/org.example.locked.plist" ] || fail "the settings of what is locked did not come back"
chflags nouchg "/Applications/Locked.app"
"$goneclean" remove Locked --yes
[ -z "$(defaults read org.example.locked key 2> /dev/null)" ] || fail "macOS still remembers the settings"
"$goneclean" put-back
[ "$(defaults read org.example.locked key)" = first ] || fail "the settings are not back"

mv "/Applications/Locked.app" "$work/"
"$goneclean" leftovers | tee "$out/leftovers.txt"
grep -q '^org.example.locked' "$out/leftovers.txt" || fail "what Locked left behind is not found"
"$goneclean" leftovers --remove org.example.locked --yes
[ ! -e "$library/Preferences/org.example.locked.plist" ] || fail "the leftover is still there"
"$goneclean" put-back
[ "$(defaults read org.example.locked key)" = first ] || fail "the leftover is not back"

if command -v brew > /dev/null; then
  brew install --quiet --cask keepingyouawake
  "$goneclean" show KeepingYouAwake
  "$goneclean" remove KeepingYouAwake --yes || fail "removing a cask"
  if brew list --cask | grep -q keepingyouawake; then fail "Homebrew still lists the cask"; fi
  "$goneclean" put-back || fail "putting a cask back"
  brew list --cask | grep -q keepingyouawake || fail "Homebrew does not list the cask again"
  brew uninstall --quiet --cask keepingyouawake || fail "Homebrew cannot remove the cask anymore"
fi

sudo cp -R "/Applications/Draft.app" "/Applications/Of Root.app"
sudo chown -R root:wheel "/Applications/Of Root.app"
"$goneclean" remove "/Applications/Of Root.app" --yes > "$out/root.txt" 2>&1 || true
tail -1 "$out/root.txt"

open -n /Applications/goneclean.app
sleep 8
process=$(pgrep -x goneclean | head -1)
screencapture -x "$out/window.png" || true
before=$(ps -o time= -p "$process")
sleep "${IDLE:-30}"
echo "processor time before and after ${IDLE:-30} idle seconds: $before $(ps -o time= -p "$process")"
echo "memory: $(footprint "$process" 2> /dev/null | grep -m 1 Footprint || ps -o rss= -p "$process")"
if lsof -nP -a -i -p "$process"; then fail "it opened a network connection"; fi
kill "$process"
if [ "$status" = 0 ]; then echo "everything passed"; fi
exit "$status"
