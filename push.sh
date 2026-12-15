#!/usr/bin/env bash
# push.sh — settlement rounds against miners that are actually finishing.
#
# Two rules learned the hard way, both from the network's own behaviour:
#   * never two sessions at once from one wallet — the account nonce collides (1010/1014),
#     which is why spend.mjs locks per wallet. Throughput comes from escrow size and from
#     picking miners that settle inside the window, not from stacking processes.
#   * a miner that opens a channel and never settles burns the open fee and locks the escrow
#     until the deadline. Retrying it immediately burns another fee, so it is parked 30 minutes.
#
# duration must stay well above the time a miner needs to finish: a 300 s deadline aborted
# every session before settlement, which looks identical to a lazy miner but is our own clock.
#
#   ./push.sh <rounds> <escrow>
set -uo pipefail
cd /tmp/v4 || exit 1

ROUNDS=${1:-3}
ESCROW=${2:-4}
KS=$FLOP_STATE/wallet.json
CFG=/tmp/v4/config.win2.json
PASS=$(cat $FLOP_STATE/.keypass)
COOLDOWN=$FLOP_STATE/miner-cooldown.json

balance() {
  local v
  for _ in 1 2 3 4; do
    v=$("$FLOP_DIR/balcached.sh" "$KS" 2>/dev/null | tail -1)
    case "$v" in ''|*[!0-9.]*) sleep 2;; *) echo "$v"; return 0;; esac
  done
  return 1
}

# refresh the ready list if it is older than 10 minutes
if [ ! -f ready-miners.json ] || [ "$(find ready-miners.json -mmin +10 2>/dev/null)" ]; then
  echo "refreshing the ready-miner list"
  node scan.mjs --config config.win2.json >/dev/null 2>&1 || echo "  scan failed, using the old list"
fi

for i in $(seq 1 "$ROUNDS"); do
  bal=$(balance)
  case "$bal" in ''|*[!0-9.]*) echo "cannot read balance after retries, stopping"; break;; esac
  if awk "BEGIN{exit !($bal < $((ESCROW + 2)))}"; then echo "balance $bal too low for escrow $ESCROW, stopping"; break; fi

  pick=$(node $FLOP_STATE/pick.mjs 2>&1)
  case "$pick" in
    *"|"*) : ;;
    *) echo "$pick"; break;;
  esac
  miner=${pick%%|*}; rest=${pick#*|}; ep=${rest%%|*}; rest=${rest#*|}; model=${rest%%|*}; floor=${rest##*|}

  echo "round $i/$ROUNDS — $ep (floor $floor) — balance $bal FLOP — escrow $ESCROW"
  v0=$(node "/tmp/v4/vouchers.mjs" --config "$CFG" --total 2>/dev/null | tail -1)
  out=$(FLOP_KEY_PASSWORD="$PASS" timeout 640 node session.mjs --keystore "$KS" \
        --miner "$miner" --endpoint "$ep" --model "$model" \
        --escrow "$ESCROW" --max-tokens 512 --timeout 600 --duration 900 --fee-ceiling 120 2>&1 \
        | grep -oE '\{"ok":[^\n]{0,160}' | tail -1)

  case "$out" in
    *'"ok":true'*)
      echo "  settled"
      node $FLOP_STATE/pick.mjs --ok "$miner" >/dev/null 2>&1
      ;;
    *TIMEOUT*|*"outcome unknown"*|*DirectSessionError*)
      echo "  no settlement — parking this miner for 30 min"
      node $FLOP_STATE/pick.mjs --failed "$miner" >/dev/null 2>&1
      ;;
    *)
      echo "  failed: ${out:0:120}"
      node $FLOP_STATE/pick.mjs --failed "$miner" >/dev/null 2>&1
      ;;
  esac
done

echo "done — balance now $(balance) FLOP"
[ -f "$COOLDOWN" ] && echo "cooling down: $(python3 -c "import json;print(len(json.load(open('$COOLDOWN'))))" 2>/dev/null) miner(s)"
