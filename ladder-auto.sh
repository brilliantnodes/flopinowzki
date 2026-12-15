#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# ladder-auto.sh — pick the escrow stage from the balance, once a day.
#
# Day one on a fresh wallet is about reaching the refill floor: one FLOP a round, three rounds, three
# tens back. Once the balance can carry a real session the same credits buy far more: a round that
# spends 12 is refunded 24, the next 24 becomes 48. So the ladder is not a fixed number - it is the
# largest round the balance can survive while still doubling through the day's three grants.
#
#   ./ladder-auto.sh            apply the stage that fits the balance
#   ./ladder-auto.sh --print    show what it would choose
#
# Runs from flop-ladder.timer at 00:05 UTC (07:05 WIB), and by hand after a manual seed.
set -uo pipefail
DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
STATE=${FLOP_STATE:-$DIR}
CFG=${FLOP_CONFIG:-config.json}
KS=${FLOP_KEYSTORE:-}
DROPIN=/etc/systemd/system/flop-step.service.d/tiny.conf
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
  if (b < 15)      { print "1 1 30" }
  else if (b < 60) { print "10 50 120" }
  else if (b < 200){ print "25 80 300" }
  else             { print "40 120 500" }
}')
read -r min_e max_e target <<<"$stage"

echo "ladder-auto: balance $bal FLOP -> escrow ${min_e}-${max_e}, target ${target} FLOP/day"

if [ "${1:-}" = "--print" ]; then
  exit 0
fi

if [ ! -w "$(dirname "$DROPIN")" ]; then
  echo "ladder-auto: cannot write $DROPIN (run with sudo)"; exit 1
fi
mkdir -p "$(dirname "$DROPIN")"
cat > "$DROPIN" <<EOF
[Service]
Environment=FLOP_MIN_ESCROW=$min_e
Environment=FLOP_MAX_ESCROW=$max_e
Environment=FLOP_DAILY_SPEND_TARGET=$target
EOF
systemctl daemon-reload
echo "ladder-auto: applied"
