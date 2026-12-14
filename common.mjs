/**
 * flop_farmOS — autonomous FLOP Testnet wallet automation
 * Author & maintainer: @frianowzki
 *
 * CREDIT NOTICE (do not remove):
 * This file is part of flop_farmOS by @frianowzki.
 * Copying, modifying or redistributing is allowed only with this header intact
 * and clear attribution to @frianowzki. Removing this notice is not permitted.
 */
// Shared helpers for the FLOP farm scripts: config, per-wallet logs, proxy fetch, child runs.
import { readFileSync, existsSync, writeFileSync, appendFileSync, mkdirSync, statSync, renameSync, unlinkSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { spawn } from 'node:child_process'
import { fileURLToPath } from 'node:url'

// operator-friendly failure output: a raw stack trace tells a user nothing.
// set FLOP_DEBUG=1 to see the full trace when something unexpected happens.
function brief(e) {
  const msg = String((e && e.message) || e)
  if (/Unable to decode using the supplied passphrase/i.test(msg)) {
    return 'wrong keystore password — the password file does not match this keystore'
  }
  if (/ENOTFOUND|ECONNREFUSED|ETIMEDOUT|getaddrinfo/i.test(msg)) {
    return `network problem reaching the chain or a miner: ${msg}`
  }
  return 'error: ' + msg
}
process.on('uncaughtException', (e) => {
  if (process.env.FLOP_DEBUG) { console.error(e); process.exit(1) }
  console.error(brief(e)); process.exit(1)
})
process.on('unhandledRejection', (e) => {
  if (process.env.FLOP_DEBUG) { console.error(e); process.exit(1) }
  console.error(brief(e)); process.exit(1)
})

export const HERE = dirname(fileURLToPath(import.meta.url))

// a dead RPC must fail loudly in seconds, not hang forever with no output
export async function connect(rpc, ms = 30000) {
  const { ApiPromise, WsProvider } = await import('@polkadot/api')
  const provider = new WsProvider(rpc)
  let timer
  const timeout = new Promise((_, rej) => {
    timer = setTimeout(() => rej(new Error(`cannot reach ${rpc} after ${Math.round(ms / 1000)}s — check "rpc" in config.json`)), ms)
  })
  try {
    return await Promise.race([ApiPromise.create({ provider, noInitWarn: true }), timeout])
  } finally {
    clearTimeout(timer)
  }
}

export function loadConfig(path) {
  const abs = resolve(path)
  if (!existsSync(abs)) {
    fail(`config not found: ${abs}`)
    fail('  copy config.example.json to config.json, then edit rpc / wallets')
    process.exit(1)
  }
  let cfg
  try {
    cfg = JSON.parse(readFileSync(abs, 'utf8'))
  } catch (e) {
    fail(`config is not valid JSON: ${abs}`)
    fail('  ' + e.message)
    fail('  tip: a trailing comma or a smart quote breaks it; validate with: node -e "JSON.parse(require(\'fs\').readFileSync(\'config.json\'))"')
    process.exit(1)
  }
  const base = dirname(abs)
  cfg.wallets = (cfg.wallets || []).map((w) => ({
    ...w,
    keystore: resolve(base, w.keystore),
    passfile: resolve(base, w.passfile),
    dir: dirname(resolve(base, w.keystore)),
  }))
  // an empty string in config means "use the default", not "empty URL"
  for (const k of ['faucet', 'rpc', 'model', 'genesis', 'voucherAsset', 'prompt']) {
    if (typeof cfg[k] === 'string' && !cfg[k].trim()) delete cfg[k]
  }
  if (cfg.faucet && !/^https?:\/\//i.test(cfg.faucet)) cfg.faucet = 'https://' + cfg.faucet
  if (cfg.rpc && !/^wss?:\/\//i.test(cfg.rpc)) cfg.rpc = 'wss://' + cfg.rpc
  cfg.wallets = cfg.wallets.map((w) => ({ ...w, proxy: (w.proxy || '').trim() }))
  cfg.base = base
  return cfg
}

export function password(w) {
  if (!existsSync(w.passfile)) {
    fail(`password file missing for ${w.name}: ${w.passfile}`)
    fail('  create it with just the keystore password inside, one line')
    process.exit(1)
  }
  const pass = readFileSync(w.passfile, 'utf8').trim()
  if (!pass) {
    fail(`password file is empty for ${w.name}: ${w.passfile}`)
    process.exit(1)
  }
  return pass
}

// one-line error, no stack trace: stack traces only help the author, not the operator
function fail(msg) {
  console.error(msg)
}

export function stamp() {
  return new Date().toISOString().replace('T', ' ').slice(0, 19)
}

const MAX_LOG = 3 * 1024 * 1024

function rotate(file) {
  try {
    const { statSync, renameSync } = fsExtra()
    if (statSync(file).size > MAX_LOG) renameSync(file, file + '.1')
  } catch { /* no file yet, or a rotation failed: keep appending */ }
}

function fsExtra() { return { statSync, renameSync } }

export function log(w, tag, msg) {
  const line = `${stamp()} [${w.name}] ${msg}`
  console.log(line)
  try {
    const dir = join(w.dir, 'logs')
    mkdirSync(dir, { recursive: true })
    const file = join(dir, `${tag}.log`)
    rotate(file)
    appendFileSync(file, line + '\n')
  } catch { /* a log that cannot be written must not stop the work */ }
}

// one instance per wallet folder: a second farm started by hand must not fight the first
export function takeLock(w, name) {
  const file = join(w.dir, `.${name}.lock`)
  let pid = 0
  try { pid = Number(readFileSync(file, 'utf8').trim()) } catch {}
  if (!pid && existsSync(file)) { try { unlinkSync(file) } catch {} }   // empty/damaged lock: clear it
  if (pid) {
    try { process.kill(pid, 0); return false }            // a live owner holds it
    catch { try { unlinkSync(file) } catch {} }           // stale: the owner is gone, clear it
  }
  try {
    // 'wx' = create exclusively: two processes starting at the same instant cannot both win
    writeFileSync(file, String(process.pid), { flag: 'wx' })
    return true
  } catch { return false }
}

export function dropLock(w, name) {
  try { unlinkSync(join(w.dir, `.${name}.lock`)) } catch {}
}

// undici ships with Node 20+; a ProxyAgent lets one wallet sit on another connection.
let ProxyAgent = null
let proxyTried = false
async function ensureProxy() {
  if (proxyTried) return
  proxyTried = true
  try { ({ ProxyAgent } = await import('undici')) } catch { ProxyAgent = null }
}

export async function proxiedFetch(w, url, opts = {}) {
  const merged = { ...opts, signal: opts.signal || AbortSignal.timeout(opts.timeoutMs || 15000) }
  delete merged.timeoutMs
  if (w.proxy) {
    await ensureProxy()
    if (ProxyAgent) merged.dispatcher = new ProxyAgent(w.proxy)
  }
  return fetch(url, merged)
}

export function run(cmd, cmdArgs, env, timeoutMs = 1800000, onLine) {
  return new Promise((done) => {
    const p = spawn(cmd, cmdArgs, { env: { ...process.env, ...env }, stdio: ['ignore', 'pipe', 'pipe'] })
    let out = ''
    const eat = (d) => {
      const s = String(d)
      out += s
      if (onLine) s.split('\n').filter(Boolean).forEach(onLine)
      else process.stdout.write(s)
    }
    p.stdout.on('data', eat)
    p.stderr.on('data', eat)
    // a session that ignores SIGTERM (stuck on a slow RPC) must not block the wallet forever
    const t = setTimeout(() => {
      try { p.kill('SIGTERM') } catch {}
      setTimeout(() => { try { p.kill('SIGKILL') } catch {} }, 15000)
    }, timeoutMs)
    p.on('close', (code) => { clearTimeout(t); done({ code, out }) })
  })
}

export function stateFile(w, name) { return join(w.dir, `state-${name}.json`) }

export function readState(w, name) {
  try { return JSON.parse(readFileSync(stateFile(w, name), 'utf8')) } catch { return {} }
}

export function writeState(w, name, obj) {
  try { mkdirSync(dirname(stateFile(w, name)), { recursive: true }) } catch {}
  writeFileSync(stateFile(w, name), JSON.stringify(obj, null, 1))
}

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
export { existsSync }
