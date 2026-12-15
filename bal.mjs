// bal.mjs — print the wallet's free balance in FLOP, one line, nothing else.
// The shell scripts use this so they never have to parse a status table.
//
//   node bal.mjs [keystore]
import { ApiPromise, WsProvider } from '@polkadot/api'
import { readFileSync } from 'node:fs'

const keystore = process.argv[2] || 'my-wallet.json'
const { address } = JSON.parse(readFileSync(keystore, 'utf8'))
const rpc = process.env.FLOP_RPC || 'wss://testnet.flop.network'
const api = await ApiPromise.create({ provider: new WsProvider(rpc), noInitWarn: true })
const a = await api.query.system.account(address)
console.log((Number(a.data.free.toString()) / 1e18).toFixed(4))
await api.disconnect()
