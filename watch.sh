#!/bin/bash
# Live view of what Murmur is doing. Hold your hotkey and watch it change.
STATUS="$HOME/Library/Application Support/Murmur/status.json"
HIST="$HOME/Library/Application Support/Murmur/history.json"
echo "Watching Murmur — hold your hotkey and speak. Ctrl-C to stop."
echo ""
last=""
while true; do
  phase=$(python3 -c "import json;print(json.load(open('$STATUS'))['phase'])" 2>/dev/null || echo "?")
  count=$(python3 -c "import json;print(len(json.load(open('$HIST'))))" 2>/dev/null || echo 0)
  line="phase: $phase   dictations: $count"
  if [ "$line" != "$last" ]; then
    printf "\r\033[K%s\n" "$line"
    if [ "$phase" = "inserted" ]; then
      python3 -c "
import json
d=json.load(open('$HIST'))
if d: print('   -> ' + d[0]['final'][:100])
" 2>/dev/null
    fi
    last="$line"
  fi
  sleep 0.3
done
