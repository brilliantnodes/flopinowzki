// flop_farmOS — autonomous FLOP Testnet wallet automation
// Author & maintainer: @frianowzki
// bal.mjs — print the wallet's free balance in FLOP, one line, nothing else.
// The shell scripts use this so they never have to parse a status table.
//
//   node bal.mjs [keystore]
import { readFileSync } from 'node:fs'
import { connect } from './common.mjs'

const keystore = process.argv[2] || 'my-wallet.json'
const { address } = JSON.parse(readFileSync(keystore, 'utf8'))
const rpc = process.env.FLOP_RPC || 'wss://testnet.flop.network'

// connect() carries a timeout: a bare WsProvider left every caller hanging when the RPC went
// quiet, which turned one dead endpoint into five stopped shell scripts
// one dropped socket used to end a whole harvest run with an empty balance string, which the
// shell then read as "cannot read balance"; retry before giving up
let lastErr
let value = null
for (let attempt = 1; attempt <= 3 && value === null; attempt++) {
  let api
  try {
    api = await connect(rpc, 20000)
    const a = await api.query.system.account(address)
    value = (Number(a.data.free.toString()) / 1e18).toFixed(4)
  } catch (e) {
    lastErr = e
  } finally {
    // disconnect must run before anything exits: process.exit() inside try skipped it
    try { if (api) await api.disconnect() } catch {}
  }
  if (value === null) await new Promise((r) => setTimeout(r, 1500 * attempt))
}
if (value !== null) { console.log(value); process.exit(0) }
console.error(`balance unavailable: ${lastErr && lastErr.message}`)
process.exit(1)
