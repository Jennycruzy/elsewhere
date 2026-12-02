#!/usr/bin/env python3
"""Which pools must the watcher watch so the drain rule sees the attack? (Kyber, 22 Nov 2023)

Busy pools are not enough: on Ethereum four of the five pools the attacker hit had no swaps in the day before.
So the watch set is every pool the protocol's factory had created before the attack. This script lists them per
chain from the factory's PoolCreated events, checks that every pool matching the drain pattern in each first attack
tx is on that list, and reports the swaps each attack pool saw in the 24 h before.
Output: site/data/watch-set/kyber.json.

Usage: python3 evidence/watch_set.py
  Historical logs come from free endpoints that serve them (Blockscout for Ethereum, Tenderly's public gateway for
  Base, arb1.arbitrum.io for Arbitrum); receipts and code lookups from the endpoints in build_fixtures.py, which
  need archive access for eth_getCode at old blocks (set ALCHEMY_API_KEY or RPC_<CHAIN>). Base takes ~4,000 calls.
"""
import collections
import json
import pathlib
import sys
import time
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from build_fixtures import ROOT, rpc  # noqa: E402
from incidents import BURN, INCIDENTS, MINT, SWAP  # noqa: E402

FACTORY = "0xc7a590291e07b9fe9e64b86c58fd8fc764308c4a"  # KyberSwap Elastic factory, same address on every chain
POOL_CREATED = "0x783cca1c0412dd0d695e784568c96da2e9c22ff989357a2e8b1d9b2b4e6b7118"

# Free endpoints that serve historical logs, and the widest range each accepts.
LOGS = {
    "eth": ("blockscout", "https://eth.blockscout.com/api"),
    "base": ("rpc", "https://base.gateway.tenderly.co", 1000),
    "arb": ("rpc", "https://arb1.arbitrum.io/rpc", 10_000_000),
}


def _get(url, body=None):
    req = urllib.request.Request(
        url, data=body, headers={"User-Agent": "curl/8", "Content-Type": "application/json"}
    )
    for attempt in range(5):
        try:
            return json.load(urllib.request.urlopen(req, timeout=120))
        except Exception:  # noqa: BLE001
            if attempt == 4:
                raise
            time.sleep(2 + 3 * attempt)


def get_logs(chain, address, topic0, lo, hi):
    """Every log of `address` with `topic0` in blocks lo..hi, from the chain's log endpoint."""
    kind, url, *rest = LOGS[chain]
    if kind == "blockscout":
        out = _get(f"{url}?module=logs&action=getLogs&address={address}&topic0={topic0}&fromBlock={lo}&toBlock={hi}")
        if out.get("status") != "1" and out.get("message") != "No logs found":
            raise RuntimeError(out)
        if len(out.get("result") or []) >= 1000:
            raise RuntimeError("Blockscout page full; narrow the range")
        return out.get("result") or []
    step, logs, b = rest[0], [], lo
    while b <= hi:
        e = min(b + step - 1, hi)
        body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "eth_getLogs",
                           "params": [{"fromBlock": hex(b), "toBlock": hex(e), "address": address, "topics": [topic0]}]})
        out = _get(url, body.encode())
        if "error" in out:
            raise RuntimeError(out["error"])
        logs += out["result"]
        b = e + 1
    return logs


def deployed_at(chain, address, before):
    lo, hi = 0, before
    while lo < hi:
        m = (lo + hi) // 2
        if len(rpc(chain, "eth_getCode", [address, hex(m)])) > 2:
            hi = m
        else:
            lo = m + 1
    return lo


def pools_created(chain, block):
    start = deployed_at(chain, FACTORY, block)
    return {("0x" + l["data"][-40:]).lower() for l in get_logs(chain, FACTORY, POOL_CREATED, start, block - 1)}


def swaps_before(chain, pools, block, blocks):
    return {p: len(get_logs(chain, p, SWAP, block - blocks, block - 1)) for p in pools}


BLOCKS_PER_DAY = {"eth": 7200, "base": 43200, "arb": 345600}


def main():
    out = {}
    for chain, tx in INCIDENTS["kyber-2023-11-22"]["firstAttackTx"].items():
        r = rpc(chain, "eth_getTransactionReceipt", [tx])
        block = int(r["blockNumber"], 16)
        per = collections.defaultdict(collections.Counter)
        for l in r["logs"]:
            if l["topics"] and l["topics"][0] in (SWAP, MINT, BURN):
                per[l["address"].lower()][l["topics"][0]] += 1
        hit = sorted(a for a, c in per.items() if c[MINT] >= 1 and c[BURN] >= 1 and c[SWAP] >= 2)
        created = pools_created(chain, block)
        missing = [a for a in hit if a not in created]
        swaps = swaps_before(chain, hit, block, BLOCKS_PER_DAY[chain])
        out[chain] = {
            "attackTx": tx,
            "block": block,
            "factoryPools": len(created),
            "subscriptions": 3 * len(created),
            "attackPoolsMatchingPattern": len(hit),
            "allOnFactoryList": not missing,
            "missing": missing,
            "attackPools": [
                {"pool": a, "swapsIn24hBefore": swaps[a]} for a in hit
            ],
        }
        quiet = sum(1 for p in out[chain]["attackPools"] if p["swapsIn24hBefore"] == 0)
        print(f"{chain}: {len(created)} factory pools, {len(hit)} attack pools, all listed: {not missing}, "
              f"{quiet} with no swaps in the 24 h before")
    path = ROOT / "site" / "data" / "watch-set" / "kyber.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(out, indent=1))


if __name__ == "__main__":
    main()
