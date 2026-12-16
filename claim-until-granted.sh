#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# claim-until-granted.sh — keep asking the faucet with ONE nonce until a grant finalises.
#
# The faucet's answer is the only authority: 503 "capacity full" means the request never reached the
# queue, so retrying costs nothing and the nonce must not change. This loop re-seeds the same nonce
# before every attempt (claim.mjs clears it on some branches), stops the moment a grant finalises,
# and gives up after a bounded number of rounds so a stuck night does not spin forever.
#
#   ./claim-until-granted.sh [rounds] [minutes-per-round]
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
ROUNDS=${1:-24}
PER_ROUND=${2:-10}
LOG=$STATE/logs/claim-until-granted.log
mkdir -p "$STATE/logs"

export FLOP_RPC=${FLOP_RPC:-https://testnet.flop.network}
export FLOP_STATE FLOP_CONFIG="$CFG"

NONCE_FILE=$STATE/tg/claim-nonce
if [ ! -s "$NONCE_FILE" ]; then
  date +%s%3N | tr -d '\n' > "$NONCE_FILE"
fi
NONCE=$(cat "$NONCE_FILE")
echo "$(date -u +%H:%M:%SZ) claim-until-granted: nonce $NONCE, up to $ROUNDS x ${PER_ROUND}m" | tee -a "$LOG"

seed() {
  node -e '
const fs = require("fs")
const [file, nonce] = process.argv.slice(1)
let st = {}
try { st = JSON.parse(fs.readFileSync(file, "utf8")) } catch {}
st.nonce = nonce            // the same nonce, every round
st.receipt = null
fs.writeFileSync(file + ".tmp", JSON.stringify(st))
fs.renameSync(file + ".tmp", file)
' "$STATE/state-claim.json" "$NONCE"
}

for i in $(seq 1 "$ROUNDS"); do
  seed
  out=$(cd "$DIR" && timeout $((PER_ROUND * 60)) node claim.mjs --config "$CFG" 2>&1)
  echo "$out" | grep -E "finalized|granted|daily cap|low_balance|rate limited|refused" | tail -3 | sed 's/^/  /' | tee -a "$LOG"
  if echo "$out" | grep -q "finalized"; then
    echo "$(date -u +%H:%M:%SZ) claim-until-granted: GRANTED on round $i" | tee -a "$LOG"
    rm -f "$NONCE_FILE"
    exit 0
  fi
  sleep 10
done
echo "$(date -u +%H:%M:%SZ) claim-until-granted: no grant after $ROUNDS rounds" | tee -a "$LOG"
exit 1
