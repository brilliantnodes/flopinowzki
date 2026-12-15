// flop_farmOS — autonomous FLOP Testnet wallet automation
// Author & maintainer: @frianowzki
// transfer.mjs — move FLOP between your own wallets, one line of output.
//
// A fresh wallet gets a 1 FLOP starter from the faucet and nothing else: that is less than the fee
// buffer a session needs, so a new box cannot spend its way to a refill on its own. Seeding it from
// a wallet that already has balance is the way past that first step.
//
//   node transfer.mjs --keystore wallet.json --to <address> --amount 25 [--dry-run]
//
// The password comes from FLOP_KEY_PASSWORD or the keystore's passfile, never from an argument.
import { Keyring } from '@polkadot/keyring'
import { cryptoWaitReady } from '@polkadot/util-crypto'
import { readFileSync } from 'node:fs'
import { connect } from './common.mjs'

const flag = (name, fallback = '') => {
  const i = process.argv.indexOf(`--${name}`)
  return i > -1 && process.argv[i + 1] ? process.argv[i + 1] : fallback
}

const DRY = process.argv.includes('--dry-run')
const keystorePath = flag('keystore', 'wallets/my-wallet.json')
const to = flag('to')
const amount = Number(flag('amount', '0'))
const rpc = process.env.FLOP_RPC || 'wss://testnet.flop.network'
if (!to || !(amount > 0)) {
  console.error('usage: node transfer.mjs --keystore K --to ADDRESS --amount FLOP [--dry-run]')
  process.exit(2)
}

const json = JSON.parse(readFileSync(keystorePath, 'utf8'))
const pass = process.env.FLOP_KEY_PASSWORD
  || (process.env.FLOP_PASSFILE ? readFileSync(process.env.FLOP_PASSFILE, 'utf8').trim() : '')
  || ''

await cryptoWaitReady()
const pair = new Keyring({ type: 'ed25519', ss58Format: 42 }).addFromJson(json)
try { pair.decodePkcs8(pass) } catch { console.error('transfer: cannot unlock the keystore'); process.exit(1) }

const api = await connect(rpc, 30000)
try {
  const account = await api.query.system.account(pair.address)
  const free = Number(account.data.free.toString()) / 1e18
  const value = BigInt(Math.round(amount * 1e6)) * BigInt(1e12)   // 18 decimals, built from a decimal string
  const plan = `from ${pair.address} to ${to} amount ${amount} FLOP (free now ${free.toFixed(4)})`
  if (DRY) { console.log(`dry-run: ${plan}`); process.exit(0) }
  if (amount + 0.5 > free) { console.error(`transfer: ${plan} — not enough balance for the fee buffer`); process.exit(1) }

  const tx = api.tx.balances.transferKeepAlive(to, value)
  const hash = await new Promise((resolve, reject) => {
    tx.signAndSend(pair, ({ status, dispatchError, txHash }) => {
      if (dispatchError) {
        reject(new Error(dispatchError.toString()))
        return
      }
      if (status.isFinalized) resolve(txHash.toHex())
    }).catch(reject)
  })
  console.log(`finalized tx=${hash}`)
} finally {
  await api.disconnect()
}
