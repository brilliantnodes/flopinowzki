#!/usr/bin/env bash
# cycle.sh — spend half, take the refill, spend the bigger half, repeat.
#
# The faucet pays a refill of 10 FLOP per claim when you have spent since the last grant, and
# caps the day at 1000 FLOP. So the balance only grows if each round spends a large slice and
# then collects the refill on top of it. Spending half the balance is the rule: big enough to
# always qualify for the refill, small enough that a total loss still leaves a next round.
#
#   ./cycle.sh <cycles>        # default 3
# paths: everything lives next to this script unless FLOP_DIR / FLOP_STATE say otherwise
FLOP_DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
FLOP_STATE=${FLOP_STATE:-$FLOP_DIR}
set -uo pipefail
cd $FLOP_DIR || exit 1

CYCLES=${1:-3}
KS=$FLOP_STATE/wallet.json
ESCROW=$(python3 -c "import json;print(json.load(open('$FLOP_DIR/config.win2.json')).get('escrow',1))")

balance() { node "$FLOP_DIR/bal.mjs" "$KS" 2>/dev/null | tail -1; }

for c in $(seq 1 "$CYCLES"); do
  bal=$(balance)
  escrow=$(python3 -c "import json;print(json.load(open('$FLOP_DIR/config.win2.json')).get('escrow',1))")
  echo "=== cycle $c/$CYCLES — balance $bal FLOP — escrow $escrow (setengah saldo) ==="

  if awk "BEGIN{exit !($bal < $escrow + 2)}"; then
    echo "balance too low for escrow $escrow — taking the refill instead"
  else
    $FLOP_STATE/push.sh 1 "$escrow" 2>&1 | grep -vE "^refreshing" | sed 's/^/  /'
  fi

  echo "  -- refill --"
  $FLOP_STATE/dailyclaim.sh --quiet 2>&1 | sed 's/^/  /'

  # re-derive the escrow from the new balance before the next cycle
  $FLOP_STATE/walletwatch.sh --quiet 2>&1 | sed 's/^/  /'

  now=$(balance)
  echo "=== cycle $c done — balance $now FLOP ==="
done
echo "final balance: $(balance) FLOP"
