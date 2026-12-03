#!/usr/bin/env python3
"""Ordinary days against attack days, per rule, from the same real logs the Foundry tests use.

  Vault rule (Balancer): most swaps on one pool inside one transaction.
  CL rule (KyberSwap): pools in one transaction that each show mint + burn + 2 swaps.
  Tripwire (CrossCurve): ExpressExecuted events from the receiver before the attack.

Reads test/fixtures/*.json and site/data/incidents/*.json, writes site/data/normal-days.json.
"""
import collections
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
FIX = ROOT / "test" / "fixtures"
INC = ROOT / "site" / "data" / "incidents"

VAULT_SWAP = "0x2170c741c41531aec20e7c107c24eecfdd15e69c9bb0a8dd37b1840b9e0b207b"
CL_SWAP = "0xc42079f94a6350d7e6235f29174924f928cc2ac818eb64fed8004e115fbcca67"
CL_MINT = "0x7a53080ba414158be7ec69b987b5fb7d07dee101fe85488f0853ae16239d0bde"
CL_BURN = "0x0c396cd989a39f4459b5fa1aed6a9a8dcdbc45908acfd67e028cd568da98982c"
# thresholds as configured on the live watcher (script/ConfigureWatcher.s.sol)
VAULT_MIN_SWAPS, CL_MIN_POOLS, CL_MIN_SWAPS = 20, 3, 2


def rows(name):
    d = json.loads((FIX / f"{name}.json").read_text())
    n = len(d["txHash"])
    return [{k: d[k][i] for k in ("chainId", "emitter", "topic0", "topic1", "txHash")} for i in range(n)]


def vault_max_per_tx(logs):
    """{tx: most swaps on one poolId in that tx}"""
    per = collections.defaultdict(collections.Counter)
    for r in logs:
        if r["topic0"].lower() == VAULT_SWAP:
            per[(r["chainId"], r["txHash"])][r["topic1"]] += 1
    return {tx: max(c.values()) for tx, c in per.items()}


def cl_pools_per_tx(logs):
    """{tx: pools in that tx showing mint + burn + >= 2 swaps}"""
    per = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
    for r in logs:
        per[(r["chainId"], r["txHash"])][r["emitter"].lower()][r["topic0"].lower()] += 1
    out = {}
    for tx, pools in per.items():
        out[tx] = sum(1 for c in pools.values() if c[CL_MINT] >= 1 and c[CL_BURN] >= 1 and c[CL_SWAP] >= CL_MIN_SWAPS)
    return out


def main():
    bal_n, bal_a = vault_max_per_tx(rows("balancer_normal")), vault_max_per_tx(rows("balancer_attack"))
    cl_n, cl_a = cl_pools_per_tx(rows("cl_normal")), cl_pools_per_tx(rows("kyber_attack"))
    quiet = json.loads((INC / "crosscurve-quiet.json").read_text())
    cc = json.loads((INC / "crosscurve-2026-02-01.json").read_text())
    before = sum(1 for e in quiet["eth"]["events"] if e["block"] < cc["alarm"]["block"])
    out = {
        "balancer": {
            "rule": "most swaps on one pool inside one transaction", "threshold": VAULT_MIN_SWAPS,
            "normal": {"txs": len(bal_n), "max": max(bal_n.values()), "days": "27-29 Oct 2025",
                       "chains": "Ethereum, Base, Optimism",
                       "note": "the busiest ordinary transactions of those days"},
            "attack": {"txs": len(bal_a), "min": min(bal_a.values()), "max": max(bal_a.values())},
        },
        "kyber": {
            "rule": "pools in one transaction that each show mint + burn + 2 swaps", "threshold": CL_MIN_POOLS,
            "normal": {"txs": len(cl_n), "max": max(cl_n.values()), "days": "20 Nov 2023",
                       "chains": "Ethereum, Base, Optimism, Arbitrum",
                       "note": "every ordinary transaction that showed the pattern on even one pool"},
            "attack": {"txs": len(cl_a), "min": min(cl_a.values()), "max": max(cl_a.values())},
        },
        "crosscurve": {
            "rule": "ExpressExecuted from the receiver", "threshold": 1,
            "normal": {"max": before, "days": "the 30 days before the attack", "chains": "Ethereum",
                       "fromBlock": quiet["eth"]["fromBlock"]},
            "attack": {"min": 1, "max": 1},
        },
    }
    (ROOT / "site" / "data" / "normal-days.json").write_text(json.dumps(out, indent=2) + "\n")
    for k, v in out.items():
        print(f"{k:<11} normal max {v['normal']['max']:>3}  threshold {v['threshold']:>3}  "
              f"attack {v['attack']['min']}-{v['attack']['max']}")


if __name__ == "__main__":
    main()
