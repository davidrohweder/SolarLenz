#!/bin/bash
# Opens the built app in the simulator on each given screen and prints small pictures into the log.
# usage: tools/shots.sh <app path> <device udid> "name|launch arguments" ...
app="$1"; udid="$2"; shift 2
xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"
mkdir -p shots
# macOS has no timeout command
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
for spec in "$@"; do
  spec="${spec//\~/ }"
  name="${spec%%|*}"; args="${spec#*|}"
  echo "$(date +%T) $name"
  limit 20 xcrun simctl terminate "$udid" "edu.psu.djr6005.-D-SolarSystem" >/dev/null 2>&1
  began=$(date +%s)
  limit 40 xcrun simctl launch --stdout=/tmp/$name.log --stderr=/tmp/$name.err "$udid" "edu.psu.djr6005.-D-SolarSystem" $args >/dev/null || echo "LAUNCH FAILED $name"
  echo "launch took $(( $(date +%s) - began )) s"
  # Cloud Macs draw without a graphics chip, so full maps can take half a minute to appear.
  sleep "${SHOT_WAIT:-45}"
  limit 60 xcrun simctl io "$udid" screenshot "shots/$name.png" >/dev/null 2>&1
  xcrun simctl spawn "$udid" launchctl list 2>/dev/null | grep -q "djr6005" || { echo "NOT RUNNING $name"; tail -5 /tmp/$name.err; sleep 3; python3 tools/crash.py; }
  sips -s format jpeg -s formatOptions 62 --resampleWidth "${SHOT_WIDTH:-440}" "shots/$name.png" --out "shots/$name.jpg" >/dev/null
  case "$name" in lens*|table*) limit 40 xcrun simctl spawn "$udid" log show --last 75s --style compact --predicate 'subsystem == "SolarLenz"' 2>/dev/null | cut -c12-200 | grep -E "PROBE|loaded in" | sed "s/^/$name /" ;; esac
  echo "SHOT-BEGIN $name"; base64 -b 20000 -i "shots/$name.jpg"; echo "SHOT-END $name"
done
limit 40 xcrun simctl spawn "$udid" log show --last 15m --style compact --predicate 'subsystem == "SolarLenz"' 2>/dev/null | cut -c24-420 | sed -E 's/\[[0-9]+:[0-9a-f]+\]//' | grep -v "loaded in\|Glow from" | sort | uniq -c | head -70
