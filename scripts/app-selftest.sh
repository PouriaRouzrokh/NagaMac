#!/bin/bash
# Runs the app's own checks in its real window. With a model such as nagaV2Pro, it uses a simulated mouse.
# Without one it uses the connected mouse, on a spare onboard profile that it removes afterwards.
cd "$(dirname "$0")/.."
CONFIG=debug scripts/build-app.sh 2>&1 | grep -E 'error|complete!'
LOG=$(mktemp)
open -n -W --stderr "$LOG" "build.noindex/Naga Mac.app" --args -selftest YES ${1:+-demo "$1"} ${SHOTS:+-shots "$SHOTS"} & W=$!
for _ in $(seq 1000); do
  sleep 0.2; kill -0 $W 2>/dev/null || break
  # With SHOTS set to a folder, the app asks for pictures of its window along the way.
  if [[ -n "${SHOTS:-}" && -f "$SHOTS/request" ]]; then
    read -r ID NAME < "$SHOTS/request"; screencapture -x -o -l "$ID" "$SHOTS/$NAME.png"; rm -f "$SHOTS/request"
  fi
done
cat "$LOG"; grep -q "All app checks passed" "$LOG"
