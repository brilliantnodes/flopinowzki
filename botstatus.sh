#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# botstatus.sh — the card the bot shows by default: balance, vouchers, today's budget,
# channels, faucet, last claim. It goes out with the inline keyboard, so the card itself is the
# dashboard: every line is a live read, and every button re-reads the chain.
#
#   ./botstatus.sh            send the card
#   ./botstatus.sh --dry-run  print it instead (no bot needed)
FLOP_DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
FLOP_STATE=${FLOP_STATE:-$FLOP_DIR}
export FLOP_STATE
CFG=${FLOP_CONFIG:-config.json}
KS=${FLOP_KEYSTORE:-}
set -uo pipefail
cd "$FLOP_DIR" || exit 1

# fall back to the keystore named in the config, so the card works with nothing exported
if [ -z "$KS" ] || [ ! -f "$KS" ]; then
  KS=$(python3 -c "
import json
try: print(json.load(open('$CFG'))['wallets'][0]['keystore'])
except Exception: print('wallets/my-wallet.json')" 2>/dev/null || echo 'wallets/my-wallet.json')
fi

bal=$("$FLOP_DIR/balcached.sh" --fresh "$KS" 2>/dev/null | tail -1)
vou=$(node "$FLOP_DIR/vouchers.mjs" --config "$CFG" --total 2>/dev/null | tail -1)
case "$bal" in ''|*[!0-9.]*) bal="?";; esac
case "$vou" in ''|*[!0-9.]*) vou="?";; esac

LOG=$FLOP_STATE/logs/win2-claim.log
TODAY=$(date -u +%Y-%m-%d)
grants=0
[ -f "$LOG" ] && grants=$(grep -c "^$TODAY .*finalized" "$LOG" 2>/dev/null || echo 0)
case "$grants" in ''|*[!0-9]*) grants=0;; esac

spent=$(node -e '
const fs=require("fs"),f=process.argv[1]
try{const b=JSON.parse(fs.readFileSync(f,"utf8"));console.log(b.spent||0)}catch{console.log(0)}
' "$FLOP_STATE/daily-budget.json" 2>/dev/null || echo 0)

pending=$(node "$FLOP_DIR/journal.mjs" list 2>/dev/null | wc -l | tr -d ' ')
cool=$(python3 -c "import json;print(len(json.load(open('$FLOP_STATE/miner-cooldown.json'))))" 2>/dev/null || echo 0)

# the log writes UTC; the operator reads WIB
last="—"
if [ -f "$LOG" ]; then
  raw=$(tail -1 "$LOG" | cut -c1-19)
  [ -n "$raw" ] && last=$(TZ=Asia/Jakarta date -d "$raw UTC" '+%d %b %H:%M WIB' 2>/dev/null || echo "$raw")
fi

faucet=$(curl -s --max-time 10 https://faucet.flop.network/limits 2>/dev/null | python3 -c "
import sys,json
try:
  d=json.load(sys.stdin); f=d['faucet']; q=(f.get('agent') or {}).get('queue') or {}
  print(f\"{f.get('status')} · {q.get('waiting','?')} waiting\")
except Exception: print('unreadable')" 2>/dev/null || echo "unreadable")

card=$(printf '<b>${FLOP_LABEL:-FLOP farm}</b>\n\n💰 Balance   : <b>%s</b> FLOP\n🎟 Vouchers  : <b>%s</b>\n📊 Today     : %s/500 FLOP spent · %s grants (max 3/24h)\n⏳ Orders    : %s pending · %s miners cooling\n🚰 Faucet    : %s\n🕒 Last claim: %s' \
  "$bal" "$vou" "$spent" "$grants" "$pending" "$cool" "$faucet" "$last")

if [ "${1:-}" = "--dry-run" ]; then
  printf '%s\n' "$card" | sed 's/<[^>]*>//g'
  exit 0
fi
"$FLOP_DIR/bot.sh" --html --buttons "$card"
