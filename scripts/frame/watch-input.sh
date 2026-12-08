#!/usr/bin/env bash
# Record XI2 raw input events on Xwayland displays for a few seconds.
# Usage: watch-input.sh [seconds] [display ...]   (default: 5 :0 :1)
# Prints one line per event: display, event type, source device id, detail.
# Device ids on gamescope's Xwaylands: 4/5 = XTEST (injected inside that X
# server only), 6/7 = xwayland-pointer / relative-pointer, 9 = xwayland-keyboard
# (input that came through gamescope).
secs="${1:-5}"; shift || true
displays=("$@"); (( ${#displays[@]} )) || displays=(:0 :1)
for d in "${displays[@]}"; do
  DISPLAY="$d" timeout "$secs" xinput test-xi2 --root 2>/dev/null | awk -v d="$d" '
    /^EVENT type/ { type=$0; sub(/.*\(/,"",type); sub(/\).*/,"",type); src=""; det=""; next }
    /device:/ && !src { src=$0; sub(/.*\(/,"",src); sub(/\).*/,"",src) }
    /detail:/ { det=$2 }
    /^ *$/ && type { printf "%s %s src=%s detail=%s\n", d, type, src, det; type="" }
  ' &
done
wait
