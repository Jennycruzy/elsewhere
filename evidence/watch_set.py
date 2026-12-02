#!/usr/bin/env python3
"""Which pools must the watcher watch so the drain rule sees the attack? (Kyber, 22 Nov 2023)

Busy pools are not enough: on Ethereum four of the five pools the attacker hit had no swaps in the day before.
So the watch set is every pool the protocol's factory had created before the attack. This script lists them per
chain from the factory's PoolCreated events, checks that every pool matching the drain pattern in each first attack
tx is on that list, and reports the swaps each attack pool saw in the 24 h before.
Output: site/data/watch-set/kyber.json.

Usage: python3 evidence/watch_set.py
  Ethereum and Base factory logs come from Blockscout's free API, Arbitrum's from arb1.arbitrum.io; receipts and
  recent swaps from the endpoints in build_fixtures.py (set ALCHEMY_API_KEY or RPC_<CHAIN> for speed).
"""
import collections
import json
import pathlib
import sys
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from build_fixtures import ROOT, rpc  # noqa: E402
from incidents import BURN, INCIDENTS, MINT, SWAP  # noqa: E402

FACTORY = "0xc7a590291e07b9fe9e64b86c58fd8fc764308c4a"  # KyberSwap Elastic factory, same address on every chain
POOL_CREATED = "0x783cca1c0412dd0d695e784568c96da2e9c22ff989357a2e8b1d9b2b4e6b7118"
BLOCKSCOUT = {"eth": "eth.blockscout.com", "base": "base.blockscout.com"}


def created_blockscout(chain, to_block):
    url = (
        f"https://{BLOCKSCOUT[chain]}/api?module=logs&action=getLogs&address={FACTORY}"
        f"&topic0={POOL_CREATED}&fromBlock=0&toBlock={to_block}"
    )
    out = json.load(urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "curl/8"}), timeout=120))
    if out.get("status") != "1":
        raise RuntimeError(out)
    if len(out["result"]) >= 1000:
        raise RuntimeError("Blockscout page full; paginate")
    return out["result"]


def created_rpc(chain, to_block, step=10_000_000):
    logs, b = [], 0
    while b <= to_block:
        e = min(b + step - 1, to_block)
        logs += rpc(chain, "eth_getLogs", [{"fromBlock": hex(b), "toBlock": hex(e), "address": FACTORY, "topics": [POOL_CREATED]}])
        b = e + 1
    return logs


def pools_created(chain, to_block):
    try:
        logs = created_blockscout(chain, to_block) if chain in BLOCKSCOUT else created_rpc(chain, to_block)
    except Exception:  # noqa: BLE001  Blockscout may refuse automated clients; fall back to RPC in small steps
        logs = created_rpc(chain, to_block, step=10)
    return {("0x" + l["data"][-40:]).lower() for l in logs}


def swaps_before(chain, pools, block, blocks):
    """Swap events on each of `pools` in the `blocks` blocks before `block` (one address-list query per range)."""
    n = collections.Counter()
    b, step = block - blocks, 1_000_000
    while b < block:
        e = min(b + step - 1, block - 1)
        try:
            logs = rpc(chain, "eth_getLogs", [{"fromBlock": hex(b), "toBlock": hex(e), "address": pools, "topics": [SWAP]}])
        except RuntimeError:
            if step <= 10:
                raise
            step = max(10, step // 10)
            continue
        for l in logs:
            n[l["address"].lower()] += 1
        b = e + 1
    return n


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
        created = pools_created(chain, block - 1)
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
