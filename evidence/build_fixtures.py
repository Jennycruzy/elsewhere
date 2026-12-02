#!/usr/bin/env python3
"""Fetch the real mainnet transactions listed in fixture-txs.json and write the logs the watcher subscribes to
as Foundry test fixtures (test/fixtures/<set>.json).

Sets:
  kyber_attack     first attack tx of the KyberSwap Elastic attacker on Base, Ethereum, Arbitrum (22 Nov 2023)
  balancer_attack  first attack tx of the Balancer V2 attacker on Ethereum, Base, Arbitrum (3 Nov 2025)
  cl_normal        every normal-day tx in which one pool showed mint + burn + 2 swaps (the closest normal
                   traffic gets to the drain shape), 20 Nov 2023
  balancer_normal  the normal-day txs with the most Vault swaps on one pool, 27-29 Oct 2025
  crosscurve_attack  the first ExpressExecuted tx on Ethereum and on Arbitrum, 1 Feb 2026 (all receiver logs)
  crosscurve_normal  every other tx the CrossCurve receiver logged on Ethereum before the attack
  replay_*         every watched log of each attack tx with all topics and data, for the on-chain Replayer

Usage: python3 evidence/build_fixtures.py\n  Public RPCs by default; set ALCHEMY_API_KEY, or RPC_ETH / RPC_BASE / RPC_ARB / RPC_OP, for faster archive reads.
"""
import json
import os
import pathlib
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
CHAIN_ID = {"eth": 1, "base": 8453, "arb": 42161, "op": 10}
_ALCHEMY = os.environ.get("ALCHEMY_API_KEY")
_ALCHEMY_NET = {"eth": "eth-mainnet", "base": "base-mainnet", "arb": "arb-mainnet", "op": "opt-mainnet"}
_PUBLIC = {
    "eth": ["https://ethereum-rpc.publicnode.com", "https://eth.drpc.org"],
    "base": ["https://base.drpc.org", "https://mainnet.base.org"],
    "arb": ["https://arb1.arbitrum.io/rpc", "https://arbitrum.drpc.org"],
    "op": ["https://optimism.drpc.org", "https://mainnet.optimism.io"],
}
# Order: explicit RPC_<CHAIN> override, then Alchemy if a key is set, then public endpoints.
RPC = {
    c: ([os.environ[f"RPC_{c.upper()}"]] if os.environ.get(f"RPC_{c.upper()}") else [])
    + ([f"https://{_ALCHEMY_NET[c]}.g.alchemy.com/v2/{_ALCHEMY}"] if _ALCHEMY else [])
    + _PUBLIC[c]
    for c in _PUBLIC
}
CL = {
    "0xc42079f94a6350d7e6235f29174924f928cc2ac818eb64fed8004e115fbcca67",  # Swap
    "0x7a53080ba414158be7ec69b987b5fb7d07dee101fe85488f0853ae16239d0bde",  # Mint
    "0x0c396cd989a39f4459b5fa1aed6a9a8dcdbc45908acfd67e028cd568da98982c",  # Burn
}
VAULT_SWAP = "0x2170c741c41531aec20e7c107c24eecfdd15e69c9bb0a8dd37b1840b9e0b207b"
BALANCER_VAULT = "0xba12222222228d8ba445958a75a0704d566bf2c8"
CROSSCURVE_RECEIVER = "0xb2185950f5a0a46687ac331916508aada202e063"  # same address on Ethereum and Arbitrum
EXPRESS_EXECUTED = "0x6e18757e81c44a367109cbaa499add16f2ae7168aab9715c3cdc36b0f7ccce92"


def rpc(chain, method, params):
    """Call each endpoint in turn; an error or an empty result moves on to the next one."""
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    last = None
    for attempt in range(3):
        for url in RPC[chain]:
            try:
                req = urllib.request.Request(
                    url, data=body, headers={"Content-Type": "application/json", "User-Agent": "curl/8"}
                )
                out = json.load(urllib.request.urlopen(req, timeout=60))
                if out.get("error") or out.get("result") is None:
                    raise RuntimeError(out.get("error") or "empty result")
                return out["result"]
            except Exception as e:  # noqa: BLE001
                last = e
        time.sleep(2 + 3 * attempt)
    raise RuntimeError(f"{chain} {method} {params}: {last}")


def keep(set_name, log):
    t0 = log["topics"][0] if log["topics"] else ""
    if set_name.startswith("balancer"):
        return t0 == VAULT_SWAP and log["address"].lower() == BALANCER_VAULT
    if set_name.startswith("crosscurve"):
        return log["address"].lower() == CROSSCURVE_RECEIVER
    return t0 in CL


def main():
    txs = json.load(open(ROOT / "evidence" / "fixture-txs.json"))
    (ROOT / "test" / "fixtures").mkdir(parents=True, exist_ok=True)
    for set_name, items in txs.items():
        rows = {k: [] for k in ("chainId", "emitter", "topic0", "topic1", "txHash", "logIndex", "txIndex")}
        for i, (chain, tx) in enumerate(items):
            receipt = rpc(chain, "eth_getTransactionReceipt", [tx])
            for log in receipt["logs"]:
                if not keep(set_name, log):
                    continue
                topics = log["topics"] + ["0x" + "0" * 64] * 4
                rows["chainId"].append(CHAIN_ID[chain])
                rows["emitter"].append(log["address"])
                rows["topic0"].append(topics[0])
                rows["topic1"].append(topics[1])
                rows["txHash"].append(tx)
                rows["logIndex"].append(int(log["logIndex"], 16))
                rows["txIndex"].append(i)
        rows["txCount"] = len(items)
        path = ROOT / "test" / "fixtures" / f"{set_name}.json"
        path.write_text(json.dumps(rows, indent=0))
        print(f"{set_name}: {len(items)} txs, {len(rows['topic0'])} logs -> {path.relative_to(ROOT)}")
        if set_name.endswith("_attack"):
            write_replay(set_name, items)


def write_replay(set_name, items):
    """Full logs (every topic and the data) of each attack tx, in order, for the on-chain Replayer."""
    for chain, tx in items:
        receipt = rpc(chain, "eth_getTransactionReceipt", [tx])
        block = rpc(chain, "eth_getBlockByNumber", [receipt["blockNumber"], False])
        logs = [log for log in receipt["logs"] if keep(set_name, log)]
        rows = {
            "originChainId": CHAIN_ID[chain],
            "originTxHash": tx,
            "originTimestamp": int(block["timestamp"], 16),
            "origin": [log["address"] for log in logs],
            "topicCount": [len(log["topics"]) for log in logs],
            "topic0": [(log["topics"] + ["0x" + "0" * 64] * 4)[0] for log in logs],
            "topic1": [(log["topics"] + ["0x" + "0" * 64] * 4)[1] for log in logs],
            "topic2": [(log["topics"] + ["0x" + "0" * 64] * 4)[2] for log in logs],
            "topic3": [(log["topics"] + ["0x" + "0" * 64] * 4)[3] for log in logs],
            "data": [log["data"] for log in logs],
        }
        name = f"replay_{set_name.split('_')[0]}_{chain}.json"
        (ROOT / "test" / "fixtures" / name).write_text(json.dumps(rows, indent=0))
        print(f"  {name}: {len(logs)} logs")


if __name__ == "__main__":
    main()
