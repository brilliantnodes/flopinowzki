#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# settle-then-claim.sh — wait for this wallet's session to finish, then ask the faucet for the refill.
#
# Order matters: a claim made while a session is still open reads a balance that the session has
# already spent, and the refill it computes is for the spend that was there before. So the claim
# waits for every session on the wallet to exit, then starts the nonce-pinned loop.
#
#   ./settle-then-claim.sh [rounds] [minutes-per-round]
set -uo pipefail
DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
STATE=${FLOP_STATE:-$DIR}
CFG=${FLOP_CONFIG:-config.json}
KS=${FLOP_KEYSTORE:-}
# the keystore follows the config, exactly as step.sh does it
if [ -z "$KS" ]; then
  KS=$(python3 -c '
import json, sys
try: print(json.load(open(sys.argv[1]))["wallets"][0]["keystore"])
except Exception: print("wallets/my-wallet.json")' "$DIR/$CFG" 2>/dev/null || echo 'wallets/my-wallet.json')
fi
if [ -z "$KS" ]; then
  KS=$(python3 -c '
import json, sys
try: print(json.load(open(sys.argv[1]))["wallets"][0]["keystore"])
except Exception: print("wallets/my-wallet.json")' "$DIR/$CFG" 2>/dev/null || echo 'wallets/my-wallet.json')
fi
ROUNDS=${1:-12}
PER_ROUND=${2:-3}
WAIT_MAX=${3:-1800}          # give the session at most 30 minutes to settle
LOG=$STATE/logs/settle-then-claim.log

say() { echo "$(date -u +%H:%M:%SZ) $*" | tee -a "$LOG"; }

say "waiting for the session on $CFG to finish (max ${WAIT_MAX}s)"
waited=0
while pgrep -f "session.mjs .*$(basename "$DIR")|push.sh 1" >/dev/null 2>&1; do
  sleep 20
  waited=$((waited + 20))
  if [ "$waited" -ge "$WAIT_MAX" ]; then
    say "still running after ${WAIT_MAX}s — claiming anyway"
    break
  fi
done
say "sessions clear after ${waited}s"

export FLOP_DIR="$DIR" FLOP_STATE="$STATE" FLOP_CONFIG="$CFG"
export FLOP_RPC=${FLOP_RPC:-https://testnet.flop.network}
cd "$DIR" || exit 1

bash "$STATE/claim-until-granted.sh" "$ROUNDS" "$PER_ROUND" 2>&1 | tee -a "$LOG"
