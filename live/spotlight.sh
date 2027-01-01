#!/usr/bin/env bash
# Without Spotlight goneclean cannot be sure that there is no other copy, and keeps what applications share. So the
# tests that expect it to go need a Spotlight that answers. Only in a virtual Mac.
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only in the virtual Mac" >&2; exit 2; }
known() { mdfind "kMDItemContentType == 'com.apple.application-bundle'" 2> /dev/null | wc -l | tr -d ' '; }
for job in com.apple.metadata.mds com.apple.metadata.mds.index com.apple.metadata.mds.scan; do
  sudo launchctl enable "system/$job" 2> /dev/null
  sudo launchctl bootstrap system "/System/Library/LaunchDaemons/$job.plist" 2> /dev/null
done
sudo mdutil -a -i on > /dev/null 2>&1
for _ in $(seq 120); do
  [ "$(known)" -gt 0 ] && exit 0
  sleep 5
done
echo "Spotlight does not answer" >&2
exit 1
