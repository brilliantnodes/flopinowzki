// pick.mjs — choose the next miner to try: cheapest floor first, skipping anyone in cooldown.
//
// A miner that opens a channel but never settles burns the open fee and locks the escrow until
// the deadline. Retrying it immediately just burns another fee, so a failure parks it for 30
// minutes. State lives in miner-cooldown.json next to this script (override with FLOP_STATE).
//
//   node pick.mjs                 -> miner|endpoint|model|floor   (exit 1 when none available)
//   node pick.mjs --failed <addr> -> park <addr> for 30 minutes
//   node pick.mjs --ok <addr>     -> clear <addr> from the cooldown
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const STATE = process.env.FLOP_STATE || HERE
const FILE = join(STATE, 'miner-cooldown.json')
const READY = join(HERE, 'ready-miners.json')
const PARK_MS = 30 * 60 * 1000
const now = Date.now()

const load = () => (existsSync(FILE) ? JSON.parse(readFileSync(FILE, 'utf8')) : {})
const save = (o) => writeFileSync(FILE, JSON.stringify(o, null, 1))

const args = process.argv.slice(2)
if (args[0] === '--failed' && args[1]) {
  const o = load(); o[args[1]] = String(now + PARK_MS); save(o)
  console.log(`parked ${args[1].slice(0, 12)}... for 30 min`); process.exit(0)
}
if (args[0] === '--ok' && args[1]) {
  const o = load(); if (o[args[1]]) { delete o[args[1]]; save(o) }
  process.exit(0)
}

const cooldown = load()
for (const k of Object.keys(cooldown)) if (Number(cooldown[k]) < now) delete cooldown[k]
save(cooldown)

let ready = []
try {
  const snap = JSON.parse(readFileSync(READY, 'utf8'))
  ready = (snap.ready || []).filter((r) => r.ready !== false)
} catch { /* no scan yet */ }

if (!ready.length) { console.error('no ready miners - run scan.mjs first'); process.exit(1) }

const open = ready.filter((r) => !cooldown[r.miner]).sort((a, b) => (a.floor ?? 9) - (b.floor ?? 9))
if (!open.length) { console.error('every ready miner is in cooldown'); process.exit(1) }

const best = open[0]
console.log([best.miner, best.endpoint, best.model, best.floor ?? ''].join('|'))
