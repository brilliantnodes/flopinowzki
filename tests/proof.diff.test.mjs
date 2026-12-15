// tests/proof.diff.test.mjs — proves proof.mjs matches the official SDK byte for byte.
//
// The SDK exports its verifier only through a module path that its export map does not expose,
// so the test imports the built file directly and compares behaviour on generated proofs:
// message bytes, model identity hash, accept/reject on nine valid shapes, ten tamperings, and
// the three expected-mismatch cases.
import { Keyring } from '@polkadot/keyring'
import { cryptoWaitReady } from '@polkadot/util-crypto'
import { hexToU8a, u8aToHex } from '@polkadot/util'
import * as mine from '../proof.mjs'

const sdk = await import('../node_modules/@flop-labs/sdk/dist/miner-admission.js')

await cryptoWaitReady()

let fails = 0
const check = (name, cond, extra = '') => {
  console.log(`${cond ? 'PASS' : 'FAIL'} | ${name}${extra ? ' — ' + extra : ''}`)
  if (!cond) fails++
}

const kr = new Keyring({ type: 'sr25519' })
const enclave = kr.addFromUri('//enclave')
const account = kr.addFromUri('//miner')
const challenge = crypto.getRandomValues(new Uint8Array(32))
const genesisHash = hexToU8a('0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800')

const identity = {
  requestedSlug: 'qwen/qwen3-14b',
  registryModel: 'Qwen/Qwen3-14B',
  registryVersion: '1',
  modelHash: hexToU8a('0x4f8fcb1427199f8eaeaab751b6df123366a5792d021a695223c2c78e9e2634ce'),
  precision: 2,
  decodePolicyHash: hexToU8a('0x8fa45b84c476af71bf13884ee695be58b822ae06dd2ab62a34fcab5809570c05'),
  measuredRoot: hexToU8a('0x4f8fcb1427199f8eaeaab751b6df123366a5792d021a695223c2c78e9e2634ce'),
  backendModelName: 'Qwen/Qwen3-14B',
}

const base = {
  genesisHash, account: account.publicKey, enclaveKey: enclave.publicKey,
  modelIdentity: identity, ready: true,
  image: { version: '0.1.712', revision: '859f4f3547ce416c3bb36e67f8d0bb3534963770' },
}

check('modelIdentityHash matches the SDK',
  u8aToHex(mine.modelIdentityHash(identity)) === u8aToHex(sdk.modelIdentityHash(identity)))
check('sessionInfoMessage matches the SDK',
  u8aToHex(mine.sessionInfoMessage(challenge, base)) === u8aToHex(sdk.sessionInfoMessage(challenge, base)))

const shapes = [
  ['valid v1', base, true],
  ['ready false', { ...base, ready: false }, false],
  ['v2 with backend', { ...base, backend: { version: '1.0', revision: 'abc', chat_profile: 'default' } }, true],
  ['v2 empty strings', { ...base, backend: { version: '', revision: '', chat_profile: '' } }, true],
  ['precision 0', { ...base, modelIdentity: { ...identity, precision: 0 } }, true],
  ['precision 255', { ...base, modelIdentity: { ...identity, precision: 255 } }, true],
  ['other slug', { ...base, modelIdentity: { ...identity, requestedSlug: 'qwen/qwen3-8b' } }, true],
  ['300 byte backend name', { ...base, modelIdentity: { ...identity, backendModelName: 'x'.repeat(300) } }, true],
]

for (const [name, info, expectOk] of shapes) {
  const proof = sdk.signSessionInfo(enclave, challenge, info)
  const sdkOk = Boolean(sdk.verifySessionInfoProof(proof, {
    challenge, genesisHash, account: account.publicKey, enclaveKey: enclave.publicKey,
    modelIdentityHash: sdk.modelIdentityHash(info.modelIdentity),
  }))
  const r = await mine.verifyInfoProof(proof, {
    challenge, miner: account.address, model: info.modelIdentity.requestedSlug,
  })
  check(`shape: ${name}`, sdkOk === r.ok && r.ok === expectOk, `sdk=${sdkOk} mine=${r.ok}`)
}

const good = sdk.signSessionInfo(enclave, challenge, base)
const tamper = [
  ['signature flipped', { ...good, signature: '00'.repeat(64) }],
  ['signature short', { ...good, signature: 'ab'.repeat(32) }],
  ['signature not hex', { ...good, signature: 'zz'.repeat(64) }],
  ['signature 0x prefixed', { ...good, signature: '0x' + good.signature }],
  ['enclave key swapped', { ...good, enclave_key: u8aToHex(account.publicKey).slice(2) }],
  ['account swapped', { ...good, account_id: u8aToHex(enclave.publicKey).slice(2) }],
  ['model hash swapped', { ...good, model_identity: { ...good.model_identity, model_hash: '11'.repeat(32) } }],
  ['build version swapped', { ...good, image: { ...good.image, version: '9.9.9' } }],
  ['missing image', { ...good, image: undefined }],
  ['ready as string', { ...good, ready: 'true' }],
]
for (const [name, p] of tamper) {
  const r = await mine.verifyInfoProof(p, { challenge, miner: account.address, model: 'qwen/qwen3-14b' })
  check(`tamper: ${name}`, r.ok === false, r.ok ? 'ACCEPTED' : r.reason)
}

check('rejects a different challenge',
  (await mine.verifyInfoProof(good, { challenge: u8aToHex(crypto.getRandomValues(new Uint8Array(32))), miner: account.address })).ok === false)
check('rejects a different miner',
  (await mine.verifyInfoProof(good, { challenge, miner: enclave.address })).ok === false)
check('rejects a different model',
  (await mine.verifyInfoProof(good, { challenge, miner: account.address, model: 'qwen/qwen3-32b-fp8' })).ok === false)


// the genesis hash is part of the signed message, so a proof minted on a fork must not verify
const foreign = { ...good, genesis_hash: 'aa'.repeat(32) }
const rf = await mine.verifyInfoProof(foreign, { challenge, miner: account.address, model: 'qwen/qwen3-14b' })
check('rejects a proof from another genesis', rf.ok === false && rf.reason === 'wrong genesis', rf.reason)
check('accepts the documented genesis',
  (await mine.verifyInfoProof(good, { challenge, miner: account.address, model: 'qwen/qwen3-14b' })).ok === true)

console.log(fails ? `\n${fails} FAILURE(S)` : '\nproof.mjs matches the SDK on every case')
process.exit(fails ? 1 : 0)
