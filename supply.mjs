// flop_farmOS — autonomous FLOP Testnet wallet automation
// Author & maintainer: @frianowzki
// supply.mjs — total vouchers in existence, which is the denominator of the campaign's payout.
//
//   node supply.mjs            "90131129.89564836 1397388"
//   node supply.mjs --json     {"supply":…,"accounts":…,"asset":"0x…"}
//
// The voucher asset's issuance is the network-wide points total: every mint adds to it, every burn
// removes, so it needs no indexer and no snapshot of our own.
import { readFileSync } from 'node:fs'
import { connect } from './common.mjs'

const CFG = process.env.FLOP_CONFIG || 'config.json'
const FALLBACK = '0x9eeb574d95c5fec6786b691f65a4b78ca519c5241883113a15418f44f7f076ee'
const rpc = process.env.FLOP_RPC || 'wss://testnet.flop.network'

let asset = process.env.FLOP_VOUCHER_ASSET || ''
if (!asset) {
  try {
    asset = JSON.parse(readFileSync(CFG, 'utf8')).voucherAsset || FALLBACK
  } catch { asset = FALLBACK }
}

let code = 0
const api = await connect(rpc, 25000)
try {
  const entry = await api.query.assets.asset(asset)
  const j = entry.isNone ? null : entry.toJSON()
  if (!j) {
    console.error('supply: the voucher asset is not on chain')
    code = 1
  } else {
    const supply = Number(j.supply.toString()) / 1e18
    if (process.argv.includes('--json')) {
      console.log(JSON.stringify({ asset, supply, accounts: j.accounts ?? null }))
    } else {
      console.log(`${supply.toFixed(8)} ${j.accounts ?? 0}`)
    }
  }
} finally {
  await api.disconnect()
}
process.exit(code)
