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
// Reclaim escrow from channels the CLI cannot finalize.
//
// `flop channel finalize` only covers a force-settled channel. An escrow also comes
// back from a channel that was opened and never used: `computeChannel.timeout` once
// it is past its maxDuration, and `computeChannel.expireForceOpen` once a pending
// force-open is past its ack deadline. Both are permissionless for the agent.
//
//   node reclaim_extra.mjs --channel 0x...        (auto-picks the right call)
//   node reclaim_extra.mjs --all                  (every open channel of this wallet)
//   node reclaim_extra.mjs --channel 0x... --dry-run
import { readFileSync } from 'node:fs'
import { Keyring } from '@polkadot/keyring'
import { cryptoWaitReady } from '@polkadot/util-crypto'
// The bare tx.signAndSend(pair) form is rejected by this runtime as a bad signature; the SDK's own
// signer is what the chain accepts. Both come from the package root: importing the internal
// dist/transaction-signer.js worked until the package reorganised its build.
import { connectFlopApi, getFlopNetworkProfile, signAndSend as sdkSignAndSend } from '@flop-labs/sdk'

process.env.FLOP_RPC_TIMEOUT_MS = process.env.FLOP_RPC_TIMEOUT_MS || '60000'
const args = process.argv.slice(2)
const flag = (n, d) => { const i = args.indexOf('--' + n); return i >= 0 ? args[i + 1] : d }
const CHANNEL = flag('channel')
const ALL = args.includes('--all')
const DRY = args.includes('--dry-run')
const FORCE = args.includes('--force')
const BASE_OPEN_FLOP = 0.0121   // measured at 1x; fee = base x nextFeeMultiplier
// the agent address is derived from the keystore that is passed in: no wallet identity
// is baked into this file, so the same script runs for any wallet
let _agent = null
function agent() {
  if (_agent) return _agent
  const kr = new Keyring({ type: 'ed25519', ss58Format: 42 })
  const acc = kr.addFromJson(JSON.parse(readFileSync(KEYSTORE, 'utf8')))
  acc.decodePkcs8(process.env.FLOP_KEY_PASSWORD)
  _agent = acc.address
  return _agent
}
const KEYSTORE = flag('keystore', 'my-wallet.json')
const EXPLORER = 'https://testnet.flopscan.io/api/compute-channels'

const out = (o) => console.log(JSON.stringify(o))
const stateOf = (j) => {
  if (!j) return 'none'
  const s = j.state
  if (typeof s === 'string') return s
  if (s && typeof s === 'object') return Object.keys(s)[0]
  return 'unknown'
}

async function openChannels() {
  // the explorer answers 503 on roughly a third of reads; retry before giving up
  const u = `${EXPLORER}?agent=${agent()}&status=open&limit=60`
  let last
  for (let i = 0; i < 5; i++) {
    try {
      const r = await fetch(u, { headers: { 'user-agent': 'flop-reclaim2' }, signal: AbortSignal.timeout(20000) })
      if (!r.ok) throw new Error(`explorer ${r.status}`)
      return (await r.json()).data || []
    } catch (e) { last = e; await new Promise((res) => setTimeout(res, 2000 * (i + 1))) }
  }
  throw new Error(`explorer unavailable: ${last?.message || last}`)
}

async function main() {
  await cryptoWaitReady()
  const profile = getFlopNetworkProfile('testnet')
  // --rpc was being ignored: reclaim always went to the SDK default even when the config
  // named another endpoint
  const rpcUrl = flag('rpc') || profile.rpc
  const api = await connectFlopApi(rpcUrl, undefined, { expectedGenesisHash: profile.expectedGenesisHash })
  const keyring = new Keyring({ type: 'ed25519', ss58Format: 42 })
  const account = keyring.addFromJson(JSON.parse(readFileSync(KEYSTORE, 'utf8')))
  account.decodePkcs8(process.env.FLOP_KEY_PASSWORD)

  let mult = 0
  try { mult = Number((await api.query.transactionPayment.nextFeeMultiplier()).toString()) / 1e18 } catch {}
  if (!mult) { try { const q = await api.query.transactionPayment.nextFeeMultiplier(); mult = Number(q.toString()) / 1e18 } catch {} }
  const feeEst = BASE_OPEN_FLOP * (mult || 1)

  const ids = CHANNEL ? [CHANNEL] : (ALL ? (await openChannels()).map(c => c.channelId) : [])
  if (!ids.length) { out({ ok: false, code: 'ARGS', message: 'need --channel or --all' }); process.exit(2) }

  for (const id of ids) {
    const raw = await api.query.computeChannel.channels(id)
    if (!raw || raw.isNone) { out({ ok: false, channel: id, code: 'NOT_FOUND' }); continue }
    const j = raw.toJSON()
    const state = stateOf(j)
    // chain states are Open | PendingAck | Settling | Closed. A settling channel is finalised once
    // its challenge window has passed; the old mapping looked for a state that does not exist.
    const call = state === 'pendingAck' ? 'expireForceOpen'
      : state === 'settling' ? 'finalize'
      : 'timeout'
    if (!['open', 'pendingAck', 'settling'].includes(state)) {
      out({ ok: false, channel: id, state, code: 'NOT_TIMEOUTABLE' }); continue
    }
    const head = (await api.rpc.chain.getHeader()).number.toNumber()
    const openedAt = Number(j.openedAt ?? j.opened_at ?? 0)
    // the channel keeps its deadline inside sla:{"maxDuration":…}; reading the top level only
    // meant blocksLeft was always negative and every run queued a transaction the chain rejected
    const maxDuration = Number(j.sla?.maxDuration ?? j.maxDuration ?? j.max_duration ?? 0)
    const blocksLeft = openedAt ? openedAt + maxDuration - head : null
    const escrowFlop = Number(BigInt(j.escrow) / 10n ** 12n) / 1e6
    // a deadline that has not passed cannot be timed out; checking this first keeps the output
    // honest (NOT_DUE instead of a fee verdict about a channel nobody may touch yet)
    if (blocksLeft === null && !FORCE) {
      out({ ok: false, channel: id, state, call, escrowFlop: Number(BigInt(j.escrow) / 10n ** 12n) / 1e6,
            code: 'NO_DEADLINE', message: 'deadline fields missing — refusing to send blind' })
      continue
    }
    if (!FORCE && blocksLeft !== null && blocksLeft >= 0) {
      out({ ok: false, channel: id, state, call, escrowFlop, code: 'NOT_DUE',
            blocksLeft, message: `waiting ${blocksLeft} block(s) for the deadline` })
      continue
    }
    if (!FORCE && escrowFlop < feeEst * 1.5) {   // net-positive with a 50% margin
      out({ ok: false, channel: id, state, call, code: 'SKIP_NOT_WORTH_FEE',
            escrowFlop, feeEstFlop: Number(feeEst.toFixed(4)), multiplier: Number(mult.toFixed(1)) })
      continue
    }
    if (DRY) { out({ ok: true, dryRun: true, channel: id, state, call, escrowFlop,
                     feeEstFlop: Number(feeEst.toFixed(4)), multiplier: Number(mult.toFixed(1)),
                     openedAt, maxDuration, head, blocksLeft }); continue }

    let res
    let retried = false
    for (let attempt = 1; attempt <= 2; attempt++) {
      const tx = api.tx.computeChannel[call](id)
      res = await new Promise((resolve) => {
      const timer = setTimeout(() => resolve({ code: 'WAIT_TIMEOUT' }), 90000)
      sdkSignAndSend(tx, account, ({ status, dispatchError, txHash }) => {
        if (dispatchError) {
          let msg = dispatchError.toString()
          if (dispatchError.isModule) {
            const d = api.registry.findMetaError(dispatchError.asModule)
            msg = `${d.section}.${d.name}`
          }
          clearTimeout(timer)
          resolve({ code: msg.includes('SessionNotExpired') ? 'NOT_EXPIRED' : 'DISPATCH_ERROR', message: msg, txHash: txHash.toHex() })
        } else if (status.isInBlock || status.isFinalized) {
          clearTimeout(timer)
          resolve({ ok: true, txHash: txHash.toHex(), block: status.isInBlock ? status.asInBlock.toHex() : status.asFinalized.toHex() })
        }
        }).catch((err) => { clearTimeout(timer); resolve({ code: 'TX_FAILED', message: String(err?.message || err).slice(0, 200) }) })
      })
      // "Transaction is outdated" is a stale nonce: usually another process signed with the
      // same account a moment ago. Refetch and try once more before giving up.
      if (res.ok || !/outdated|Stale|Priority is too low/i.test(String(res.message || ''))) break
      if (attempt === 2) break
      retried = true
      await new Promise((r) => setTimeout(r, 4000))
    }
    out({ channel: id, state, call, escrowFlop, retried, ...res })
  }
  try { await api.disconnect() } catch {}
}

await main()