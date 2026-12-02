#!/usr/bin/env python3
"""Rebuild the two real attack timelines ELSEWHERE is measured against, straight from mainnet data.

For each incident and chain it fetches the attacker's first attack transaction, re-checks the drain rule on its
logs (the same rule the watcher runs), and records the block time. The first chain's time is the alarm; every
other chain's time is when the attacker arrived there. Output: site/data/incidents/<name>.json.

  balancer-2025-11-03  Balancer V2, attacker 0x506d1f9e..., rule: >= 20 Vault Swap events on one poolId in one tx
  kyber-2023-11-22     KyberSwap Elastic, attacker 0x50275e0b..., rule: >= 3 pools each with Mint, Burn, >= 2 Swaps
  crosscurve-2026-02-01 CrossCurve, receiver 0xb2185950... (same address on both chains), rule (tripwire): any
                       ExpressExecuted on the receiver. The first one on each chain is the alarm / arrival; it
                       never fired on either chain in the 30 days before (Ethereum: never in the receiver's life).

Usage: python3 evidence/incidents.py
  Public RPCs by default; set ALCHEMY_API_KEY or RPC_ETH / RPC_BASE / RPC_ARB / RPC_OP to use your own.
"""
import collections
import datetime
import json
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from build_fixtures import (  # noqa: E402
    BALANCER_VAULT, CHAIN_ID, CL, CROSSCURVE_RECEIVER, EXPRESS_EXECUTED, ROOT, VAULT_SWAP, rpc,
)

SWAP, MINT, BURN = (
    "0xc42079f94a6350d7e6235f29174924f928cc2ac818eb64fed8004e115fbcca67",
    "0x7a53080ba414158be7ec69b987b5fb7d07dee101fe85488f0853ae16239d0bde",
    "0x0c396cd989a39f4459b5fa1aed6a9a8dcdbc45908acfd67e028cd568da98982c",
)
assert {SWAP, MINT, BURN} == CL

INCIDENTS = {
    "balancer-2025-11-03": {
        "protocol": "Balancer V2",
        "attacker": "0x506d1f9efe24f0d47853adca907eb8d89ae03207",
        "rule": "vault",
        "firstAttackTx": {
            "eth": "0x6ed07db1a9fe5c0794d44cd36081d6a6df103fab868cdd75d581e3bd23bc9742",
            "base": "0x29135f912d67db38478d0be70b9f2a1fab3b121b74d776f835ac66d6df134ec5",
            "arb": "0xe4dfc8b8b54eb7e101d59cd9f87f389186b2e8f6e188557ae9dfdbea2b12e703",
        },
    },
    "kyber-2023-11-22": {
        "protocol": "KyberSwap Elastic",
        "attacker": "0x50275e0b7261559ce1644014d4b78d4aa63be836",
        "rule": "cl",
        "firstAttackTx": {
            "base": "0x0a2957e7a2b45db525143d419137de854a741e7d2f61468b1dc3f83c9c27f9f7",
            "eth": "0x485e08dc2b6a4b3aeadcb89c3d18a37666dc7d9424961a2091d6b3696792f0f3",
            "arb": "0xcea8599b8b82d5c17739fda9fe69a3e19a1613405929b3e191118681b702fc6a",
        },
    },
    "crosscurve-2026-02-01": {
        "protocol": "CrossCurve",
        "attacker": None,  # the first express call on Ethereum came from a different sender than the later ones
        "rule": "tripwire",
        "firstAttackTx": {
            "eth": "0x456709264a4ef8e254b30681767b90be8e5e1af8d61a1790bc62165499b201cd",
            "arb": "0x6b8a31171c081e079f24b1c72f97df3278c51fa05b8a390e26ba1da618b109a1",
        },
    },
}
NAMES = {"eth": "Ethereum", "base": "Base", "arb": "Arbitrum", "op": "Optimism"}


def rule_vault(logs):
    per = collections.Counter(
        l["topics"][1] for l in logs if l["topics"] and l["topics"][0] == VAULT_SWAP and l["address"].lower() == BALANCER_VAULT
    )
    top = max(per.values()) if per else 0
    return top >= 20, {"maxSwapsOnOnePool": top, "poolsSwapped": len(per)}


def rule_cl(logs):
    per = collections.defaultdict(collections.Counter)
    for l in logs:
        if l["topics"] and l["topics"][0] in CL:
            per[l["address"].lower()][l["topics"][0]] += 1
    hit = [a for a, c in per.items() if c[MINT] >= 1 and c[BURN] >= 1 and c[SWAP] >= 2]
    return len(hit) >= 3, {"poolsMatchingPattern": len(hit)}


def rule_tripwire(logs):
    n = sum(1 for l in logs if l["topics"] and l["topics"][0] == EXPRESS_EXECUTED and l["address"].lower() == CROSSCURVE_RECEIVER)
    return n >= 1, {"expressCalls": n}


RULES = {"vault": rule_vault, "cl": rule_cl, "tripwire": rule_tripwire}


def main():
    out_dir = ROOT / "site" / "data" / "incidents"
    out_dir.mkdir(parents=True, exist_ok=True)
    for name, inc in INCIDENTS.items():
        rows = []
        for chain, tx in inc["firstAttackTx"].items():
            r = rpc(chain, "eth_getTransactionReceipt", [tx])
            t = rpc(chain, "eth_getTransactionByHash", [tx])
            b = rpc(chain, "eth_getBlockByNumber", [r["blockNumber"], False])
            fires, detail = RULES[inc["rule"]](r["logs"])
            if inc["attacker"] and t["from"].lower() != inc["attacker"]:
                raise SystemExit(f"{name} {chain}: sender {t['from']} is not the attacker")
            if not fires:
                raise SystemExit(f"{name} {chain}: rule does not fire on {tx}")
            ts = int(b["timestamp"], 16)
            rows.append({
                "chain": NAMES[chain],
                "chainId": CHAIN_ID[chain],
                "tx": tx,
                "block": int(r["blockNumber"], 16),
                "timestamp": ts,
                "utc": datetime.datetime.fromtimestamp(ts, datetime.UTC).strftime("%Y-%m-%d %H:%M:%S"),
                "from": t["from"].lower(),
                "logs": len(r["logs"]),
                **detail,
            })
        rows.sort(key=lambda x: x["timestamp"])
        t0 = rows[0]["timestamp"]
        for x in rows:
            x["secondsAfterAlarm"] = x["timestamp"] - t0
        doc = {
            "incident": name,
            "protocol": inc["protocol"],
            "attacker": inc["attacker"],
            "rule": inc["rule"],
            "alarm": rows[0],
            "arrivals": rows[1:],
        }
        (out_dir / f"{name}.json").write_text(json.dumps(doc, indent=1))
        print(name, "alarm", rows[0]["chain"], rows[0]["utc"], "| arrivals:",
              ", ".join(f"{x['chain']} +{x['secondsAfterAlarm']} s" for x in rows[1:]))


if __name__ == "__main__":
    main()
