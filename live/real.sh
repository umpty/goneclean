#!/usr/bin/env bash
# Three free applications of different kinds: used, shown, removed, put back and used again. Only in a virtual Mac.
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] && [ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only in the virtual Mac" >&2; exit 2; }
image=$1
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
L="$HOME/Library"
status=0
mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/goneclean.app" /Applications/
hdiutil detach -quiet "$mount"
G=/Applications/goneclean.app/Contents/MacOS/goneclean
no() { echo "FAIL $1"; status=1; }
ok() { echo "PASS $1"; }

install_dmg() {
  local file=$1 point
  point=$(mktemp -d)
  hdiutil attach -quiet -nobrowse -mountpoint "$point" "$file" || return 1
  cp -R "$point"/*.app /Applications/
  hdiutil detach -quiet "$point"
}
fetch() { curl -fsSL --retry 2 --max-time 240 -o "$1" "$2"; }
snap() { python3 "$here/snapshot.py" "$@"; }
quitting() { pkill -x "$2" 2> /dev/null; sleep 3; pkill -9 -x "$2" 2> /dev/null; sleep 1; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

try() { # name url kind process
  local name=$1 url=$2 kind=$3 process=$4 file="$work/$1.$3" app
  echo "== $name"
  if [ -f "dl/$name.$kind" ]; then
    echo "using the file that came with the run"
    cp "dl/$name.$kind" "$file"
  else
    echo "downloading $url"
    fetch "$file" "$url" || { echo "SKIP $name: no download"; return; }
  fi
  if [ "$kind" = zip ]; then ditto -x -k "$file" /Applications; else install_dmg "$file" || { no "$name install"; return; }; fi
  app=$(ls -d /Applications/*.app | grep -i "$name" | head -1)
  [ -n "$app" ] || { no "$name is not in Applications"; return; }
  local before="$work/$name.before"
  find "$L" -maxdepth 3 2> /dev/null | sort > "$before"
  echo "opening"; open "$app"; sleep 25
  pgrep -x "$process" > /dev/null && ok "$name runs" || echo "NOTE $name does not stay open"
  quitting "$name" "$process"
  find "$L" -maxdepth 3 2> /dev/null | sort > "$work/$name.after"
  limit 300 "$G" show "$app" > "$work/$name.show" 2>&1; echo "show exit $?"; sed -n 1,40p "$work/$name.show"
  limit 300 "$G" show "$app" --json > "$work/$name.json" 2> /dev/null
  python3 - "$work/$name.json" "$work/$name.after" "$name" << 'PY'
import json, os, sys
report = json.load(open(sys.argv[1]))
shown = {i["path"] for i in report["items"]} | set(report["sameName"])
lower = sys.argv[3].lower()
home = os.path.expanduser("~")
made = [l.strip() for l in open(sys.argv[2]) if lower in l.lower() and l.strip()]
missing = [p for p in made if not any(p == s or p.startswith(s + "/") or s.startswith(p + "/") for s in shown)]
print("things with its name made in the library: %d, not named by show: %d" % (len(made), len(missing)))
for p in missing[:15]: print("  not named:", p)
PY
  local places=("$app")
  while IFS= read -r p; do [ -n "$p" ] && places+=("$p"); done < <(python3 -c 'import json,sys; [print(i["path"]) for i in json.load(open(sys.argv[1]))["items"] if i["standing"]=="chosen" and i["path"]!=sys.argv[2]]' "$work/$name.json" "$app")
  snap "${places[@]}" > "$work/$name.s1" 2> /dev/null
  limit 600 "$G" remove "$app" --yes --quit > "$work/$name.removed" 2>&1 || { no "$name removing"; tail -3 "$work/$name.removed"; return; }
  tail -3 "$work/$name.removed"
  [ ! -e "$app" ] && ok "$name is gone" || no "$name is still there"
  limit 600 "$G" put-back > "$work/$name.back" 2>&1 || no "$name putting back"
  tail -2 "$work/$name.back"
  snap "${places[@]}" > "$work/$name.s2" 2> /dev/null
  if diff "$work/$name.s1" "$work/$name.s2" > "$work/$name.diff"; then ok "$name is the same after putting back"; else no "$name is not the same"; head -8 "$work/$name.diff"; fi
  codesign --verify --deep --strict "$app" 2> /dev/null && ok "$name signature" || echo "NOTE $name signature check failed (also before?)"
  open "$app"; sleep 15
  pgrep -x "$process" > /dev/null && ok "$name starts again" || echo "NOTE $name did not stay open after putting back"
  quitting "$name" "$process"
}

mdutil -s / 2>&1 | tail -1
[ -d dl ] || fetch "$work/rect.json" https://api.github.com/repos/rxhanson/Rectangle/releases/latest
rect=$(python3 -c 'import json,sys; print(next(a["browser_download_url"] for a in json.load(open(sys.argv[1]))["assets"] if a["name"].endswith((".dmg",".zip"))))' "$work/rect.json" 2> /dev/null)
vlc=""
[ -d dl ] || vlc=$(curl -fsSL --max-time 60 https://get.videolan.org/vlc/last/macosx/ | grep -o 'vlc-[0-9.]*-arm64\.dmg' | head -1)
try Rectangle "$rect" dmg Rectangle
try VLC "https://get.videolan.org/vlc/last/macosx/$vlc" dmg VLC
try Firefox "https://download.mozilla.org/?product=firefox-latest&os=osx&lang=en-US" dmg firefox
echo "done status $status"
exit "$status"
