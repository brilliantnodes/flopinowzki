#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# ladder-auto.sh — pick the escrow stage from the balance, once a day.
#
# Day one on a fresh wallet is about reaching the refill floor, but not with one-FLOP rounds: a
# channel that small costs more to close than it holds, so a failed round strands it forever. Three
# FLOP is the smallest round that can still be recovered. Once the balance can carry a real session the same credits buy far more: a round that
# spends 12 is refunded 24, the next 24 becomes 48. So the ladder is not a fixed number - it is the
# largest round the balance can survive while still doubling through the day's three grants.
#
#   ./ladder-auto.sh            apply the stage that fits the balance
#   ./ladder-auto.sh --print    show what it would choose
#
# Runs once a day at 00:05 UTC (07:05 WIB) from the ladder job on the main box, and by hand
# after a manual seed. It writes only state/stage.json, so it needs no root.
set -uo pipefail
DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
# everything below reads config.json and the balance cache relative to the repository
cd "$DIR" || exit 1
STATE=${FLOP_STATE:-$DIR}
CFG=${FLOP_CONFIG:-config.json}
KS=${FLOP_KEYSTORE:-}

set -a; [ -f "$STATE/env" ] && . "$STATE/env"; set +a

if [ -z "$KS" ]; then
  KS=$(python3 -c '
import json, sys
try: print(json.load(open(sys.argv[1]))["wallets"][0]["keystore"])
except Exception: print("wallets/my-wallet.json")' "$CFG" 2>/dev/null || echo 'wallets/my-wallet.json')
fi

bal=$("$DIR/balcached.sh" "$KS" 2>/dev/null | tail -1)
case "$bal" in ''|*[!0-9.]*) echo "ladder-auto: balance unreadable — leaving the current stage"; exit 0;; esac

# stage: (min escrow, max escrow, daily spend target)
stage=$(awk -v b="$bal" 'BEGIN{
  if (b < 15)      { print "3 6 30" }
  else if (b < 60) { print "10 50 120" }
  else if (b < 200){ print "25 80 300" }
  else             { print "40 120 500" }
}')
read -r min_e max_e target <<<"$stage"

echo "ladder-auto: balance $bal FLOP -> escrow ${min_e}-${max_e}, target ${target} FLOP/day"

if [ "${1:-}" = "--print" ]; then
  exit 0
fi

# the stage lives next to the state, not in a unit: no root, no daemon-reload, and step.sh reads it
node -e '
const fs = require("fs")
const [f, min, max, target, balance] = process.argv.slice(1)
const stage = { min: Number(min), max: Number(max), target: Number(target),
                balance: Number(balance), at: new Date().toISOString() }
fs.writeFileSync(f + ".tmp", JSON.stringify(stage, null, 1))
fs.renameSync(f + ".tmp", f)
' "$STATE/stage.json" "$min_e" "$max_e" "$target" "$bal"
echo "ladder-auto: applied -> $STATE/stage.json"
