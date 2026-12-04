#!/usr/bin/env python3
"""What watching a real protocol on Reactive mainnet would cost per day, from today's chains.

The Balancer family watches the Balancer V2 Vault's Swap event from every contract on every network Reactive mainnet
reads (`watchCode`): Balancer itself and every copy of its Vault. Every event the watcher is subscribed to is one
react() delivery it pays for, so a day's cost is a day's Swap events times the cost of one delivery. This script:

  1. counts the last 24 hours of Vault Swap events from every contract in site/data/copies-live.json (Balancer and
     the known copies) on Ethereum, Base, Arbitrum, Avalanche, BSC and HyperEVM (Unichain has none known);
  2. reads Reactive mainnet's gas price;
  3. takes the gas of an ordinary delivery measured on Lasna (site/data/cost.json, from evidence/cost.py) and prices
     it two ways: gas x price (lower bound) and Reactive's published fee, price x (gas + 100,000) (upper bound);
     the watcher's real reserve spend on Lasna fell between the two;
  4. converts with REACT's price from CoinGecko at the moment of the run.

  python3 evidence/mainnet_cost.py
Writes site/data/mainnet-cost.json.
"""
import datetime
import json
import pathlib
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
VAULT = "0xBA12222222228d8Ba445958a75a0704d566BF2C8"
SWAP = "0x2170c741c41531aec20e7c107c24eecfdd15e69c9bb0a8dd37b1840b9e0b207b"  # Swap(bytes32,address,address,uint256,uint256)
CHAINS = {  # rpc endpoints, log window in blocks the public RPC accepts
    "Ethereum": (["https://ethereum-rpc.publicnode.com", "https://eth.drpc.org"], 7200),
    "Base": (["https://mainnet.base.org", "https://base-rpc.publicnode.com"], 5000),
    "Arbitrum": (["https://arb1.arbitrum.io/rpc", "https://arbitrum-one-rpc.publicnode.com"], 20000),
    "Avalanche": (["https://avalanche-c-chain-rpc.publicnode.com", "https://api.avax.network/ext/bc/C/rpc"], 2000),
    "BSC": (["https://bsc-rpc.publicnode.com", "https://bsc-dataseed.bnbchain.org", "https://bsc.drpc.org",
             "https://bsc-dataseed1.binance.org"], 5000),
    "HyperEVM": (["https://rpc.hyperliquid.xyz/evm"], 1000),
}
PAUSE = {"https://rpc.hyperliquid.xyz/evm": 2.0, "https://bsc-rpc.publicnode.com": 0.8}  # strict public rate limits
REACTIVE_MAINNET = "https://mainnet-rpc.rnk.dev/"
PRICE_URL = "https://api.coingecko.com/api/v3/simple/price?ids=reactive-network&vs_currencies=usd&include_last_updated_at=true"
OVERHEAD = 100_000  # Reactive's published per-delivery gas overhead


def get(url, body=None):
    req = urllib.request.Request(url, body, {"Content-Type": "application/json", "User-Agent": "curl/8"})
    return json.load(urllib.request.urlopen(req, timeout=60))


def rpc(urls, method, params):
    last = None
    for attempt in range(10):  # public endpoints rate-limit in bursts; back off up to ~2.5 min
        for url in urls:
            try:
                out = get(url, json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode())
                if "error" in out:
                    last = out["error"]
                    continue
                return out["result"]
            except Exception as e:  # noqa: BLE001
                last = e
        time.sleep(2 + 5 * attempt)
    raise RuntimeError(f"{method}: {last}")


def block_time(urls, n):
    return int(rpc(urls, "eth_getBlockByNumber", [hex(n), False])["timestamp"], 16)


def day_of_swaps(urls, window, vaults):
    """Swap events of the given Vault contracts in the 24 hours up to the latest block, found by block timestamps."""
    head = int(rpc(urls, "eth_blockNumber", []), 16)
    end_t = block_time(urls, head)
    lo, hi = max(0, head - 10_000_000), head  # first block at or after end_t - 86400
    while lo < hi:
        mid = (lo + hi) // 2
        if block_time(urls, mid) < end_t - 86400:
            lo = mid + 1
        else:
            hi = mid
    start = lo
    count, pools, b = 0, set(), start
    while b <= head:
        e = min(b + window - 1, head)
        try:
            logs = rpc(urls, "eth_getLogs", [{"address": vaults, "topics": [SWAP], "fromBlock": hex(b), "toBlock": hex(e)}])
        except RuntimeError:
            if window > 500:
                window //= 2
                continue
            raise
        count += len(logs)
        pools.update(log["topics"][1] for log in logs)
        b = e + 1
        time.sleep(PAUSE.get(urls[0], 0.3))
    return {"fromBlock": start, "toBlock": head, "seconds": end_t - block_time(urls, start), "swaps": count,
            "pools": len(pools), "contracts": vaults}


def main():
    cost = json.loads((ROOT / "site" / "data" / "cost.json").read_text())
    gas = cost["reactDeliveries"]["ordinary"]["median"]
    gwei = int(rpc([REACTIVE_MAINNET], "eth_gasPrice", []), 16) / 1e9
    price = get(PRICE_URL)["reactive-network"]
    per_event = {"low": gas * gwei / 1e9, "high": (gas + OVERHEAD) * gwei / 1e9}

    live = json.loads((ROOT / "site" / "data" / "copies-live.json").read_text())["vaults"]
    chains = {}
    for name, (urls, window) in CHAINS.items():
        vaults = sorted({v["vault"] for v in live if v["chain"] == name and v["hasSwapLog"]})
        chains[name] = day_of_swaps(urls, window, vaults)
        print(name, chains[name], flush=True)
    events = sum(c["swaps"] for c in chains.values())
    react = {k: round(events * v, 2) for k, v in per_event.items()}
    usd = {k: round(v * price["usd"], 4) for k, v in react.items()}
    out = {
        "measuredAt": datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "watched": "Balancer V2 Vault Swap events from Balancer and the known copies of its Vault, " + ", ".join(chains)
                   + "; a copy nobody has listed yet adds its own events",
        "chains": chains,
        "eventsPerDay": events,
        "deliveryGas": gas,
        "reactiveMainnetGasPriceGwei": gwei,
        "reactPerEvent": {k: round(v, 5) for k, v in per_event.items()},
        "reactPerDay": react,
        "reactUsd": price["usd"],
        "reactUsdAt": datetime.datetime.fromtimestamp(price["last_updated_at"], datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "usdPerDay": usd,
        "note": "alarms are rare and add about 0.03 REACT each; exits are paid by each vault on its own chain",
    }
    (ROOT / "site" / "data" / "mainnet-cost.json").write_text(json.dumps(out, indent=1) + "\n")
    print(f"{events} events a day -> {react['low']}-{react['high']} REACT a day = ${usd['low']}-${usd['high']} a day")


if __name__ == "__main__":
    main()
