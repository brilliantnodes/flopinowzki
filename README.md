<div align="center">

<img src="assets/banner.svg" alt="flop_farmOS" width="100%">

### Satu wallet FLOP Testnet yang bekerja sendiri.

**claim → spend → settle → reclaim**, berulang tanpa disentuh.

[![Node](https://img.shields.io/badge/node-%E2%89%A520-3c873a?style=flat-square&logo=node.js&logoColor=white)](https://nodejs.org)
[![Chain](https://img.shields.io/badge/chain-FLOP%20Testnet-5ac8fa?style=flat-square)](https://testnet.flopscan.io)
[![Tokens](https://img.shields.io/badge/ceiling-1024%20tokens-b78bfa?style=flat-square)](#-batas-yang-terbukti)
[![License](https://img.shields.io/badge/license-attribution-fbbf24?style=flat-square)](LICENSE)
[![Credit](https://img.shields.io/badge/by-%40frianowzki-7ef0c0?style=flat-square)](https://github.com/frianowzki)

[Quickstart](#-quickstart-60-detik) · [Perintah](#-perintah) · [Cara kerja](#-cara-kerja) · [Metrik](#-metrik-nyata) · [Docs ID](flop_farmOS-ID.md) · [Docs EN](flop_farmOS-EN.md)

</div>

---

<img src="assets/loop.svg" alt="loop" width="100%">

---

## ✨ Kenapa ada

Menjalankan wallet FLOP secara manual itu tiga pekerjaan penuh waktu: **mengejar faucet** yang menolak hampir setiap permintaan, **memilih miner** yang mengaku siap tapi diam setelah escrow masuk, dan **menutup channel** yang tidak pernah kembali sendiri. Semua itu diotomasi di sini — dengan angka hasil ukur, bukan asumsi.

|  | Manual | `flop_farmOS` |
|---|---|---|
| Claim faucet | coba-coba, sering `503` | nonce tetap, retry **7–12 s**, rotasi saat `409` |
| Pilih miner | tebak dari daftar | **3 gate**: live offer → info-proof → slot bebas |
| Batas token | coba 2048/4096 → gagal | **1024** (plafon jaringan, terbukti) |
| Channel nyangkut | escrow hilang | `timeout` / `finalize` otomatis tiap 5 menit |
| Hitung hasil | tebak dari saldo | `aggregateGn` + voucher **dari chain** |
| Error | stack trace | satu baris yang bisa ditindaklanjuti |

---

## 🚀 Quickstart (60 detik)

```bash
git clone https://github.com/frianowzki/flopinowzki.git
cd flopinowzki
npm install

cp config.example.json config.json      # Windows: copy config.example.json config.json
mkdir -p wallets
# keystore -> wallets/my-wallet.json
# password -> wallets/password.txt   (satu baris, hanya password)

node status.mjs   --config config.json   # saldo & voucher, live dari chain
node scan.mjs     --config config.json   # miner mana yang benar-benar ready
node farm.mjs     --config config.json   # jalankan semuanya
```

> Butuh **Node ≥ 20** (memakai `AbortSignal.timeout` dan `undici`).
> Password dibaca dari file — tidak pernah dari argumen, tidak pernah dicetak, tidak pernah masuk log.

---

## 🧩 Perintah

| Perintah | Fungsi |
|---|---|
| `node farm.mjs` | orkestrator: claim + spend + reclaim, restart otomatis dengan backoff |
| `node claim.mjs` | faucet saja (`--once` untuk satu putaran) |
| `node spend.mjs` | sesi berbayar sampai settle (`--dry-run`, `--rounds N`) |
| `node reclaim.mjs` | loop penutupan channel (`--every 300`) |
| `node status.mjs` | saldo, voucher, sesi (`--json`) |
| `node vouchers.mjs` | voucher on-chain: mints, total units, 5 mint terakhir (`--json`) |
| `node scan.mjs` | probe **semua** endpoint → daftar ready (`--concurrency 30`) |
| `node models.mjs` | model mana yang punya worker siap (`--probe 12`) |
| `node session.mjs` | satu sesi langsung (`--reconcile <channelId>` untuk audit) |

Semua perintah menerima `--config <file>` dan `--wallet <nama>`.

---

## ⚙️ Config

```jsonc
{
  "rpc": "wss://testnet.flop.network",    // satu-satunya RPC yang benar
  "faucet": "https://faucet.flop.network",
  "models": ["auto"],                     // atau ["qwen/qwen3-14b", "..."]
  "modelRank": ["32b", "14b", "8b", "4b"],// urutan fallback untuk "auto"
  "escrow": 10,                           // FLOP per sesi
  "escrowMax": 10,                        // plafon keras: tidak ada channel raksasa
  "tokens": 1024,                         // plafon jaringan
  "sessionTimeout": 1800,                 // 600 s terlalu pendek: 41% timeout
  "pauseSeconds": 30,
  "reclaimSeconds": 300,
  "claimMinHours": 0,                     // tanpa cooldown lokal; server yang menentukan
  "shards": 1,                            // >1 = bagi kandidat miner antar worker
  "shard": 0,
  "wallets": [
    { "name": "wallet", "keystore": "wallets/my-wallet.json", "passfile": "wallets/password.txt", "proxy": "" }
  ]
}
```

---

## 🔬 Cara kerja

```mermaid
flowchart LR
  A[faucet] -->|202 receipt| B[saldo FLOP]
  B --> C{3 gate miner}
  C -->|offer 200| D[buka channel<br/>escrow 6-10]
  D --> E[compute 1024 token]
  E --> F{settle?}
  F -->|ya| G[voucher 1:1<br/>+ aggregateGn]
  F -->|tidak| H[strike 2x per model]
  G --> I[reclaim / timeout]
  H --> I
  I -->|escrow kembali| B
```

<details>
<summary><b>1 · Faucet</b> — kenapa nonce harus tetap</summary>

Pesan yang ditandatangani: `flop-faucet-agent/v1|<genesis>|<address>|<nonce>` (ed25519).

`503 faucet_busy` berarti **edge penuh, belum dibayar** — jadi payload yang sama (nonce sama) wajib diulang. Payload identik = transaksi identik, mustahil dibayar dua kali. Yang benar-benar menghabiskan nonce hanya `409 nonce_reused`.

Diuji terhadap mock server yang memverifikasi tanda tangan secara independen:

```
503 → 503 → 409 (rotasi) → 202 → finalized
{"attempts":4,"distinctNonces":2,"signaturesAllValid":true}
```
</details>

<details>
<summary><b>2 · Miner</b> — tiga gate, bukan tebakan</summary>

```
1. LIVE OFFER   signed offer belum kedaluwarsa
2. PROOF        /session/info-proof → genesis + slug cocok + ready
3. SLOT         /session/offer → 200
```

Gagal satu = jangan buka: fee tetap keluar walau compute nol. Setelah sesi, hasilnya diverifikasi ke chain (`aggregateGn`, `minerPaid`), bukan dari laporan klien.
</details>

<details>
<summary><b>3 · Reclaim</b> — tidak ada refund pasif</summary>

Channel hanya kembali kalau ada transaksi: `timeout` (lewat deadline), `expireForceOpen` (tak pernah di-ack), `finalize` (sudah ditandatangani miner). Deadline dibaca dari `sla.maxDuration` + `openedAt`; selama belum lewat, script menahan diri (`NOT_DUE`) alih-alih mengirim transaksi yang pasti ditolak.
</details>

---

## 📊 Metrik nyata

Diukur dari chain, bukan estimasi:

| Metrik | Nilai |
|---|---|
| Fee open @50–60× | 0,45–0,70 FLOP |
| Fee settle | ~0,44 FLOP |
| Tingkat settle, timeout 600 s | 52% |
| Tingkat settle, timeout 1200 s | **74%** |
| Escrow per settle (campuran) | 8,45 FLOP |
| G_n per settle | 23.939 |
| G_n per 1 FLOP escrow | 2.833 |
| Voucher | **1:1** dengan escrow settle |
| Escrow pernah nyangkut | 775,8 FLOP |
| Escrow kembali via timeout | 775,8 FLOP (**0 hilang**) |

**G_n per model** (1024 token, cocok dengan `2 × params × token`):

| Model | G_n / sesi | G_n / FLOP |
|---|---|---|
| 4b | 9.036 | 904 |
| 8b | 18.035 | 1.804 |
| 14b | 32.406 | 3.241 |
| 32b | 71.988 | 7.199 |

### Batas yang terbukti

| Token | Hasil |
|---|---|
| 1024 | ✅ settle normal |
| 2048 | ❌ worker diam, compute 0 |
| 4096 | ❌ |
| 8192 | ❌ |

---

## 🛡️ Keamanan

- Password hanya dari file; tidak pernah argumen, output, atau log
- Lock per wallet (`wx` exclusive) — dua instance tidak bisa jalan bersamaan
- Lock basi dibersihkan otomatis setelah proses mati
- `escrowMax` mencegah channel raksasa bila `floor` miner aneh
- Semua RPC diverifikasi genesis testnet, bukan hanya "connect berhasil"
- `--dry-run` di `spend` dan `reclaim` sebelum uang bergerak
- Log dipotong otomatis di 3 MB

---

## 🧯 Troubleshooting

| Gejala | Arti | Tindakan |
|---|---|---|
| `503 queue:"busy"` berulang | edge penuh | biarkan; retry 7–12 s sudah otomatis |
| `409 nonce_reused` | nonce sudah final | otomatis rotasi |
| `403 agent_spend_missing` | belum ada 0,425 FLOP settle | selesaikan satu sesi |
| `NOT_DUE` | deadline channel belum lewat | tunggu; script mencoba lagi nanti |
| `1010 Transaction is outdated` | dua proses menandatangani wallet sama | jalankan reclaim di **satu mesin** saja |
| `cannot reach … after 30s` | RPC salah/mati | periksa `rpc` di config |
| `no live signed offer` | offer kedaluwarsa | pilih miner lain (`scan.mjs`) |

---

## 📚 Dokumentasi

| Dokumen | Isi |
|---|---|
| **[flop_farmOS-ID.md](flop_farmOS-ID.md)** | playbook lengkap bahasa Indonesia — 17 bab, 33 bug, runbook |
| **[flop_farmOS-EN.md](flop_farmOS-EN.md)** | the same playbook, in English |
| [CREDITS.md](CREDITS.md) | atribusi & daftar kontribusi teknis |
| [LICENSE](LICENSE) | Attribution License |

---

<div align="center">

**flop_farmOS** · dibuat & dirawat oleh **[@frianowzki](https://github.com/frianowzki)**

Kredit wajib dipertahankan saat menyalin atau memodifikasi — lihat [CREDITS.md](CREDITS.md).

<sub>Bukan afiliasi resmi FLOP Labs. Testnet: uangnya tidak bernilai, tapi bug-nya nyata.</sub>

</div>
