#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# spend-until-dry.sh — keep settling sessions while the faucet allowance is closed.
#
# No refill is possible until the daily cap reopens, so every round here is paid from the balance.
# The open fee is roughly fixed per session, so one big round wastes far less of it than many small
# ones: halving the balance each time keeps the last round meaningful and stops before the balance
# can no longer cover a fee.
#
#   ./spend-until-dry.sh [min-escrow] [stops-after-failed-rounds]
set -uo pipefail
DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
STATE=${FLOP_STATE:-$DIR}
CFG=${FLOP_CONFIG:-config.json}
KS=${FLOP_KEYSTORE:-}
if [ -z "$KS" ]; then
  KS=$(python3 -c '
import json, sys
try: print(json.load(open(sys.argv[1]))["wallets"][0]["keystore"])
except Exception: print("wallets/my-wallet.json")' "$DIR/$CFG" 2>/dev/null || echo 'wallets/my-wallet.json')
fi
MIN_ESCROW=${1:-3}   # below this a failed channel is not worth the fee to close
FAIL_MAX=${2:-2}
# FLOP_RESERVE is money this loop must not touch: it is what the next refill cycle starts from
RESERVE=${FLOP_RESERVE:-0}
LOG=$STATE/logs/spend-until-dry.log
mkdir -p "$STATE/logs" "$STATE/state"

export FLOP_DIR="$DIR" FLOP_STATE="$STATE" FLOP_CONFIG="$CFG"
export FLOP_RPC=${FLOP_RPC:-https://testnet.flop.network}
cd "$DIR" || exit 1

say() { echo "$(date -u +%H:%M:%SZ) $*" | tee -a "$LOG"; }
tell() { "$DIR/bot.sh" "$*" >/dev/null 2>&1 || true; }
balance() { "$DIR/balcached.sh" --fresh "$KS" 2>/dev/null | tail -1; }

fail=0
round=0
while :; do
  bal=$(balance)
  case "$bal" in ''|*[!0-9.]*) say "balance unreadable — stopping"; break;; esac
  escrow=$(awk -v b="$bal" -v r="$RESERVE" 'BEGIN{e=int((b-r)/2); if(e<1)e=1; print e}')
  if [ "$escrow" -lt "$MIN_ESCROW" ] || awk -v b="$bal" -v r="$RESERVE" 'BEGIN{exit !(b - r < 1)}'; then
    say "balance $bal with reserve $RESERVE cannot fund an escrow of $MIN_ESCROW — stopping"
    break
  fi
  round=$((round + 1))
  say "round $round: balance $bal -> escrow $escrow"
  out=$("$DIR/push.sh" 1 "$escrow" 2>&1)
  echo "$out" | tail -4 | sed 's/^/  /' | tee -a "$LOG"
  if echo "$out" | grep -q "settled"; then
    fail=0
    tell "🟢 spend-until-dry round $round settled at $escrow FLOP (balance was $bal)"
  else
    fail=$((fail + 1))
    tell "⚠️ spend-until-dry round $round did not settle at $escrow FLOP ($fail/$FAIL_MAX)"
    [ "$fail" -ge "$FAIL_MAX" ] && { say "two rounds without a settlement — stopping"; break; }
  fi
  sleep 5
done
final=$(balance)
say "stopped after $round round(s), balance $final"
tell "🏁 spend-until-dry stopped: $round round(s), balance $final FLOP"
