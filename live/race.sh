# usage: race.sh <dmg> <name> <turns>   (runs in the virtual Mac only)
[ "$GITHUB_ACTIONS" = true ] || { echo "only in the virtual Mac" >&2; exit 2; }
m=$(mktemp -d); hdiutil attach -quiet -nobrowse -mountpoint $m $1; rm -rf /tmp/$2.app; cp -R $m/goneclean.app /tmp/$2.app; hdiutil detach -quiet $m
G=/tmp/$2.app/Contents/MacOS/goneclean; A=/Applications/Stress.app
if [ ! -x stressed ]; then cat > stressed.swift <<'S'
import Foundation
// Like a real application: without settings it begins with new ones. It waits for the application itself, not for goneclean.
let marker = CommandLine.arguments[1]
_ = UserDefaults(suiteName: "org.stress.other")!.string(forKey: "warm")
FileManager.default.createFile(atPath: marker, contents: nil)
while access("/Applications/Stress.app/Contents/Info.plist", F_OK) != 0 { usleep(20) }
let d = UserDefaults(suiteName: "org.stress.app")!
let old = d.string(forKey: "key")
if old == nil { d.set("NEW", forKey: "key"); d.synchronize() }
print(old ?? "none")
S
swiftc -swift-version 5 stressed.swift -o stressed || exit 1; fi
began=0; clobbered=0; failed=0; stale=0
for i in $(seq $3); do
  rm -rf $A early.txt ready; mkdir -p $A/Contents/MacOS; cp stressed $A/Contents/MacOS/s
  printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.stress.app</string><key>CFBundleExecutable</key><string>s</string></dict></plist>' > $A/Contents/Info.plist
  defaults delete org.stress.app >/dev/null 2>&1; defaults write org.stress.app key -string first$i
  $G remove Stress --yes >/dev/null 2>&1 || failed=$((failed+1))
  [ -z "$(defaults read org.stress.app key 2>/dev/null)" ] || stale=$((stale+1))
  ./stressed ready > early.txt & p=$!
  while [ ! -e ready ]; do sleep 0.01; done
  $G put-back >/dev/null 2>&1 || failed=$((failed+1)); wait $p
  [ "$(cat early.txt)" = first$i ] || began=$((began+1)); sleep 0.5
  [ "$(defaults read org.stress.app key 2>/dev/null)" = first$i ] || clobbered=$((clobbered+1))
done
echo "RESULT $2: $3 turns, an application opened the moment it was back: began empty $began, settings lost for good $clobbered, commands failed $failed, old settings seen after removal $stale"
rm -rf $A; defaults delete org.stress.app
