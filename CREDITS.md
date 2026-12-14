# CREDITS

**flop_farmOS** — autonomous FLOP Testnet wallet automation

**Author & maintainer:** **@frianowzki**

---

## Atribusi wajib

Semua file di paket ini memuat pemberitahuan kredit di bagian atasnya:

```
flop_farmOS — autonomous FLOP Testnet wallet automation
Author & maintainer: @frianowzki

CREDIT NOTICE (do not remove):
This file is part of flop_farmOS by @frianowzki.
```

Kalau kamu menyalin, memodifikasi, atau membagikan ulang paket ini:

1. **Pertahankan header kredit** di setiap file script
2. **Cantumkan @frianowzki** sebagai penulis asli di README atau deskripsi proyek turunanmu
3. **Jangan menghapus atau mengaburkan** pemberitahuan ini

Menghapus atribusi lalu mengklaim karya ini sebagai milik sendiri **bukan** penggunaan yang diizinkan.

## Yang dibangun di sini

- Protokol faucet lengkap: lane async 202, polling receipt, rotasi nonce, aturan refill 2× spend dengan cap 1000 FLOP/24 jam
- Seleksi miner tiga gate: live offer → info-proof → slot bebas, plus sharding agar worker tidak berebut miner yang sama
- Reclaim otomatis untuk channel `open` (timeout / expireForceOpen / finalize)
- Model fallback otomatis + blacklist per model untuk worker yang menerima open lalu diam
- Drain → refill orchestration dengan floor saldo yang bisa diatur
- 20 perbaikan bug yang didokumentasikan lengkap dengan gejala, akar masalah, dan solusinya

## Terima kasih

Dokumen dan angka di dalam paket ini berasal dari eksekusi nyata pada FLOP Testnet, bukan estimasi. Setiap klaim punya jejak: blok, channel id, atau respons API.
