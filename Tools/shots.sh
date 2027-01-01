#!/bin/bash
# Pictures of every window. Usage: shots.sh <simulator> <folder>
D=$1; O=$2; mkdir -p "$O"; B=app.saqr.ios
shot() { n=$1; shift; xcrun simctl terminate "$D" $B 2>/dev/null; xcrun simctl launch "$D" $B -demo "$@" >/dev/null; sleep ${W:-2}; xcrun simctl io "$D" screenshot "$O/$n.png" >/dev/null 2>&1; }
W=5 shot list; shot row -open row; shot green -chrome 0F3D2E -open row; shot plain -chrome 0 -theme dark -open options -tab 2; shot dark -theme dark -open row
for w in add progress done delete help about batch; do shot $w -theme light -open $w; done
for t in 0 1 3; do shot options$t -open options -tab $t; done
shot file -open file -url https://example.com/files/report.pdf; shot browser -open browser
xcrun simctl terminate "$D" $B; xcrun simctl launch "$D" $B >/dev/null; sleep 2; xcrun simctl io "$D" screenshot "$O/empty.png"; xcrun simctl openurl "$D" 'saqr://add?text=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DjNQXAC9IVRw'; sleep 12; xcrun simctl io "$D" screenshot "$O/shared-youtube.png"
