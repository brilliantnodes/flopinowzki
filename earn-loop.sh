#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# earn-loop.sh — claim, spend 80% of what arrived, wait for it to settle, repeat.
#
# A grant pays twice the spend since the last one, so the fastest way through a day is not one big
# round: it is claim -> spend most of the balance -> settle -> claim again, each cycle doubling. Every
# check here reads the output of the command it just ran, never the shared log, because a log that
# still holds the previous cycle's success will report that success as this one's.
#
#   ./earn-loop.sh [cycles] [claim-rounds] [claim-minutes] [claim-attempts]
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
CYCLES=${1:-4}
CLAIM_ROUNDS=${2:-6}
CLAIM_MIN=${3:-3}
GAIN_TRIES=${4:-20}
SHARE=${FLOP_SPEND_SHARE:-80}
# money this loop must not touch: the next cycle needs a round it can afford
RESERVE=${FLOP_RESERVE:-0}
# a channel smaller than this costs more to close than it holds when it fails
MIN_ESCROW=${FLOP_MIN_ESCROW:-3}
LOG=$STATE/logs/earn-loop.log
mkdir -p "$STATE/logs" "$STATE/state"

export FLOP_DIR="$DIR" FLOP_STATE="$STATE" FLOP_CONFIG="$CFG"
export FLOP_RPC=${FLOP_RPC:-https://testnet.flop.network}
cd "$DIR" || exit 1

say() { echo "$(date -u +%H:%M:%SZ) $*" | tee -a "$LOG"; }
tell() { "$DIR/bot.sh" "$*" >/dev/null 2>&1 || true; }
balance() { "$DIR/balcached.sh" --fresh "$KS" 2>/dev/null | tail -1; }

for cycle in $(seq 1 "$CYCLES"); do
  say "=== cycle $cycle/$CYCLES ==="

  # keep asking until the faucet says yes: the exit code is the answer, not the log
  grant=0
  for attempt in $(seq 1 "$GAIN_TRIES"); do
    if bash "$DIR/claim-until-granted.sh" "$CLAIM_ROUNDS" "$CLAIM_MIN" 2>&1 | tee -a "$LOG" | tail -3 | grep -q "GRANTED"; then
      grant=1
      break
    fi
    say "attempt $attempt/$GAIN_TRIES got no grant — waiting 60s, same nonce"
    sleep 60
  done
  if [ "$grant" != "1" ]; then
    say "no grant after $GAIN_TRIES attempts — stopping (balance untouched)"
    tell "⚠️ earn-loop: no grant after $GAIN_TRIES attempts, stopped"
    exit 1
  fi

  bal=$(balance)
  case "$bal" in ''|*[!0-9.]*) say "balance unreadable — stopping"; exit 1;; esac
  # the share is taken from what sits ABOVE the reserve: the reserve is never spendable
  escrow=$(awk -v b="$bal" -v s="$SHARE" -v r="$RESERVE" 'BEGIN{e=int((b-r)*s/100); print (e<1?1:e)}')
  say "balance $bal FLOP -> escrow $escrow FLOP (${SHARE}% of what is above the $RESERVE reserve)"
  tell "💰 earn-loop cycle $cycle: balance $bal, spending $escrow"

  # guard on what is actually spendable; bal >= escrow + 2 alone let the reserve be spent
  if ! awk -v b="$bal" -v r="$RESERVE" -v e="$escrow" 'BEGIN{exit !((b - r) >= e + 2)}'; then
    say "balance $bal with reserve $RESERVE cannot fund escrow $escrow — stopping"
    exit 1
  fi
  if [ "$escrow" -lt "$MIN_ESCROW" ]; then
    say "escrow $escrow is below the $MIN_ESCROW floor — stopping rather than stranding a tiny channel"
    exit 1
  fi

  out=$("$DIR/push.sh" 1 "$escrow" 2>&1)
  echo "$out" | tail -4 | sed 's/^/  /' | tee -a "$LOG"
  if echo "$out" | grep -q "settled"; then
    tell "✅ earn-loop cycle $cycle settled at escrow $escrow"
  else
    say "round did not settle — stopping (escrow comes back by timeout)"
    tell "⚠️ earn-loop: escrow $escrow did not settle, stopped"
    exit 1
  fi
  sleep 5
done
say "earn-loop finished $CYCLES cycles"
tell "🏁 earn-loop finished $CYCLES cycles"
