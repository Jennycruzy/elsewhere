"""Curve pools run by four teams, drained one after another on 30 Jul 2023.

A compiler bug left some Curve pools open to a re-entrant deposit. Between 13:10 and 19:08 UTC that day four pools
run by four different teams were drained by four different wallets: pETH/ETH (JPEG'd), msETH/ETH (Metronome),
alETH/ETH (Alchemix) and CRV/ETH (Curve). They all run the same Curve code and emit the same logs.

The watcher's Curve rule reads each pool's own `AddLiquidity` log, which carries the pool's invariant and LP supply
after the deposit. Their ratio is the pool's value per share, and in a healthy pool it does not fall. The re-entrant
deposit of the attack mints shares after the pool's coins have left, so inside the attack transaction the value per
share fell between the first deposit and the second.

This script reads, from public Ethereum RPCs (no key):
  - every `AddLiquidity` log of 2-, 3- and 4-coin pools on the attack day, from every contract;
  - the same logs over four ordinary months of 2026, keeping every transaction with two or more deposits into one
    pool (the only ones the rule can fire on), and counting the rest;
and writes:
  test/fixtures/curve_window.json            those logs, for the forge test, with the transactions it must fire on
  site/data/incidents/curve-2023-07-30.json  the four drains, the rule's reading of each, and the quiet months
  test/fixtures/replay_peth_curve.json       every log the pETH pool emitted in its drain, for the Replayer

Run: python3 evidence/curve.py   (Python 3.10+, stdlib only; about an hour on public RPCs)
"""

import json
import time
import urllib.request
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RPC = ["https://rpc.mevblocker.io", "https://rpc.flashbots.net"]  # both serve 2,000-block log ranges on old blocks
ADD = {  # AddLiquidity(address,uint256[N],uint256[N],uint256,uint256) -> N
    "0x26f55a85081d24974e85c6c00045d0f0453991e95873f52bff0d21af4079a768": 2,
    "0x423f6495a08fc652425cf4ed0d1f9e37e571d9b9529b1c1c23cce780b2e7df0d": 3,
    "0x3f1915775e0c9a38a57a7bb7f1f9005f486fb904e1f84aa215364d567319a58d": 4,
}
DROP_BPS = 1000  # the rule: value per share falls more than 10% between two deposits in one tx
MIN_SUPPLY = 10**20  # on a pool holding at least 100 LP; below that a near-empty pool's ratio is dust
ATTACK_DAY = (17802131, 17809275)  # 30 Jul 2023 00:00 -> 31 Jul 00:00 UTC
QUIET = [(25650000, 26291540), (26291541, 26557941)]  # 2026, about four months, no known Curve exploit
DRAINS = [  # the four drains, in order; CRV/ETH is a crypto pool whose AddLiquidity log carries no invariant
    ("pETH/ETH", "JPEG'd", "0x9848482da3ee3076165ce6497eda906e66bb85c5",
     "0xa84aa065ce61dbb1eb50ab6ae67fc31a9da50dd2c74eefd561661bfce2f1620c"),
    ("msETH/ETH", "Metronome", "0xc897b98272aa23714464ea2a0bd5180f1b8c0025",
     "0xc93eb238ff42632525e990119d3edc7775299a70b56e54d83ec4f53736400964"),
    ("alETH/ETH", "Alchemix", "0xc4c319e2d4d66cca4464c0c2b32c9bd23ebe784e",
     "0xb676d789bb8b66a08105c844a49c2bcffb400e5c1cfabd4bc30cca4bff3c9801"),
    ("CRV/ETH", "Curve", "0x8301ae4fc9c624d1d396cbdaa1ed877821d7c511",
     "0x2e7dc8b2fb7e25fd00ed9565dcc0ad4546363171d5e00f196d48103983ae477c"),
]


def rpc(method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    last = None
    for attempt in range(10):
        for url in RPC:
            try:
                req = urllib.request.Request(url, body, {"Content-Type": "application/json", "User-Agent": "curl/8"})
                out = json.load(urllib.request.urlopen(req, timeout=15))
                if out.get("result") is not None:
                    return out["result"]
                last = out.get("error")
            except Exception as e:  # noqa: BLE001
                last = e
        time.sleep(1 + attempt)
    raise RuntimeError(f"{method}: {last}")


def words(data, n):
    return [int(data[2 + 64 * i:66 + 64 * i], 16) for i in range(n)]


def value_per_share(log):
    """(value per share as 1e18 = 1.0, LP supply) from one AddLiquidity log, as the watcher reads it."""
    c = ADD[log["topics"][0]]
    w = words(log["data"], 2 * c + 2)
    invariant, supply = w[2 * c], w[2 * c + 1]
    return (invariant * 10**18 // supply if supply else 0), supply


def worst_drop(adds):
    """Largest fall in value per share from an earlier deposit to a later one, in basis points (0 if none)."""
    seen, worst = [], 0
    for log in sorted(adds, key=lambda l: int(l["logIndex"], 16)):
        vp, supply = value_per_share(log)
        if vp == 0 or supply < MIN_SUPPLY:
            continue
        for earlier in seen:
            if vp < earlier:
                worst = max(worst, 10_000 - vp * 10_000 // earlier)
        seen.append(vp)
    return worst


def scan(lo, hi):
    per = defaultdict(list)
    b = lo
    while b <= hi:
        e = min(b + 1999, hi)
        for log in rpc("eth_getLogs", [{"topics": [list(ADD)], "fromBlock": hex(b), "toBlock": hex(e)}]):
            per[(log["transactionHash"], log["address"])].append(log)
        b = e + 1
        print(f"  {lo}-{hi}: block {e}", end="\r", flush=True)
    print()
    return per


def main():
    rows = {k: [] for k in ("chainId", "emitter", "topic0", "txHash", "logIndex", "data")}

    def keep(logs):
        for log in sorted(logs, key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16))):
            rows["chainId"].append(1)
            rows["emitter"].append(log["address"])
            rows["topic0"].append(log["topics"][0])
            rows["txHash"].append(log["transactionHash"])
            rows["logIndex"].append(int(log["logIndex"], 16))
            rows["data"].append(log["data"])

    # the attack day: every deposit, every pool
    day = scan(*ATTACK_DAY)
    keep([log for logs in day.values() for log in logs])
    day_fires = sorted({h for (h, _), logs in day.items() if worst_drop(logs) > DROP_BPS})
    day_txs = len({h for h, _ in day})

    # the quiet months: only transactions with two or more deposits into one pool can fire, so keep those whole
    quiet = {"blocks": [], "deposits": 0, "transactions": 0, "pools": 0, "twoOrMoreDeposits": 0, "fires": 0,
             "worstDropBps": 0}
    pools = set()
    txs = set()
    for lo, hi in QUIET:
        per = scan(lo, hi)
        quiet["blocks"].append([lo, hi])
        for (h, a), logs in per.items():
            quiet["deposits"] += len(logs)
            txs.add(h)
            pools.add(a)
            if len(logs) >= 2:
                quiet["twoOrMoreDeposits"] += 1
                keep(logs)
                d = worst_drop(logs)
                quiet["worstDropBps"] = max(quiet["worstDropBps"], d)
                quiet["fires"] += d > DROP_BPS
    quiet["transactions"], quiet["pools"] = len(txs), len(pools)

    rows["fires"] = day_fires
    rows["txCount"] = day_txs + quiet["transactions"]
    (ROOT / "test" / "fixtures" / "curve_window.json").write_text(json.dumps(rows, indent=0))
    print(f"attack day: {day_txs} txs, {len(day)} pool-txs, fires {len(day_fires)}; quiet: {quiet}")

    # the four drains
    first = None
    drains = []
    for name, team, pool, tx in DRAINS:
        t = rpc("eth_getTransactionByHash", [tx])
        r = rpc("eth_getTransactionReceipt", [tx])
        ts = int(rpc("eth_getBlockByNumber", [r["blockNumber"], False])["timestamp"], 16)
        first = first or ts
        adds = [l for l in r["logs"] if l["address"].lower() == pool and l["topics"][0] in ADD]
        vps = [value_per_share(l) for l in sorted(adds, key=lambda l: int(l["logIndex"], 16))]
        drop = worst_drop(adds) if adds else None
        drains.append({
            "pool": name, "team": team, "address": pool, "tx": tx, "block": int(r["blockNumber"], 16),
            "timestamp": ts, "utc": datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%d %H:%M:%S"),
            "secondsAfterFirst": ts - first, "from": t["from"].lower(),
            "valuePerShare": [str(v) for v, _ in vps], "supply": [str(s) for _, s in vps],
            "dropBps": drop, "ruleFires": drop is not None and drop > DROP_BPS,
        })
    out = {
        "incident": "curve-2023-07-30",
        "what": "Curve pools run by four teams, drained one after another by four wallets",
        "rule": "value per share (invariant / LP supply, from the pool's AddLiquidity log) falls more than 10% "
                "between two deposits into one pool in one transaction, on a pool holding at least 100 LP",
        "dropBps": DROP_BPS, "minSupply": str(MIN_SUPPLY),
        "drains": drains,
        "wallets": sorted({d["from"] for d in drains}),
        "attackDay": {"blocks": list(ATTACK_DAY), "transactions": day_txs, "poolTransactions": len(day),
                      "fires": day_fires},
        "quiet": quiet,
    }
    (ROOT / "site" / "data" / "incidents" / "curve-2023-07-30.json").write_text(json.dumps(out, indent=1) + "\n")

    # the pETH drain, every log the pool emitted, for the on-chain Replayer on the test networks
    name, team, pool, tx = DRAINS[0]
    r = rpc("eth_getTransactionReceipt", [tx])
    logs = [l for l in r["logs"] if l["address"].lower() == pool]
    pad = lambda l: (l["topics"] + ["0x" + "0" * 64] * 4)  # noqa: E731
    (ROOT / "test" / "fixtures" / "replay_peth_curve.json").write_text(json.dumps({
        "originChainId": 1, "originTxHash": tx, "originTimestamp": drains[0]["timestamp"],
        "origin": [l["address"] for l in logs], "topicCount": [len(l["topics"]) for l in logs],
        "topic0": [pad(l)[0] for l in logs], "topic1": [pad(l)[1] for l in logs],
        "topic2": [pad(l)[2] for l in logs], "topic3": [pad(l)[3] for l in logs],
        "data": [l["data"] for l in logs]}, indent=0))
    print(f"replay_peth_curve: {len(logs)} logs")


if __name__ == "__main__":
    main()
