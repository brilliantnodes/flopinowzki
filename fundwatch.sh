#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# fundwatch.sh — the faucet cannot pay while its own wallet is empty.
#
# /limits reports faucet.status "low_balance" and funded false while its balance sits under the
# operating threshold. Retrying a claim in that state only burns rate-limit budget, so this
# checks the faucet's health first and only then lets a claimer run.
#
#   ./fundwatch.sh              print the status; exit 0 if paying, 10 if not
#   ./fundwatch.sh --quiet      print ONLY when the faucet starts paying (cron watchdog)
#   ./fundwatch.sh --claim      when paying, run a 20-minute claim window for the main wallet
# paths: everything lives next to this script unless FLOP_DIR / FLOP_STATE say otherwise
FLOP_DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
FLOP_STATE=${FLOP_STATE:-$FLOP_DIR}
set -uo pipefail
cd "$FLOP_DIR" || exit 1

QUIET=0; CLAIM=0
for a in "$@"; do
  [ "$a" = "--quiet" ] && QUIET=1
  [ "$a" = "--claim" ] && CLAIM=1
done

LIMITS=$(curl -s --max-time 20 https://faucet.flop.network/limits || echo '{}')
read -r STATUS FUNDED BAL <<<"$(printf '%s' "$LIMITS" | python3 -c "
import sys, json
d = json.load(sys.stdin)
f = d.get('faucet') or {}
print(f.get('status','?'), str(f.get('funded')).lower(), f.get('balanceFlop','?'))
" 2>/dev/null || echo '? unknown ?')"

STATE=.fundwatch.state
PREV=$(cat "$STATE" 2>/dev/null || echo '')
NOW="$STATUS/$FUNDED/$BAL"
printf '%s' "$NOW" > "$STATE"

PAYING=0
[ "$FUNDED" = "true" ] && [ "$STATUS" != "low_balance" ] && PAYING=1

if [ "$PAYING" = "0" ]; then
  [ "$QUIET" = "1" ] && exit 10
  echo "faucet status=$STATUS funded=$FUNDED balance=${BAL} FLOP — not paying, no claim attempted"
  exit 10
fi

if [ "$PREV" != "$NOW" ] || [ "$QUIET" = "0" ]; then
  echo "faucet is paying — status=$STATUS balance=${BAL} FLOP"
fi

if [ "$CLAIM" = "1" ]; then
  cd "$FLOP_DIR" 2>/dev/null || { echo "claimer directory missing"; exit 1; }
  timeout 600 node claim.mjs --config config.win2.json 2>&1 \
    | grep -E "granted|finalized|202 pending|daily cap|rate limited|refused" | tail -10
  # a funded window is short: once the main wallet has had its turn, take the two starters too
  timeout 600 node claim.mjs --config config.claim2.json 2>&1 \
    | grep -E "granted|finalized|202 pending|daily cap|rate limited|refused" | tail -10
fi
exit 0
