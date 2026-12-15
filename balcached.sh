#!/usr/bin/env bash
# balcached.sh — balance with a short cache and retries.
#
# Every caller used to open its own websocket and query the same number seconds apart. Under a
# flaky testnet RPC that turned into "cannot read balance" in the middle of a run and stopped the
# whole ladder. Caching for 15 s and retrying five times keeps the number available without
# hammering the endpoint.
#
#   ./balcached.sh [keystore]
set -uo pipefail
FLOP_DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
FLOP_STATE=${FLOP_STATE:-$FLOP_DIR}
KS=${1:-${FLOP_KEYSTORE:-wallets/my-wallet.json}}
CACHE=$FLOP_STATE/.bal.cache
TTL=15

if [ -f "$CACHE" ]; then
  age=$(( $(date +%s) - $(stat -c %Y "$CACHE" 2>/dev/null || echo 0) ))
  if [ "$age" -lt "$TTL" ]; then
    v=$(cat "$CACHE" 2>/dev/null)
    case "$v" in ''|*[!0-9.]*) : ;; *) echo "$v"; exit 0;; esac
  fi
fi

for attempt in 1 2 3 4 5; do
  v=$(timeout 40 node "$FLOP_DIR/bal.mjs" "$KS" 2>/dev/null | tail -1)
  case "$v" in
    ''|*[!0-9.]*) sleep $(( attempt * 2 ));;
    *) printf '%s' "$v" > "$CACHE"; echo "$v"; exit 0;;
  esac
done

# last resort: an older cached value is better than an empty string that stops a run
v=$(cat "$CACHE" 2>/dev/null)
case "$v" in ''|*[!0-9.]*) exit 1;; *) echo "$v"; exit 0;; esac
