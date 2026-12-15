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
const api = await connect(rpc, 20000)
try {
  const a = await api.query.system.account(address)
  console.log((Number(a.data.free.toString()) / 1e18).toFixed(4))
} finally {
  try { await api.disconnect() } catch {}
}
