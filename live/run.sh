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
program=/Applications/goneclean.app/Contents/MacOS/goneclean

# With FULL=1 goneclean gets Full Disk Access, which needs System Integrity Protection off. It counts for a program that
# the system opened, and not for one of a terminal.
if [ "${FULL:-}" = 1 ]; then
  codesign -d -r- /Applications/goneclean.app 2> /dev/null | sed 's/^designated => //' > "$work/requirement.txt"
  csreq -r "$work/requirement.txt" -b "$work/requirement"
  sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier, flags) values ('kTCCServiceSystemPolicyAllFiles', 'io.github.umpty.goneclean', 0, 2, 4, 1, X'$(xxd -p "$work/requirement" | tr -d '\n')', 'UNUSED', 0)"
  sudo killall tccd || true
  sleep 1
  goneclean() {
    rm -f "$work/stdout" "$work/stderr"
    touch "$work/stdout" "$work/stderr"
    open -n -W --stdout "$work/stdout" --stderr "$work/stderr" /Applications/goneclean.app --args "$@"
    cat "$work/stdout"
    cat "$work/stderr" >&2
    ! grep -q '^goneclean: ' "$work/stderr" || grep -q 'nothing was changed$' "$work/stderr"
  }
else
  goneclean() { "$program" "$@"; }
fi

cat > "$work/program.swift" << 'SOURCE'
import Foundation
if CommandLine.arguments.contains("wait") { while true { sleep(60) } }
UserDefaults.standard.set("made", forKey: "state")
let letter = URL.homeDirectory.appending(path: "Library/letter.txt")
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

places=("/Applications/Draft Board.app" "/Applications/Draft.app" "$HOME/Documents" "$library/LaunchAgents" "$library/Application Support/org.example.draft"
  "$library/Application Support/Draft Board" "$library/Caches/org.example.draft" "$library/Caches/org.example.draftsman"
  "$library/HTTPStorages/org.example.draft" "$library/Containers/org.example.draft" "$library/Application Scripts/org.example.draft"
  "$library/Preferences/org.example.draftsman.plist" "$library/Preferences/org.example.draft.old.plist")
snapshot() { python3 "$here/snapshot.py" "${places[@]}" > "$1"; }

sleep 3
snapshot "$work/before"
goneclean show "Draft Board" | tee "$out/show.txt"
goneclean remove "Draft Board" --dry-run > "$out/dry.txt" || fail "the dry run"
snapshot "$work/dry"
diff "$work/before" "$work/dry" || fail "the dry run changed something"

launchctl bootstrap "gui/$(id -u)" "$job"
sleep 1
pgrep -f "Draft Board.app.*wait" || fail "the helper does not run"
if goneclean remove "Draft Board" --yes > "$out/running.txt" 2>&1; then fail "it removed what runs"; fi
tail -1 "$out/running.txt"
launchctl bootout "gui/$(id -u)/org.example.draft.helper"
sleep 1

if goneclean remove "Draft Board" --yes | tee "$out/remove.txt"; then
  snapshot "$work/after"
  for path in "/Applications/Draft Board.app" "$library/Application Support/org.example.draft" "$library/Caches/org.example.draft" \
    "$library/HTTPStorages/org.example.draft" "$job"; do
    if [ -e "$path" ]; then fail "$path is still there"; fi
  done
  if [ "${FULL:-}" = 1 ]; then
    [ ! -e "$library/Containers/org.example.draft" ] || fail "the container is still there"
  else
    grep -q 'Containers/org.example.draft  (needs Full Disk Access)' "$out/show.txt" || fail "it does not say why the container stays"
  fi
  for path in "/Applications/Draft.app" "$library/Application Support/Draft Board/file" "$library/Caches/org.example.draftsman" \
    "$HOME/Documents/org.example.draft/letter" "$library/Preferences/org.example.draft.old.plist"; do
    if [ ! -e "$path" ]; then fail "$path is gone too"; fi
  done
  goneclean history
  goneclean put-back || fail "putting back"
  goneclean history
  snapshot "$work/back"
  # The folders that things were in have a new time. Nothing else may differ.
  diff <(grep -vF "'$library/LaunchAgents' " "$work/before") <(grep -vF "'$library/LaunchAgents' " "$work/back") || fail "what is back is not the same"
  codesign --verify --strict "/Applications/Draft Board.app" || fail "the signature broke"
  open -W "/Applications/Draft Board.app" || fail "it does not start anymore"
else
  fail "the removal"
fi
[ "$(defaults read org.example.draftsman key)" = neighbour ] || fail "the settings of the neighbour"

bundle "/Applications/Locked.app" org.example.locked
defaults write org.example.locked key -string first
chflags uchg "/Applications/Locked.app"
if goneclean remove Locked --yes > "$out/locked.txt" 2>&1; then fail "it removed what is locked"; fi
tail -1 "$out/locked.txt"
[ -e "$library/Preferences/org.example.locked.plist" ] || fail "the settings of what is locked did not come back"
chflags nouchg "/Applications/Locked.app"
goneclean remove Locked --yes
[ -z "$(defaults read org.example.locked key 2> /dev/null)" ] || fail "macOS still remembers the settings"
goneclean put-back
[ "$(defaults read org.example.locked key)" = first ] || fail "the settings are not back"

mv "/Applications/Locked.app" "$work/"
goneclean leftovers | tee "$out/leftovers.txt"
grep -q '^org.example.locked' "$out/leftovers.txt" || fail "what Locked left behind is not found"
goneclean leftovers --remove org.example.locked --yes
[ ! -e "$library/Preferences/org.example.locked.plist" ] || fail "the leftover is still there"
goneclean put-back
[ "$(defaults read org.example.locked key)" = first ] || fail "the leftover is not back"

if command -v brew > /dev/null; then
  brew install --quiet --cask keepingyouawake
  goneclean show KeepingYouAwake
  goneclean remove KeepingYouAwake --yes || fail "removing a cask"
  if brew list --cask | grep -q keepingyouawake; then fail "Homebrew still lists the cask"; fi
  goneclean put-back || fail "putting a cask back"
  brew list --cask | grep -q keepingyouawake || fail "Homebrew does not list the cask again"
  brew uninstall --quiet --cask keepingyouawake || fail "Homebrew cannot remove the cask anymore"
fi

dock() { defaults read com.apple.dock persistent-apps | grep -c com.apple.reminders; }
widget() { pluginkit -m -i com.apple.reminders.WidgetExtension; }
[ "$(dock)" = 1 ] || fail "Reminders is not in the Dock at the start"
defaults read com.apple.dock persistent-apps | grep bundle-identifier > "$work/dock"
goneclean hide Reminders || fail "hiding"
[ "$(dock || true)" = 0 ] || fail "Reminders is still in the Dock"
widget | grep -q '^ *-' || fail "the widget is still on"
sleep 3
[ "$(dock || true)" = 0 ] || fail "the Dock brought Reminders back"
goneclean hide Reminders --undo || fail "bringing back"
sleep 3
defaults read com.apple.dock persistent-apps | grep bundle-identifier | diff "$work/dock" - || fail "the Dock is not the same"
if widget | grep -q '^ *-'; then fail "the widget is still off"; fi

# Made by somebody that Apple knows, which macOS protects more than the others.
curl -fsSL -o "$work/real.zip" https://github.com/newmarcel/KeepingYouAwake/releases/download/1.6.8/KeepingYouAwake-1.6.8.zip
ditto -x -k "$work/real.zip" /Applications
goneclean show /Applications/KeepingYouAwake.app
goneclean remove /Applications/KeepingYouAwake.app --yes || fail "removing a signed application"
[ ! -e /Applications/KeepingYouAwake.app ] || fail "the signed application is still there"
goneclean put-back || fail "putting a signed application back"
codesign --verify --strict --deep /Applications/KeepingYouAwake.app || fail "the signed application broke"
rm -rf /Applications/KeepingYouAwake.app

bundle "$work/Of Root.app" org.example.ofroot
codesign --force --sign - "$work/Of Root.app"
sudo cp -R "$work/Of Root.app" /Applications/
sudo mkdir -p "/Library/Application Support/org.example.ofroot"
echo root | sudo tee "/Library/Application Support/org.example.ofroot/file" > /dev/null
sudo cp -R "$work/Of Root.app/Contents/MacOS/program" /Library/PrivilegedHelperTools/org.example.ofroot.service
service=/Library/LaunchDaemons/org.example.ofroot.service.plist
sudo tee "$service" > /dev/null << LIST
<plist version="1.0"><dict><key>Label</key><string>org.example.ofroot.service</string><key>ProgramArguments</key><array><string>/Library/PrivilegedHelperTools/org.example.ofroot.service</string><string>wait</string></array><key>RunAtLoad</key><true/></dict></plist>
LIST
sudo chown -R root:wheel "/Applications/Of Root.app" "$service"
sudo launchctl bootstrap system "$service"
sleep 1
pgrep -f org.example.ofroot.service > /dev/null || fail "the service does not run"
places=("/Applications/Of Root.app" "/Library/Application Support/org.example.ofroot" "$service")
sudo python3 "$here/snapshot.py" "${places[@]}" > "$work/before"
"$program" remove "Of Root" --yes --with /Library/PrivilegedHelperTools/org.example.ofroot.service --with "$service" | tee "$out/root.txt" || fail "removing what is of root"
for path in "${places[@]}"; do if [ -e "$path" ]; then fail "$path is still there"; fi; done
if pgrep -f org.example.ofroot.service > /dev/null; then fail "the service still runs"; fi
"$program" put-back || fail "putting back what is of root"
sudo python3 "$here/snapshot.py" "${places[@]}" > "$work/back"
diff "$work/before" "$work/back" || fail "what is of root is not the same"
sleep 1
pgrep -f org.example.ofroot.service > /dev/null || fail "the service does not run again"

open -n /Applications/goneclean.app
sleep 10
process=$(pgrep -x goneclean | head -1)
if [ "${FULL:-}" = 1 ]; then
  swiftc -swift-version 5 -suppress-warnings "$here/window.swift" -o "$work/window"
  bundle "/Applications/Clicked.app" org.example.clicked
  defaults write org.example.clicked key -string first
  look() { for name in light dark; do
    osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ $name = dark ] && echo true || echo false)"
    sleep 2
    screencapture -x "$out/$1-$name.png"
  done; }
  osascript -e 'tell application "System Events" to keystroke "r" using command down'
  "$work/window" select Clicked || fail "selecting"
  "$work/window" see org.example.clicked || fail "the detail"
  sleep 1
  look application
  "$work/window" tree > "$out/tree.txt"
  "$work/window" press "Move to Trash" || fail "the button Move to Trash"
  "$work/window" see "In the Trash" || fail "the page after the removal"
  [ ! -e /Applications/Clicked.app ] || fail "the window did not remove it"
  look removed
  "$work/window" press "Put Back" || fail "the button Put Back"
  "$work/window" see org.example.clicked || fail "the page after putting back"
  [ -e /Applications/Clicked.app ] || fail "the window did not put it back"
  "$work/window" press Leftovers || fail "the button Leftovers"
  sleep 2
  look leftovers
fi
before=$(ps -o time= -p "$process")
sleep "${IDLE:-30}"
echo "processor time before and after ${IDLE:-30} idle seconds: $before $(ps -o time= -p "$process")"
echo "memory: $(footprint "$process" 2> /dev/null | grep -m 1 Footprint || ps -o rss= -p "$process")"
if lsof -nP -a -i -p "$process"; then fail "it opened a network connection"; fi
kill "$process"
if [ "$status" = 0 ]; then echo "everything passed"; fi
exit "$status"
