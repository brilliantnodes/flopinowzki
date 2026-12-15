#!/usr/bin/env node
/**
 * flop_farmOS — autonomous FLOP Testnet wallet automation
 * Author & maintainer: @frianowzki
 *
 * CREDIT NOTICE (do not remove):
 * This file is part of flop_farmOS by @frianowzki.
 * Copying, modifying or redistributing is allowed only with this header intact
 * and clear attribution to @frianowzki. Removing this notice is not permitted.
 */
// status.mjs — live on-chain snapshot per wallet: free balance, vouchers, channels, last actions.
//   node status.mjs --config config.json
//   node status.mjs --config config.json --json
import { readFileSync } from 'node:fs'
import { Keyring } from '@polkadot/keyring'
import { cryptoWaitReady } from '@polkadot/util-crypto'
import { loadConfig, connect, password, readState, stamp } from './common.mjs'

const args = process.argv.slice(2)
const flag = (n, d) => { const i = args.indexOf('--' + n); return i >= 0 ? args[i + 1] : d }
const AS_JSON = args.includes('--json')
const cfg = loadConfig(flag('config', 'config.json'))
const RPC = cfg.rpc || 'wss://testnet.flop.network'
// The Agent voucher asset, confirmed on chain with assets.asset(). A second id used to sit here
// and queried a non-existent asset: a real one is listed only after it has been checked, and
// vouchers.mjs remains the authority because it reads the mint history from the indexer.
const VOUCHER_IDS = cfg.voucherAsset
  ? [cfg.voucherAsset]
  : ['0x9eeb574d95c5fec6786b691f65a4b78ca519c5241883113a15418f44f7f076ee']
const GENESIS = cfg.genesis || '0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800'

await cryptoWaitReady()
// the keystore JSON carries the address in plaintext; decrypting it just to read that field
// forced a password file on anyone who only wanted a balance table
for (const w of cfg.wallets) {
  const j = JSON.parse(readFileSync(w.keystore, 'utf8'))
  if (!j.address) {
    const kr = new Keyring({ type: 'ed25519', ss58Format: 42 })
    const pair = kr.addFromJson(j)
    pair.decodePkcs8(password(w))
    w.address = pair.address
  } else {
    w.address = j.address
  }
}

// read-only: HTTP answers in seconds where the socket stalls
const api = await connect(RPC, 30000, { http: true })
const head = await api.rpc.chain.getHeader()
const genesisOk = (await api.rpc.chain.getBlockHash(0)).toHex() === GENESIS

const rows = []
for (const w of cfg.wallets) {
  const acct = await api.query.system.account(w.address)
  const free = Number(acct.data.free.toString()) / 1e18
  let vouchers = 0
  for (const id of VOUCHER_IDS) {
    try {
      const a = await api.query.assets.account(id, w.address)
      if (a && !a.isNone) vouchers += Number(a.unwrap().balance.toString()) / 1e18
    } catch { /* asset id does not exist on this build */ }
  }
  // if the configured ids missed, ask the indexer for the real instrument list
  if (!vouchers) {
    try {
      const r = await fetch(`https://testnet.flopscan.io/api/accounts/${w.address}/vouchers`,
        { signal: AbortSignal.timeout(15000) })
      const d = await r.json()
      vouchers = (d.streams || []).reduce((sum, st) => sum + Number(st.totalUnits || 0) / 1e18, 0)
    } catch { /* indexer down: keep 0 */ }
  }
  const spend = readState(w, 'spend')
  const claim = readState(w, 'claim')
  rows.push({
    wallet: w.name,
    address: w.address,
    freeFlop: Number(free.toFixed(3)),
    vouchers: Number(vouchers.toFixed(3)),
    sessions: spend.sessions || 0,
    settled: spend.settled || 0,
    lastClaim: Number.isFinite(Number(claim.lastClaim)) && Number(claim.lastClaim) > 0
      ? new Date(Number(claim.lastClaim)).toISOString().slice(0, 19) : '-',
    proxy: w.proxy ? 'yes' : '-',
  })
}

if (AS_JSON) {
  console.log(JSON.stringify({ head: head.number.toNumber(), genesisOk, rows }, null, 2))
} else {
  console.log(`${stamp()}  block ${head.number.toNumber()}  genesis ${genesisOk ? 'testnet ok' : 'WRONG NETWORK'}`)
  console.log(['wallet', 'free FLOP', 'voucher', 'local settle/all', 'last claim'].map((s, i) => s.padEnd([10, 11, 9, 12, 20][i])).join(''))
  for (const r of rows) {
    console.log([r.wallet, r.freeFlop, r.vouchers, `${r.settled}/${r.sessions}`, r.lastClaim]
      .map((s, i) => String(s).padEnd([10, 11, 9, 12, 20][i])).join(''))
  }
  const tf = rows.reduce((s, r) => s + r.freeFlop, 0)
  const tv = rows.reduce((s, r) => s + r.vouchers, 0)
  console.log(`total: ${tf.toFixed(2)} FLOP free · ${tv.toFixed(2)} voucher`)
}

await api.disconnect()
