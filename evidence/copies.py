"""Copies of the Balancer V2 Vault, run by other teams, on 3 Nov 2025.

The Balancer V2 attack did not stop at Balancer. Copies of the same Vault code on Sonic (Beets) and Berachain (BEX)
were drained the same morning, by wallets other than the Ethereum attacker, and on Sonic again two hours later.

This script reads every Vault `Swap` log those two copies emitted from 07:40 to 12:40 UTC that day, from public RPCs
(no key), and writes:
  test/fixtures/copies_window.json         every log, in the format of the other fixtures, and the drain txs
                                           (forge replays it)
  site/data/incidents/copies-2025-11-03.json  each transaction the rule fires on: chain, time, sender, swaps
  test/fixtures/replay_bex_berachain.json, replay_beets_sonic.json  two of the drains, every log, for the Replayer

It also checks, on chain, which live contracts on the networks Reactive serves carry the same `Swap` log in their
code (Balancer itself and copies run by other teams), and writes site/data/copies-live.json.

Run: python3 evidence/copies.py   (Python 3.10+, stdlib only)
"""

import json
import time
import urllib.request
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VAULT_SWAP = "0x2170c741c41531aec20e7c107c24eecfdd15e69c9bb0a8dd37b1840b9e0b207b"
MIN_SWAPS = 20  # the watcher's Balancer rule: 20 swaps on one poolId in one tx
ETH_ALARM = 1762156007  # first alarm on Ethereum, block 23717397 (site/data/incidents/balancer-2025-11-03.json)

# 07:40 -> 12:40 UTC, 3 Nov 2025 (found with `cast find-block 1762155600` / `1762173600`).
WINDOW = {
    "sonic": {"chainId": 146, "team": "Beets", "rpc": ["https://rpc.soniclabs.com"],
              "vault": "0xBA12222222228d8Ba445958a75a0704d566BF2C8", "from": 53332305, "to": 53374991},
    "berachain": {"chainId": 80094, "team": "BEX", "rpc": ["https://rpc.berachain.com"],
                  "vault": "0x4Be03f781C497A489E3cB0287833452cA9B9E80B", "from": 12623482, "to": 12627746},
}

# Live Vault contracts on networks Reactive serves (addresses from DefiLlama's Balancer registry,
# registries/balancer.js). Each is checked on chain for the `Swap` log in its code.
LIVE = [
    ("Balancer V2", "Ethereum", 1, "0xBA12222222228d8Ba445958a75a0704d566BF2C8", "https://ethereum-rpc.publicnode.com"),
    ("Balancer V2", "Base", 8453, "0xBA12222222228d8Ba445958a75a0704d566BF2C8", "https://base-rpc.publicnode.com"),
    ("Balancer V2", "Arbitrum", 42161, "0xBA12222222228d8Ba445958a75a0704d566BF2C8", "https://arb1.arbitrum.io/rpc"),
    ("Balancer V2", "Avalanche", 43114, "0xBA12222222228d8Ba445958a75a0704d566BF2C8",
     "https://avalanche-c-chain-rpc.publicnode.com"),
    ("Sobal", "Base", 8453, "0x7122e35ceC2eED4A989D9b0A71998534A203972C", "https://base-rpc.publicnode.com"),
    ("Swaap V2", "Ethereum", 1, "0xd315a9c38ec871068fec378e4ce78af528c76293", "https://ethereum-rpc.publicnode.com"),
    ("Swaap V2", "Arbitrum", 42161, "0xd315a9c38ec871068fec378e4ce78af528c76293", "https://arb1.arbitrum.io/rpc"),
    ("Swaap V2", "Base", 8453, "0x03c01acae3d0173a93d819efdc832c7c4f153b06", "https://base-rpc.publicnode.com"),
    ("Swaap V2", "BSC", 56, "0x03c01acae3d0173a93d819efdc832c7c4f153b06", "https://bsc-rpc.publicnode.com"),
    ("Aequinox", "BSC", 56, "0xee1c8dbfbf958484c6a4571f5fb7b99b74a54aa7", "https://bsc-rpc.publicnode.com"),
    ("Embr", "Avalanche", 43114, "0xad68ea482860cd7077a5d0684313dd3a9bc70fbb",
     "https://avalanche-c-chain-rpc.publicnode.com"),
    ("Ducata", "Arbitrum", 42161, "0x25898DEe0634106C2FcBB51B3DB5b14aA1c238a4", "https://arb1.arbitrum.io/rpc"),
    ("Gaming DEX", "HyperEVM", 999, "0x2c0b37305F77309D0BD04fa75848DA2cBb5C4B90", "https://rpc.hyperliquid.xyz/evm"),
]


def rpc(urls, method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    last = None
    for attempt in range(4):
        for url in urls:
            try:
                req = urllib.request.Request(url, data=body,
                                             headers={"Content-Type": "application/json", "User-Agent": "curl/8"})
                out = json.load(urllib.request.urlopen(req, timeout=90))
                if out.get("error") or out.get("result") is None:
                    raise RuntimeError(out.get("error") or "empty result")
                return out["result"]
            except Exception as e:  # noqa: BLE001
                last = e
        time.sleep(2 + 3 * attempt)
    raise RuntimeError(f"{method}: {last}")


def window_logs(w):
    logs, step = [], 5000
    for start in range(w["from"], w["to"] + 1, step):
        end = min(start + step - 1, w["to"])
        logs += rpc(w["rpc"], "eth_getLogs", [{"address": w["vault"], "topics": [VAULT_SWAP],
                                               "fromBlock": hex(start), "toBlock": hex(end)}])
    logs.sort(key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16)))
    return logs


def main():
    rows = {k: [] for k in ("chainId", "emitter", "topic0", "topic1", "txHash", "logIndex", "txIndex")}
    fires, txs_seen, peak_quiet = [], set(), {}
    for name, w in WINDOW.items():
        logs = window_logs(w)
        per_tx = defaultdict(Counter)
        block_of = {}
        for l in logs:
            per_tx[l["transactionHash"]][l["topics"][1]] += 1
            block_of[l["transactionHash"]] = int(l["blockNumber"], 16)
            if l["transactionHash"] not in txs_seen:
                txs_seen.add(l["transactionHash"])
            rows["chainId"].append(w["chainId"])
            rows["emitter"].append(l["address"])
            rows["topic0"].append(l["topics"][0])
            rows["topic1"].append(l["topics"][1])
            rows["txHash"].append(l["transactionHash"])
            rows["logIndex"].append(int(l["logIndex"], 16))
            rows["txIndex"].append(len(txs_seen) - 1)
        quiet = [max(c.values()) for c in per_tx.values() if max(c.values()) < MIN_SWAPS]
        peak_quiet[name] = max(quiet) if quiet else 0
        for tx, c in per_tx.items():
            top = max(c.values())
            if top < MIN_SWAPS:
                continue
            ts = int(rpc(w["rpc"], "eth_getBlockByNumber", [hex(block_of[tx]), False])["timestamp"], 16)
            sender = rpc(w["rpc"], "eth_getTransactionByHash", [tx])["from"]
            fires.append({"chain": name, "chainId": w["chainId"], "team": w["team"], "vault": w["vault"], "tx": tx,
                          "block": block_of[tx], "timestamp": ts,
                          "utc": datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%d %H:%M:%S"),
                          "secondsAfterEthereumAlarm": ts - ETH_ALARM, "from": sender.lower(),
                          "maxSwapsOnOnePool": top})
        print(f"{name}: {len(per_tx)} txs, {len(logs)} Swap logs, rule fires on "
              f"{sum(1 for f in fires if f['chain'] == name)}, busiest ordinary tx {peak_quiet[name]} swaps")
    rows["txCount"] = len(txs_seen)
    fires.sort(key=lambda f: f["timestamp"])
    rows["fires"] = [f["tx"] for f in fires]  # what the forge test expects the watcher to fire on
    (ROOT / "test" / "fixtures" / "copies_window.json").write_text(json.dumps(rows, indent=0))

    eth_attacker = json.loads((ROOT / "site/data/incidents/balancer-2025-11-03.json").read_text())["attacker"]
    out = {
        "incident": "balancer-copies-2025-11-03",
        "what": "Copies of the Balancer V2 Vault run by other teams, drained after the Ethereum attack",
        "window": "2025-11-03 07:40 to 12:40 UTC",
        "rule": f"{MIN_SWAPS} Vault Swap events on one poolId in one tx",
        "ethereumAlarm": ETH_ALARM,
        "ethereumAttacker": eth_attacker,
        "transactions": len(txs_seen),
        "busiestOrdinaryTx": peak_quiet,
        "fires": fires,
        "senders": sorted({f["from"] for f in fires}),
        "sendersOtherThanEthereumAttacker": sorted({f["from"] for f in fires} - {eth_attacker.lower()}),
    }
    (ROOT / "site/data/incidents/copies-2025-11-03.json").write_text(json.dumps(out, indent=1))
    print(f"fires {len(fires)}, senders {len(out['senders'])}, "
          f"other than the Ethereum attacker {len(out['sendersOtherThanEthereumAttacker'])}")

    # Two of the drains, every Swap log with all topics and data, for the on-chain Replayer on the test networks:
    # the first one on Berachain (a wallet other than the Ethereum attacker, 66 s after Ethereum) and the first
    # copycat on Sonic, two hours later from yet another wallet.
    bera = next(f for f in fires if f["chain"] == "berachain")
    sonic_late = next(f for f in fires if f["chain"] == "sonic" and f["from"] != eth_attacker.lower())
    for name, f in (("replay_bex_berachain", bera), ("replay_beets_sonic", sonic_late)):
        w = WINDOW[f["chain"]]
        receipt = rpc(w["rpc"], "eth_getTransactionReceipt", [f["tx"]])
        logs = [l for l in receipt["logs"] if l["topics"] and l["topics"][0] == VAULT_SWAP
                and l["address"].lower() == w["vault"].lower()]
        pad = lambda l: (l["topics"] + ["0x" + "0" * 64] * 4)  # noqa: E731
        (ROOT / "test" / "fixtures" / f"{name}.json").write_text(json.dumps({
            "originChainId": w["chainId"], "originTxHash": f["tx"], "originTimestamp": f["timestamp"],
            "origin": [l["address"] for l in logs], "topicCount": [len(l["topics"]) for l in logs],
            "topic0": [pad(l)[0] for l in logs], "topic1": [pad(l)[1] for l in logs],
            "topic2": [pad(l)[2] for l in logs], "topic3": [pad(l)[3] for l in logs],
            "data": [l["data"] for l in logs]}, indent=0))
        print(f"{name}: {len(logs)} logs, {f['utc']} UTC, from {f['from']}")

    live = []
    for team, chain, cid, addr, url in LIVE:
        code = rpc([url], "eth_getCode", [addr, "latest"])
        live.append({"team": team, "chain": chain, "chainId": cid, "vault": addr, "codeBytes": (len(code) - 2) // 2,
                     "hasSwapLog": VAULT_SWAP[2:] in code.lower()})
    (ROOT / "site/data/copies-live.json").write_text(json.dumps(
        {"checkedAt": datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC"), "topic0": VAULT_SWAP,
         "vaults": live}, indent=1))
    print(f"live: {sum(v['hasSwapLog'] for v in live)}/{len(live)} contracts carry the Balancer Swap log")


if __name__ == "__main__":
    main()
