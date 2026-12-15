# Presets

A preset is a `config.json` plus the environment values the shell scripts read, kept in one place
so a run can be described by a name instead of a dozen numbers.

| Preset | Escrow | Daily spend target | Use when |
|---|---|---|---|
| `conservative` | 1 | 40 FLOP | first run, or a wallet under ~20 FLOP |
| `balanced` | 10, up to 80 | 500 FLOP | the default: fills the daily refill allowance |
| `aggressive` | 40, up to 120 | 500 FLOP | above ~200 FLOP, when a failed round is affordable |
| `claim-only` | none | 0 | after a heavy day, or while a channel is still locked |

## Why 500 FLOP of spend

A refill pays **2× the spend since the last grant**, and the account cap is **1000 FLOP per rolling
24 hours**. Spending 500 fills that allowance exactly; spending more only wastes spend. The number
of grants is not the limit — the edge forwards at most three per IP per day — so the useful lever is
how much each round spends, not how many rounds there are.

## Use one

```bash
cp presets/balanced.json /tmp/p.json
python3 -c "import json;print(json.dumps(json.load(open('/tmp/p.json'))['config'],indent=2))" > config.json

export FLOP_DAILY_SPEND_TARGET=500
export FLOP_MAX_ESCROW=80
./step.sh
```

`step.sh`, `ladder.sh` and `harvest.sh` read the targets from the environment:

| Variable | Default | Meaning |
|---|---|---|
| `FLOP_DAILY_SPEND_TARGET` | 500 | spend to aim for in one UTC day |
| `FLOP_MAX_ESCROW` | 80 | ceiling for a single round |
| `FLOP_MIN_ESCROW` | 5 | floor, so a round is never pointless |
| `FLOP_GRANTS_PER_DAY` | 3 | stop claiming after this many grants |
| `FLOP_VOUCHER_GRACE_MIN` | 10 | how long to wait for a late mint before journalling |

The presets deliberately do **not** contain a keystore path, an address or a password file: those
belong to you and stay in `config.json`.
