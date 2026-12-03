#!/usr/bin/env python3
"""What ELSEWHERE costs to run, read from the chains rather than estimated.

Watcher side (Reactive Lasna): every react() delivery is a transaction to the system contract whose input names the
watcher. We read each one from the watcher's deploy block to now, read its gas, and split ordinary events from
alarms (the receipt carries the watcher's Alarm log). The true cost is what actually left the watcher's reserve on
the system contract; gas x price and Reactive's published formula (gas price x (gas used + 100,000)) are shown
beside it as lower and upper bounds.

Vault side (Base Sepolia, Unichain Sepolia): every exit in site/data/races/*.json is a callback transaction; we read
its receipt (execution fee + L1 data fee).

  python3 evidence/cost.py
Writes site/data/cost.json.
"""
import concurrent.futures as cf
import datetime
import json
import pathlib
import statistics
import subprocess
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
LASNA = "https://lasna-rpc.rnk.dev/"
REACTIVE_MAINNET = "https://mainnet-rpc.rnk.dev/"
SYSTEM = "0x8888888888888888888888888888888888888888"
DELIVER = "0xcebbda8d"  # the system contract's react() delivery entry point, as seen in every watcher delivery
FEE_OVERHEAD_GAS = 100_000  # the per-transaction constant in Reactive's published fee formula
RPC = {"base": "https://sepolia.base.org", "unichain": "https://sepolia.unichain.org"}


def rpc(url, method, params):
    req = urllib.request.Request(url, data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
                                                       "params": params}).encode(),
                                 headers={"content-type": "application/json", "user-agent": "elsewhere-evidence"})
    for attempt in range(5):
        try:
            out = json.load(urllib.request.urlopen(req, timeout=30))
            if "result" in out:
                return out["result"]
        except Exception:
            pass
        if attempt == 4:
            raise RuntimeError(f"{method} failed on {url}")


def keccak(sig):
    return subprocess.run(["cast", "keccak", sig], capture_output=True, text=True, check=True).stdout.strip()


ALARM = keccak("Alarm(uint256,uint256,uint256,uint256,address,uint256)")
RESERVES = keccak("reserves(address)")[:10]


def reserve(watcher, block):
    return int(rpc(LASNA, "eth_call", [{"to": SYSTEM, "data": RESERVES + watcher[2:].lower().rjust(64, "0")},
                                       hex(block)]), 16)


def deliveries(watcher, block):
    b = rpc(LASNA, "eth_getBlockByNumber", [hex(block), True])
    out = []
    for tx in b["transactions"]:
        inp = tx["input"]
        if (tx["to"] or "").lower() == SYSTEM and inp.startswith(DELIVER) and inp[34:74] == watcher[2:].lower():
            r = rpc(LASNA, "eth_getTransactionReceipt", [tx["hash"]])
            gas, price = int(r["gasUsed"], 16), int(r["effectiveGasPrice"], 16)
            alarm = any(l["topics"] and l["topics"][0] == ALARM and l["address"].lower() == watcher.lower()
                        for l in r["logs"])
            out.append({"tx": tx["hash"], "block": block, "gas": gas, "price": price,
                        "fee": price * (gas + FEE_OVERHEAD_GAS), "alarm": alarm})
    return out


def exit_costs():
    rows = []
    for f in sorted((ROOT / "site" / "data" / "races").glob("*.json")):
        for run in json.loads(f.read_text()):
            for net, e in run.get("exits", {}).items():
                r = rpc(RPC[net], "eth_getTransactionReceipt", [e["tx"]])
                gas, price = int(r["gasUsed"], 16), int(r["effectiveGasPrice"], 16)
                l1 = int(r.get("l1Fee") or "0x0", 16)
                rows.append({"race": f.stem, "run": run["run"], "on": net, "tx": e["tx"], "pools": e["poolsPulled"],
                             "gas": gas, "wei": gas * price + l1})
    return rows


def summary(values):
    values = sorted(values)
    return {"count": len(values), "median": statistics.median(values), "max": values[-1]} if values else None


def main():
    watcher = json.loads((ROOT / "deployments" / "5318007.json").read_text())["watcher"]
    deploy = json.loads((ROOT / "broadcast" / "DeployWatcher.s.sol" / "5318007" / "run-latest.json").read_text())
    start = max(int(r["blockNumber"], 16) for r in deploy["receipts"])
    head = int(rpc(LASNA, "eth_blockNumber", []), 16)
    with cf.ThreadPoolExecutor(8) as ex:
        found = [d for ds in ex.map(lambda b: deliveries(watcher, b), range(start, head + 1)) for d in ds]

    ordinary = [d for d in found if not d["alarm"]]
    alarms = [d for d in found if d["alarm"]]
    charged = sum(d["fee"] for d in found)
    funded = reserve(watcher, start)
    left = reserve(watcher, head)
    exits = exit_costs()
    mainnet_price = int(rpc(REACTIVE_MAINNET, "eth_gasPrice", []), 16)

    def react(ds):
        s = summary([d["gas"] for d in ds])
        if s:
            s["formulaFeeMedian"] = statistics.median(d["fee"] for d in ds) / 1e18
            s["formulaOnMainnetAtTodaysPrice"] = mainnet_price * (s["median"] + FEE_OVERHEAD_GAS) / 1e18
        return s

    out = {
        "measuredAt": datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "watcher": watcher, "lasnaBlocks": [start, head],
        "reactiveMainnetGasPriceGwei": mainnet_price / 1e9,
        "reactDeliveries": {"ordinary": react(ordinary), "alarm": react(alarms)},
        "watcherReserve": {"funded": funded / 1e18, "left": left / 1e18, "spent": (funded - left) / 1e18,
                           "gasTimesPrice": sum(d["gas"] * d["price"] for d in found) / 1e18,
                           "publishedFormula": charged / 1e18,
                           "spentPerDrainCycle": (funded - left) / len(alarms) / 1e18 if alarms else None},
        "drainCycleNote": "one cycle = one drain, the alarm, both exits, and putting every vault back in its pools",
        "exits": {net: {**summary([e["gas"] for e in exits if e["on"] == net]),
                        "ethMedian": statistics.median(e["wei"] for e in exits if e["on"] == net) / 1e18}
                  for net in RPC if any(e["on"] == net for e in exits)},
        "exitTxs": exits,
        "units": "react fees in REACT (lREACT on Lasna); exit fees in ETH on the vault's chain",
    }
    path = ROOT / "site" / "data" / "cost.json"
    path.write_text(json.dumps(out, indent=2) + "\n")
    o, a = out["reactDeliveries"]["ordinary"], out["reactDeliveries"]["alarm"]
    print(f"deliveries: {len(ordinary)} ordinary, {len(alarms)} alarms")
    if o:
        print(f"ordinary react: median {o['median']:,} gas = at most {o["formulaFeeMedian"]:.4f} lREACT")
    if a:
        print(f"alarm react:    median {a['median']:,} gas = at most {a["formulaFeeMedian"]:.4f} lREACT")
    w = out["watcherReserve"]
    print(f"reserve: funded {w['funded']:.4f}, left {w['left']:.4f}, spent {w['spent']:.4f} "
          f"(gas x price {w['gasTimesPrice']:.4f}, published formula {w['publishedFormula']:.4f})")
    if w["spentPerDrainCycle"]:
        print(f"per drain cycle: {w['spentPerDrainCycle']:.4f} lREACT")
    for net, e in out["exits"].items():
        print(f"exit on {net}: median {e['median']:,} gas, {e['ethMedian']:.8f} ETH")


if __name__ == "__main__":
    main()
