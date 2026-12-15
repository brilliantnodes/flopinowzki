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
// proof.mjs — verify a miner's /session/info-proof instead of trusting the JSON.
//
// The session key signs a challenge with sr25519 over
//
//   "flop-session-info-v1" ‖ challenge(32) ‖ genesis(32) ‖ account(32) ‖ enclave_key(32)
//     ‖ model_identity_hash(32) ‖ ready(u8) ‖ u32le(len)‖version ‖ u32le(len)‖revision
//
// where model_identity_hash = blake2_256("flop-model-identity-v1" ‖ u32le(len)‖slug ‖
// u32le(len)‖registry model ‖ u32le(len)‖registry version ‖ model_hash(32) ‖ precision(u8)
// ‖ decode_policy_hash(32) ‖ measured_root(32) ‖ u32le(len)‖backend model name).
//
// Without this check any host could replay a static JSON body and pass the "miner is alive"
// gate. The layout is copied from the official SDK's miner-admission module, which is not
// reachable through its export map.
import { blake2AsU8a, sr25519Verify, decodeAddress, cryptoWaitReady } from '@polkadot/util-crypto'
import { hexToU8a, u8aConcat, u8aToHex } from '@polkadot/util'

const DOMAIN_INFO = 'flop-session-info-v1'
const DOMAIN_INFO_V2 = 'flop-session-info-v2'
const DOMAIN_MODEL = 'flop-model-identity-v1'
const enc = new TextEncoder()

const u32le = (n) => Uint8Array.of(n & 0xff, (n >>> 8) & 0xff, (n >>> 16) & 0xff, (n >>> 24) & 0xff)
const lp = (bytes) => u8aConcat(u32le(bytes.length), bytes)
const h32 = (bytes, label) => {
  if (!bytes || bytes.length !== 32) throw new RangeError(`${label} must be 32 bytes`)
  return bytes
}

export function modelIdentityHash(id) {
  const precision = Number(id.precision)
  if (!Number.isInteger(precision) || precision < 0 || precision > 255) throw new RangeError('precision')
  return blake2AsU8a(u8aConcat(
    enc.encode(DOMAIN_MODEL),
    lp(enc.encode(id.requestedSlug)),
    lp(enc.encode(id.registryModel)),
    lp(enc.encode(id.registryVersion)),
    h32(id.modelHash, 'modelHash'),
    Uint8Array.of(precision),
    h32(id.decodePolicyHash, 'decodePolicyHash'),
    h32(id.measuredRoot, 'measuredRoot'),
    lp(enc.encode(id.backendModelName)),
  ), 256)
}

export function sessionInfoMessage(challenge, info) {
  const head = [
    enc.encode(info.backend ? DOMAIN_INFO_V2 : DOMAIN_INFO),
    h32(challenge, 'challenge'),
    h32(info.genesisHash, 'genesisHash'),
    h32(info.account, 'account'),
    h32(info.enclaveKey, 'enclaveKey'),
    modelIdentityHash(info.modelIdentity),
    Uint8Array.of(info.ready ? 1 : 0),
    lp(enc.encode(info.image.version)),
    lp(enc.encode(info.image.revision)),
  ]
  if (info.backend) {
    head.push(
      lp(enc.encode(info.backend.version)),
      lp(enc.encode(info.backend.revision)),
      lp(enc.encode(info.backend.chat_profile)),
    )
  }
  return u8aConcat(...head)
}

// the wire format is bare lowercase hex; the official verifier rejects a 0x prefix, so this one
// does too rather than accepting two spellings of the same proof
const hexField = (v, len) => {
  if (typeof v !== 'string') return null
  if (!new RegExp(`^[0-9a-f]{${len * 2}}$`).test(v)) return null
  return hexToU8a('0x' + v)
}

function identityFromWire(w) {
  if (!w || typeof w !== 'object') return null
  const modelHash = hexField(w.model_hash, 32)
  const decodePolicyHash = hexField(w.decode_policy_hash, 32)
  const measuredRoot = hexField(w.measured_root, 32)
  const strings = [w.requested_slug, w.registry_model, w.registry_version, w.backend_model_name]
  if (!modelHash || !decodePolicyHash || !measuredRoot || !strings.every((s) => typeof s === 'string')) return null
  if (!Number.isInteger(w.precision) || w.precision < 0 || w.precision > 255) return null
  return {
    requestedSlug: w.requested_slug, registryModel: w.registry_model, registryVersion: w.registry_version,
    modelHash, precision: w.precision, decodePolicyHash, measuredRoot, backendModelName: w.backend_model_name,
  }
}

/**
 * True only when `proof` answers `challenge`, is signed by the enclave key it carries, names the
 * expected miner account, and says it is ready for the expected model slug.
 */
let cryptoReady = null
export const DEFAULT_GENESIS = '0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800'

export async function verifyInfoProof(proof, { challenge, miner, model, genesis = DEFAULT_GENESIS }) {
  if (!cryptoReady) cryptoReady = cryptoWaitReady()
  await cryptoReady
  const fail = (reason) => ({ ok: false, reason })
  // callers hand in a hex string; the signer works on bytes
  let challengeBytes = challenge
  if (typeof challenge === 'string') {
    try { challengeBytes = hexToU8a(challenge.startsWith('0x') ? challenge : '0x' + challenge) } catch { return fail('bad challenge') }
  }
  if (!challengeBytes || challengeBytes.length !== 32) return fail('bad challenge')
  if (!proof || typeof proof !== 'object') return fail('no proof body')

  const genesisHash = hexField(proof.genesis_hash, 32)
  const account = hexField(proof.account_id, 32)
  const enclaveKey = hexField(proof.enclave_key, 32)
  const signature = hexField(proof.signature, 64)
  const modelIdentity = identityFromWire(proof.model_identity)
  const image = proof.image
  const backend = proof.backend

  if (!genesisHash || !account || !enclaveKey || !signature || !modelIdentity) return fail('malformed proof')
  // the message is domain-separated by genesis, so without this check a proof from any other
  // chain (or a fork with the same code) verified as if it belonged to this testnet
  if (genesis && u8aToHex(genesisHash) !== String(genesis).toLowerCase()) return fail('wrong genesis')
  if (proof.ready !== true) return fail('not ready')
  if (!image || typeof image.version !== 'string' || typeof image.revision !== 'string') return fail('no build info')
  if (backend !== undefined && (!backend || typeof backend.version !== 'string'
    || typeof backend.revision !== 'string' || typeof backend.chat_profile !== 'string')) return fail('bad v2 block')

  // the account the proof names must be the miner the directory advertised
  let expectAccount
  try { expectAccount = decodeAddress(miner) } catch { return fail('miner address not decodable') }
  if (u8aToHex(account) !== u8aToHex(expectAccount)) return fail('account does not match the miner')

  // the model the proof names must be the one we are about to pay for
  if (model && modelIdentity.requestedSlug !== model) return fail(`serves ${modelIdentity.requestedSlug}`)

  const info = {
    genesisHash, account, enclaveKey, modelIdentity, ready: true,
    image: { version: image.version, revision: image.revision },
    ...(backend ? { backend: { version: backend.version, revision: backend.revision, chat_profile: backend.chat_profile } } : {}),
  }
  let ok = false
  try {
    ok = sr25519Verify(sessionInfoMessage(challengeBytes, info), signature, enclaveKey)
  } catch { return fail('signature not verifiable') }
  if (!ok) return fail('bad signature')

  return { ok: true, modelIdentity, image: info.image, enclaveKey: u8aToHex(enclaveKey) }
}
