#!/usr/bin/env python3
"""How long an origin-chain block takes to reach Reactive.

Every Reactive block carries certificates for the origin blocks it took in (rnk_getBlockSequences). For each origin
block we take the first Reactive block that included it and subtract the origin block's own time. This is the
first leg of the loop (origin drain -> watcher sees it); race.py measures the whole loop on the test networks.

  python3 evidence/reactive_lag.py --network mainnet --blocks 600
  python3 evidence/reactive_lag.py --network lasna --blocks 600

Writes site/data/lag/<network>.json: per origin chain, the number of blocks and min / median / p90 / max seconds.
Block times are whole seconds and each chain keeps its own clock, so a value of -1 or -2 means "inside the same
second or two", not that Reactive saw a block before it was made.
"""
import argparse
import collections
import concurrent.futures as cf
import datetime
import json
import pathlib
import statistics
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
RPCS = {"mainnet": "https://mainnet-rpc.rnk.dev/", "lasna": "https://lasna-rpc.rnk.dev/"}
NAMES = {
    1: "Ethereum", 56: "BNB Chain", 130: "Unichain", 999: "HyperEVM", 4663: "Robinhood Chain", 8453: "Base",
    42161: "Arbitrum", 43114: "Avalanche", 11155111: "Ethereum Sepolia", 84532: "Base Sepolia",
    1301: "Unichain Sepolia", 5318007: "Reactive Lasna", 1597: "Reactive",
}


def rpc(url, method, params):
    req = urllib.request.Request(url, data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
                                                       "params": params}).encode(),
                                 headers={"content-type": "application/json", "user-agent": "elsewhere-evidence"})
    for attempt in range(4):
        try:
            return json.load(urllib.request.urlopen(req, timeout=30))["result"]
        except Exception:
            if attempt == 3:
                raise


def certs(url, block):
    """(origin chain, origin block, origin time, reactive time) for one Reactive block."""
    t = int(rpc(url, "eth_getBlockByNumber", [hex(block), False])["timestamp"], 16)
    seq = rpc(url, "rnk_getBlockSequences", [hex(block)]) or {}
    return [(c["ChainId"], c["Number"], c["Time"], t) for c in seq.get("Certs") or [] if c.get("Kind") == 1]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--network", choices=RPCS, default="lasna")
    ap.add_argument("--blocks", type=int, default=600, help="how many recent Reactive blocks to read")
    a = ap.parse_args()
    url = RPCS[a.network]
    head = int(rpc(url, "eth_blockNumber", []), 16)
    rows = []
    with cf.ThreadPoolExecutor(8) as ex:
        for r in ex.map(lambda b: certs(url, b), range(head - a.blocks, head)):
            rows += r
    first = {}
    for chain, number, origin_t, reactive_t in rows:
        k = (chain, number)
        if k not in first or reactive_t < first[k][0]:
            first[k] = (reactive_t, origin_t)
    by = collections.defaultdict(list)
    for (chain, _), (reactive_t, origin_t) in first.items():
        by[chain].append(reactive_t - origin_t)
    chains = []
    for chain, v in sorted(by.items(), key=lambda x: -len(x[1])):
        v.sort()
        chains.append({"chainId": chain, "name": NAMES.get(chain, str(chain)), "blocks": len(v), "min": v[0],
                       "median": statistics.median(v), "p90": v[int(0.9 * (len(v) - 1))], "max": v[-1]})
        c = chains[-1]
        print(f"{c['name']:<18} blocks {c['blocks']:>5}  min {c['min']}  median {c['median']}  "
              f"p90 {c['p90']}  max {c['max']} s")
    out = ROOT / "site" / "data" / "lag" / f"{a.network}.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps({
        "network": a.network, "reactiveBlocks": [head - a.blocks, head - 1],
        "note": "whole-second block clocks; small negative values mean the two chains' clocks differ by a second or two",
        "measuredAt": datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"), "chains": chains,
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
