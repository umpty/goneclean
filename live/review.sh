#!/usr/bin/env bash
# The faults of the first review, one case each. Only in a virtual Mac: it changes services and applications for real.
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] && [ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only in the virtual Mac" >&2; exit 2; }
image=$1
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
L="$HOME/Library"
mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/goneclean.app" /Applications/
hdiutil detach -quiet "$mount"
G=/Applications/goneclean.app/Contents/MacOS/goneclean
status=0
ok() { echo "PASS $1"; }
no() { echo "FAIL $1"; status=1; }
check() { if eval "$2"; then ok "$1"; else no "$1"; fi; }

cat > "$work/p.c" << 'C'
#include <unistd.h>
#include <string.h>
int main(int c, char **v) { if (c > 1 && !strcmp(v[1], "wait")) for (;;) sleep(60); sleep(1); return 0; }
C
clang -o "$work/p" "$work/p.c"
app() {
  mkdir -p "$1/Contents/MacOS"
  cp "$work/p" "$1/Contents/MacOS/p"
  printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleExecutable</key><string>p</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string><key>LSUIElement</key><true/>%s</dict></plist>' "$2" "${3:-}" > "$1/Contents/Info.plist"
  codesign --force --sign - "$1" 2> /dev/null
}
data() { mkdir -p "$L/Application Support/$1" "$L/Caches/$1"; echo d > "$L/Application Support/$1/f"; defaults write "$1" key -string v; }
job() { printf '<plist version="1.0"><dict><key>Label</key><string>%s</string><key>ProgramArguments</key><array><string>%s</string><string>wait</string></array><key>RunAtLoad</key><true/></dict></plist>' "$2" "$3" > "$1"; }
standing() { "$G" show "$1" --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next((i["standing"] for i in d["items"] if i["path"].endswith(sys.argv[1])), "absent"))' "$2"; }
loaded() { launchctl print "gui/$(id -u)/$1" > /dev/null 2>&1 && echo yes || echo no; }
daemon() { sudo launchctl print "system/$1" > /dev/null 2>&1 && echo yes || echo no; }

echo "== 1 a disk that gets another number, as after a restart"
for d in A B; do hdiutil create -quiet -size 40m -fs APFS -volname "vol$d" "$work/$d.dmg"; done
hdiutil attach -quiet -nobrowse -mountpoint "$work/mA" "$work/A.dmg"
R=$(cd "$work/mA" && pwd -P)/mac
mkdir -p "$R/Applications" "$R/home/Library/Preferences" "$R/home/Library/Application Support/org.tf.disk"
app "$R/Applications/Disk.app" org.tf.disk
echo s > "$R/home/Library/Preferences/org.tf.disk.plist"
before=$(stat -f %d "$R")
GONECLEAN_ROOT=$R "$G" remove Disk --yes > /dev/null 2>&1 || no "1 removing on the made up Mac"
hdiutil detach -quiet "$work/mA"
hdiutil attach -quiet -nobrowse -mountpoint "$work/mB" "$work/B.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$work/mA" "$work/A.dmg"
echo "number before $before, now $(stat -f %d "$R")"
GONECLEAN_ROOT=$R "$G" put-back > "$work/pb.txt" 2>&1; echo "put-back said: $(tail -1 "$work/pb.txt")"
check "1 it comes back after the disk got another number" '[ -e "$R/Applications/Disk.app" ] && [ -e "$R/home/Library/Preferences/org.tf.disk.plist" ]'
hdiutil detach -quiet "$work/mA"; hdiutil detach -quiet "$work/mB"

"$here/spotlight.sh" || no "0 Spotlight does not answer"
echo "== 0 the control: what only one application uses goes"
app /Applications/Lone.app org.ty.lone
data org.ty.lone
check "0 the settings of a lone application go" '[ "$(standing Lone Preferences/org.ty.lone.plist)" = chosen ]'

echo "== 2 a copy of the application that something else holds"
app /Applications/Inner.app org.tb.inner
app /Applications/Suite.app/Contents/Applications/Inner.app org.tb.inner
app /Applications/Suite.app org.tb.suite
data org.tb.inner
check "2a settings of an application that is also inside another one stay" '[ "$(standing Inner Preferences/org.tb.inner.plist)" != chosen ]'
mkdir -p ~/Downloads
app ~/Downloads/Twice.app org.ta.twice
app /Applications/Twice.app org.ta.twice
data org.ta.twice
sudo mdutil -i on / > /dev/null 2>&1
sudo mdutil -E / > /dev/null 2>&1
for _ in $(seq 120); do
  [ "$(mdfind -count 'kMDItemContentType == "com.apple.application-bundle"' 2> /dev/null || echo 0)" -gt 0 ] && break
  sleep 5
done
mdimport /Applications/Twice.app ~/Downloads/Twice.app 2> /dev/null
for _ in $(seq 60); do
  [ "$(mdfind 'kMDItemFSName == "Twice.app"' | wc -l)" -ge 2 ] && break
  sleep 5
done
echo "spotlight: $(mdutil -s / 2>&1 | tail -1), applications known: $(mdfind -count 'kMDItemContentType == "com.apple.application-bundle"')"
echo "twice known: $(mdfind 'kMDItemFSName == "Twice.app"' | wc -l)"
echo "Spotlight knows $(mdfind 'kMDItemFSName == "Twice.app"' | wc -l) copies of Twice, and a copy was never opened"
check "2b settings with a second copy that was never opened stay" '[ "$(standing /Applications/Twice.app Preferences/org.ta.twice.plist)" != chosen ]'
open -W ~/Downloads/Twice.app
check "2d settings with a second copy that was opened stay" '[ "$(standing /Applications/Twice.app Preferences/org.ta.twice.plist)" != chosen ]'
sudo mdutil -i off / > /dev/null 2>&1; sleep 3
check "2c settings stay when Spotlight cannot be asked" '[ "$(standing /Applications/Twice.app Preferences/org.ta.twice.plist)" != chosen ]'
"$here/spotlight.sh" || no "2c Spotlight does not answer again"
check "2c afterwards the control goes again" '[ "$(standing Lone Preferences/org.ty.lone.plist)" = chosen ]'

echo "== 2e a copy inside a very large application"
app /Applications/Deep.app org.tw.deep
app /Applications/Large.app org.tw.large
app /Applications/Large.app/Contents/SharedSupport/Deep.app org.tw.deep
mkdir -p /Applications/Large.app/Contents/Resources
for n in $(seq 4100); do : > "/Applications/Large.app/Contents/Resources/f$n"; done
data org.tw.deep
check "2e settings with a copy inside a very large application stay" '[ "$(standing /Applications/Deep.app Preferences/org.tw.deep.plist)" != chosen ]'

echo "== 3 services as they were"
app "$work/Srv.app" org.td.srv
sudo cp -R "$work/Srv.app" /Applications/
sudo chown -R root:wheel /Applications/Srv.app
job "$work/off.plist" org.td.srv.off /Applications/Srv.app/Contents/MacOS/p
sudo cp "$work/off.plist" /Library/LaunchDaemons/org.td.srv.off.plist
sudo chown root:wheel /Library/LaunchDaemons/org.td.srv.off.plist
data org.td.srv
"$G" remove Srv --yes > "$work/3a.txt" 2>&1 || { no "3a removing"; tail -3 "$work/3a.txt"; }
"$G" put-back > "$work/3a2.txt" 2>&1 || { no "3a putting back"; tail -3 "$work/3a2.txt"; }
sleep 2
check "3a a service of root that was off is still off" '[ "$(daemon org.td.srv.off)" = no ]'
sudo launchctl bootout system/org.td.srv.off 2> /dev/null
app /Applications/Agt.app org.te.agt
mkdir -p /Applications/Agt.app/Contents/Library/LaunchAgents
job /Applications/Agt.app/Contents/Library/LaunchAgents/org.te.agt.bg.plist org.te.agt.bg /Applications/Agt.app/Contents/MacOS/p
codesign --force --sign - /Applications/Agt.app 2> /dev/null
start() { launchctl bootstrap "gui/$(id -u)" /Applications/Agt.app/Contents/Library/LaunchAgents/org.te.agt.bg.plist; sleep 1; }
start
cat > "$work/answer.py" << 'PY'
import os, pty, sys, time
answer, *command = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.execv(command[0], command)
time.sleep(4)
os.write(fd, (answer + "\n").encode())
try:
    while os.read(fd, 4096):
        pass
except OSError:
    pass
_, code = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(code))
PY
python3 "$work/answer.py" n "$G" remove Agt --quit > /dev/null 2>&1
sleep 1
check "3c an agent still runs after the answer no" '[ "$(loaded org.te.agt.bg)" = yes ]'
"$G" remove Agt --yes --quit > /dev/null 2>&1
"$G" put-back > /dev/null 2>&1; sleep 2
check "3b an agent inside the application runs again after it was ended to quit" '[ "$(loaded org.te.agt.bg)" = yes ]'
launchctl bootout "gui/$(id -u)/org.te.agt.bg" 2> /dev/null

echo "== 3d the own folder cannot be written"
start
own="$L/Application Support/goneclean"
mkdir -p "$own/removals" "$own/removing"
chmod 500 "$own" "$own/removals" "$own/removing"
if "$G" remove Agt --yes --quit > "$work/3d.txt" 2>&1; then no "3d it removed without a record"; fi
chmod 700 "$own" "$own/removals" "$own/removing"
tail -1 "$work/3d.txt"
check "3d the agent runs and the application is there after a refusal" '[ "$(loaded org.te.agt.bg)" = yes ] && [ -e /Applications/Agt.app ]'
launchctl bootout "gui/$(id -u)/org.te.agt.bg" 2> /dev/null

echo "== 4 a folder that is made again"
mkdir -p /Applications/Maker
chmod 755 /Applications/Maker
app /Applications/Maker/Deep.app org.tk.deep
"$G" remove Deep --yes > /dev/null 2>&1
rmdir /Applications/Maker
"$G" put-back > /dev/null 2>&1
check "4 the folder has the rights that it had" '[ "$(stat -f %Sp /Applications/Maker)" = drwxr-xr-x ]'

echo "== 5 a folder with the name that is inside the application"
app /Applications/iTerm.app org.tn.iterm "<key>CFBundleName</key><string>iTerm2</string>"
mkdir -p "$L/Application Support/iTerm2"; echo d > "$L/Application Support/iTerm2/db"
"$G" show iTerm > "$work/iterm.txt"
check "5 it names the folder iTerm2" 'grep -q "Application Support/iTerm2" "$work/iterm.txt"'

echo "== 6 a service of root that runs from inside the application"
app "$work/Svc.app" org.tq.svc
sudo cp -R "$work/Svc.app" /Applications/
sudo chown -R root:wheel /Applications/Svc.app
job "$work/in.plist" org.tq.svc.in /Applications/Svc.app/Contents/MacOS/p
sudo cp "$work/in.plist" /Library/LaunchDaemons/org.tq.svc.in.plist
sudo chown root:wheel /Library/LaunchDaemons/org.tq.svc.in.plist
sudo launchctl bootstrap system /Library/LaunchDaemons/org.tq.svc.in.plist
sleep 1
"$G" remove Svc --yes --quit > "$work/svc.txt" 2>&1
echo "said: $(tail -1 "$work/svc.txt")"
check "6 it removes the application and ends its service" '[ ! -e /Applications/Svc.app ] && [ "$(daemon org.tq.svc.in)" = no ]'
"$G" put-back > /dev/null 2>&1; sleep 2
check "6 the service runs again after putting back" '[ "$(daemon org.tq.svc.in)" = yes ]'
sudo launchctl bootout system/org.tq.svc.in 2> /dev/null

echo "== 7 several applications taken out of the Dock and back"
dock() { defaults read com.apple.dock persistent-apps | grep bundle-identifier; }
dock > "$work/dock1"
for name in Notes Calendar Maps; do "$G" hide "$name" > "$work/7.txt" 2>&1 || { no "7 hiding $name"; tail -2 "$work/7.txt"; }; done
for name in Notes Calendar Maps; do "$G" hide "$name" --undo > "$work/7.txt" 2>&1 || { no "7 bringing back $name"; tail -2 "$work/7.txt"; }; done
sleep 3
dock > "$work/dock2"
check "7 the Dock is in the same order" 'diff "$work/dock1" "$work/dock2" > /dev/null'

cleanup() {
  sudo launchctl bootout system/org.td.srv.off 2> /dev/null
  sudo launchctl bootout system/org.tq.svc.in 2> /dev/null
  launchctl bootout "gui/$(id -u)/org.te.agt.bg" 2> /dev/null
  sudo rm -rf /Applications/Srv.app /Applications/Svc.app /Library/LaunchDaemons/org.td.srv.off.plist /Library/LaunchDaemons/org.tq.svc.in.plist
  rm -rf /Applications/Lone.app /Applications/Deep.app /Applications/Large.app /Applications/Inner.app /Applications/Suite.app /Applications/Twice.app ~/Downloads/Twice.app /Applications/Agt.app /Applications/Maker /Applications/iTerm.app
  rm -rf "$L/Application Support/iTerm2" "$L/Application Support/goneclean" ~/.Trash/*
  for id in org.ty.lone org.tw.deep org.tb.inner org.ta.twice org.td.srv org.tn.iterm; do
    rm -rf "$L/Application Support/$id" "$L/Caches/$id"; defaults delete "$id" 2> /dev/null
  done
  sudo rm -rf /Applications/goneclean.app
}
cleanup
echo "done status $status"
exit "$status"
