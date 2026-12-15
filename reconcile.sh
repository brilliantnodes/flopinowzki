#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# reconcile.sh — credit miners whose settlement only landed after the round was written off.
#
# push.sh journals every round it could not confirm (journal.mjs). This asks the chain whether the
# voucher total has moved since then. Because only one session runs at a time, a higher total means
# the oldest pending round settled, so that miner earns its place in the ledger and the entry is
# dropped. If the total has not moved, the entry waits for the next run - up to six hours.
#
#   ./reconcile.sh
FLOP_DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
FLOP_STATE=${FLOP_STATE:-$FLOP_DIR}
# exported so every child (journal, pick, bal, vouchers) agrees on one state directory
export FLOP_STATE
export FLOP_DIR
CFG=${FLOP_CONFIG:-config.json}
set -uo pipefail
cd "$FLOP_DIR" || exit 1

now=$(node "$FLOP_DIR/vouchers.mjs" --config "$CFG" --total 2>/dev/null | tail -1)
case "$now" in ''|*[!0-9.]*) echo "reconcile: voucher total unavailable"; exit 0;; esac

# one mint is one settlement, so one increase must not credit every pending round. `remaining`
# starts at the observed total and drops to each credited entry's starting point, which stops the
# loop as soon as the increase has been consumed.
credited=0
remaining=$now
while :; do
  line=$(node "$FLOP_DIR/journal.mjs" list 2>/dev/null | head -1)
  [ -n "$line" ] || break
  miner=${line%%|*}; rest=${line#*|}; ep=${rest%%|*}; rest=${rest#*|}; before=${rest%%|*}

  case "$before" in ''|*[!0-9.]*) before=0;; esac
  if ! awk "BEGIN{exit !($remaining > $before)}"; then break; fi

  node "$FLOP_DIR/pick.mjs" --ok "$miner" >/dev/null 2>&1
  node "$FLOP_DIR/journal.mjs" drop 0 >/dev/null 2>&1
  echo "reconcile: $ep settled late - credited ($before -> $remaining)"
  credited=$((credited + 1))
  remaining=$before
done

[ "$credited" = "0" ] && echo "reconcile: nothing to credit (voucher $now)"
exit 0
