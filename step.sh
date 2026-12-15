#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# step.sh — one careful step: one session at the ladder rung the balance allows, then one claim.
#
# A long-running ladder dies with the RPC: one dropped socket at minute 40 takes the whole run
# with it. This does a single step and exits, so it can be driven by a scheduler and a failure
# costs one tick instead of an afternoon.
#
# The rung is derived from the balance (balance/10, kept between 1 and 64): below 5 FLOP of
# spend the refill is the flat 10 FLOP minimum, so there is nothing to gain from tiny rungs,
# and past 5 the payout doubles with the spend.
#
#   ./step.sh            do one rung and one claim
#   ./step.sh 16         force a specific escrow
FLOP_DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
FLOP_STATE=${FLOP_STATE:-$FLOP_DIR}
# exported so every child (journal, pick, bal, vouchers) agrees on one state directory
export FLOP_STATE
export FLOP_DIR
CFG=${FLOP_CONFIG:-config.json}
KS=${FLOP_KEYSTORE:-wallets/my-wallet.json}
set -uo pipefail
cd "$FLOP_DIR" || exit 1

CLAIM_MIN=${FLOP_CLAIM_MINUTES:-4}
bal=$("$FLOP_DIR/balcached.sh" "$KS" 2>/dev/null | tail -1)
case "$bal" in ''|*[!0-9.]*) echo "step: balance unavailable (RPC) - skipping this tick"; exit 0;; esac

if [ "${1:-}" != "" ]; then
  escrow=$1
else
  # the rung is a slice of the balance: /10 keeps rounds small, /2 spends half per grant,
  # which is what the 3-grants-per-IP-per-day limit actually rewards
  div=${FLOP_ESCROW_DIV:-10}
  escrow=$(awk -v b="$bal" -v d="$div" 'BEGIN{e=int(b/d); if(e<1)e=1; if(e>64)e=64; print e}')
fi

say() { echo "$@"; }

if awk "BEGIN{exit !($bal >= $escrow + 2)}"; then
  v0=$(node "$FLOP_DIR/vouchers.mjs" --config "$CFG" --total 2>/dev/null | tail -1)
  out=$("$FLOP_DIR/push.sh" 1 "$escrow" 2>&1 | grep -vE "^refreshing")
  v1=$(node "$FLOP_DIR/vouchers.mjs" --config "$CFG" --total 2>/dev/null | tail -1)
  case "$out" in *"settled"*) say "step: session settled at escrow $escrow (voucher $v0 -> $v1)";;
                *) say "step: no settlement at escrow $escrow - miner parked";; esac
else
  say "step: balance $bal cannot fund escrow $escrow - claiming only"
fi

before=$bal
timeout $(( CLAIM_MIN * 60 )) node claim.mjs --config "$CFG" 2>&1 | grep -E "finalized|granted|daily cap|low_balance" | tail -2
after=$("$FLOP_DIR/balcached.sh" "$KS" 2>/dev/null | tail -1)
case "$after" in ''|*[!0-9.]*) after="?";; esac
say "step: balance $before -> $after FLOP"
exit 0
