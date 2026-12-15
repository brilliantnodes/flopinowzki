#!/usr/bin/env bash
# dailyclaim.sh — take the whole faucet allowance in one burst instead of dribbling.
#
# The faucet pays a refill of 10 FLOP per claim, and the refill is 2x what you spent since the
# last grant, capped at 1000 FLOP per rolling 24 hours. So "1000 in one go" is not one claim:
# it is ~100 claims back to back once the day's spend has been made. This loop does that in a
# single window and stops the moment the faucet says the cap is reached.
#
#   ./dailyclaim.sh            burst until capped or refused
#   ./dailyclaim.sh --quiet    same, print only the summary line
# paths: everything lives next to this script unless FLOP_DIR / FLOP_STATE say otherwise
FLOP_DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
FLOP_STATE=${FLOP_STATE:-$FLOP_DIR}
set -uo pipefail
cd $FLOP_DIR || exit 1

QUIET=0; [ "${1:-}" = "--quiet" ] && QUIET=1
LOG=$FLOP_STATE/logs/daily-claim.log
GAP=35            # the faucet's own retry-after; faster provokes Cloudflare 1015
MAX_TRIES=150     # 150 x 10 FLOP is well past the 1000/24h cap; the cap stops us first
BEFORE=$(node bal.mjs $FLOP_STATE/wallet.json 2>/dev/null | tail -1)

granted=0; tries=0; stop=""
for i in $(seq 1 "$MAX_TRIES"); do
  tries=$i
  out=$(node claim.mjs --config config.win2.json --once 2>&1 | tail -1)
  case "$out" in
    *finalized*|*granted*)
      granted=$((granted + 1))
      ;;
    *"daily cap"*|*"cap"*)
      stop="cap reached"; break;;
    *low_balance*|*faucet_busy*)
      # a busy queue is transient; a low faucet is not. Give busy a few chances, then stop.
      if [ "$i" -ge 6 ] && [ "$((i % 6))" = "0" ]; then stop="$out"; break; fi
      ;;
    *1015*|*"rate limited"*)
      stop="edge rate limit"; break;;
  esac
  sleep "$GAP"
done

AFTER=$(node bal.mjs $FLOP_STATE/wallet.json 2>/dev/null | tail -1)
LINE="daily claim: $tries attempt(s), $granted grant(s), balance $BEFORE -> $AFTER FLOP${stop:+ — $stop}"
echo "$LINE" >> "$LOG"
[ "$QUIET" = "1" ] && echo "$LINE" || echo "$LINE"
exit 0
