#!/usr/bin/env bash
# flop_farmOS — autonomous FLOP Testnet wallet automation
# Author & maintainer: @frianowzki
# bot.sh — send one line to the owner's bot, or do nothing if it is not configured.
#
# Every script calls this instead of writing to a chat: the farm keeps running on a machine where
# the bot was never set up, and the operator decides what gets pushed.
#
#   ./bot.sh "settled escrow 40"
#   ./bot.sh --html "<b>grant</b> +150 FLOP"
FLOP_DIR=${FLOP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
FLOP_STATE=${FLOP_STATE:-$FLOP_DIR}
set -uo pipefail
# both files live under the state dir, so nothing here names one machine's layout
[ -f "${FLOP_BOT_TOKEN_FILE:-$FLOP_STATE/tg/token}" ] || exit 0
[ -f "${FLOP_BOT_CHAT_FILE:-$FLOP_STATE/tg/chat}" ] || exit 0
timeout 20 node "$FLOP_DIR/notify.mjs" "$@" >/dev/null 2>&1 || true
exit 0
