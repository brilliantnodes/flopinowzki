#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# earn-loop.sh — claim, spend 80% of what arrived, wait for it to settle, repeat.
#
# One faucet grant pays twice the spend since the last one, so the fastest way through a day is not
# one big round: it is claim -> spend most of the balance -> settle -> claim again, each cycle
# doubling. The loop stops when the faucet stops answering, when a round fails to settle, or after
# the requested number of cycles - never on a guess.
#
#   ./earn-loop.sh [cycles] [claim-rounds] [claim-minutes]
set -uo pipefail
DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
STATE=${FLOP_STATE:-$DIR}
CFG=${FLOP_CONFIG:-config.json}
if [ -z "$KS" ]; then
  KS=$(python3 -c '
import json, sys
try: print(json.load(open(sys.argv[1]))["wallets"][0]["keystore"])
except Exception: print("wallets/my-wallet.json")' "$DIR/$CFG" 2>/dev/null || echo 'wallets/my-wallet.json')
fi
KS=${FLOP_KEYSTORE:-}
CYCLES=${1:-4}
CLAIM_ROUNDS=${2:-6}
CLAIM_MIN=${3:-3}
GAIN_TRIES=${4:-20}
SHARE=${FLOP_SPEND_SHARE:-80}
LOG=$STATE/logs/earn-loop.log
mkdir -p "$STATE/logs"

export FLOP_DIR FLOP_STATE FLOP_CONFIG="$CFG" FLOP_KEYSTORE="$KS"
export FLOP_RPC=${FLOP_RPC:-https://testnet.flop.network}
cd "$DIR" || exit 1

say() { echo "$(date -u +%H:%M:%SZ) $*" | tee -a "$LOG"; }
tell() { "$DIR/bot.sh" "$*" >/dev/null 2>&1 || true; }

balance() { "$DIR/balcached.sh" --fresh "$KS" 2>/dev/null | tail -1; }

for cycle in $(seq 1 "$CYCLES"); do
  say "=== cycle $cycle/$CYCLES ==="

  # keep asking until the faucet says yes: a 503 means the request never reached the queue, so
  # giving up would only waste the wait. It backs off to once a minute between attempts.
  grant=0
  for attempt in $(seq 1 "$GAIN_TRIES"); do
    bash "$STATE/claim-until-granted.sh" "$CLAIM_ROUNDS" "$CLAIM_MIN" 2>&1 | tee -a "$LOG" | tail -3
    if tail -40 "$LOG" | grep -q "GRANTED on round"; then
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
  escrow=$(awk -v b="$bal" -v s="$SHARE" 'BEGIN{e=int(b*s/100); if(e<1)e=1; print e}')
  say "balance $bal FLOP -> escrow $escrow FLOP (${SHARE}%)"
  tell "💰 earn-loop cycle $cycle: balance $bal, spending $escrow"

  if awk "BEGIN{exit !($bal >= $escrow + 2)}"; then
    "$DIR/push.sh" 1 "$escrow" 2>&1 | tee -a "$LOG" | tail -4
    if ! tail -30 "$LOG" | grep -q "settled"; then
      say "round did not settle — stopping (escrow will come back by timeout)"
      tell "⚠️ earn-loop: escrow $escrow did not settle, stopped"
      exit 1
    fi
    tell "✅ earn-loop cycle $cycle settled at escrow $escrow"
  else
    say "balance $bal cannot fund escrow $escrow — stopping"
    exit 1
  fi
  sleep 5
done
say "earn-loop finished $CYCLES cycles"
tell "🏁 earn-loop finished $CYCLES cycles"
