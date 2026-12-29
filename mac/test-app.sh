#!/bin/bash
# Runs the finished app the way a person would: from the disk image, with a crash and a normal quit. Changes network settings.
set -uo pipefail
cd "$(dirname "$0")"
bad=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; bad=1; fi; }
ours() { networksetup -getautoproxyurl "$net" | tr '\n' ' ' | grep -q '127.0.0.1:471.*Enabled: Yes'; }
wait_for() { for _ in $(seq 40); do eval "$1" && return 0; sleep 0.5; done; return 1; }
data="$HOME/Library/Application Support/NetSpeedMonitor"
dev=$(route -n get default | awk '/interface/{print $2}')
net=$(networksetup -listnetworkserviceorder | grep -B1 "Device: $dev)" | head -1 | sed -E 's/^\([0-9*]+\) //')
echo "      network: $net ($dev)"

hdiutil attach -quiet -nobrowse -mountpoint /tmp/nsm dist/NetSpeedMonitor.dmg
cp -R "/tmp/nsm/NetSpeed Monitor.app" /Applications/
hdiutil detach -quiet /tmp/nsm
bin="/Applications/NetSpeed Monitor.app/Contents/MacOS/NetSpeedMonitor"
check "runs on Apple silicon and Intel" "lipo -archs '$bin' | grep -q arm64 && lipo -archs '$bin' | grep -q x86_64"

open "/Applications/NetSpeed Monitor.app"
check "the app starts" "wait_for 'pgrep -xq NetSpeedMonitor'"
sleep 5
check "it keeps running" "pgrep -xq NetSpeedMonitor"
check "settings are saved" "[ -f '$data/settings.json' ]"
ps -o %cpu,rss,time -p "$(pgrep -x NetSpeedMonitor | head -1)"
open "/Applications/NetSpeed Monitor.app"; sleep 3
check "opening it twice keeps one copy" "[ \$(pgrep -x NetSpeedMonitor | wc -l) = 1 ]"
pkill -TERM -x NetSpeedMonitor
check "it quits" "wait_for '! pgrep -xq NetSpeedMonitor'"

python3 - "$data/settings.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1])); s["combinedOn"] = True; json.dump(s, open(sys.argv[1], "w"))
PY
open "/Applications/NetSpeed Monitor.app"
check "combined internet comes back on" "wait_for ours"
port=$(networksetup -getautoproxyurl "$net" | sed -nE 's/.*127.0.0.1:([0-9]+).*/\1/p')
sleep 2
check "websites load through the app" "[ \$(curl -s -m 20 -x http://127.0.0.1:$port -o /dev/null -w '%{http_code}' https://www.apple.com) = 200 ]"
pkill -KILL -f 'MacOS/NetSpeedMonitor$'
check "after a crash the normal settings return" "wait_for '! ours'"
check "nothing is left running" "wait_for '! pgrep -xq NetSpeedMonitor'"

open "/Applications/NetSpeed Monitor.app"
check "it starts again after a crash" "wait_for ours"
pkill -TERM -f 'MacOS/NetSpeedMonitor$'
check "quitting puts the normal settings back" "wait_for '! ours'"
wait_for '! pgrep -xq NetSpeedMonitor'
for f in ~/Library/Logs/DiagnosticReports/NetSpeedMonitor*.ips; do
  [ -e "$f" ] || continue
  echo "FAIL  a crash report was written"; bad=1
  python3 - "$f" <<'PY'
import json, sys
s = open(sys.argv[1]).read().split("\n", 1)[1]; d = json.loads(s)
print("     ", d.get("exception"), d.get("asi"))
for t in d["threads"]:
    if t.get("triggered"):
        for x in t["frames"][:25]: print("     ", d["usedImages"][x["imageIndex"]].get("name"), x.get("symbol"), x.get("sourceLine", ""))
PY
done
[ $bad = 0 ] && echo "All passed"
exit $bad
