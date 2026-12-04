#!/usr/bin/env python3
"""What the mainnet deployment is doing right now, read from the chains. Python 3 only, no keys.

  python3 evidence/mainnet_live.py
Writes site/data/mainnet-live.json:

  watcher       the ElsewhereWatcher on Reactive mainnet: its live subscriptions as Reactive itself lists them
                (rnk_getFilters), how many of all code-wide subscriptions on Reactive mainnet are its, its prepaid
                balance now, what it has spent since it started watching and at what rate a day, and its Alarm logs
  read          the Balancer V2 Vault Swap events it has been sent since it started watching, counted on each origin
                network from every contract that carries the Vault's code (site/data/copies-live.json); each one is
                a react() delivery the watcher paid for and judged
  vaults        each vault on Base and Arbitrum: armed or not (callback reserve and debt on that network's Reactive
                proxy), the real Balancer position it holds (pool tokens, and that share of the pool's tokens), and
                its Exited logs
"""
import datetime
import json
import pathlib
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import mainnet_cost as mc  # noqa: E402  same public endpoints and log windows

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEP = ROOT / "deployments" / "mainnet"
SYSTEM = "0x8888888888888888888888888888888888888888"
ALARM = "0x07333f68679d1820a36b607875b3093fbf4d2941c5bf0d07308453397db708d1"
EXITED = "0x4ff94b654c8e442c1e10506fd57b6f0b98974ddb5473704be01fb8c0d55e3cc3"
NETS = {8453: ("Base", mc.CHAINS["Base"][0]), 42161: ("Arbitrum", mc.CHAINS["Arbitrum"][0])}
REACTIVE = [mc.REACTIVE_MAINNET]


def call(urls, to, data):
    return mc.rpc(urls, "eth_call", [{"to": to, "data": data}, "latest"])


def u(word):
    return int(word, 16)


def pad(a):
    return a.lower().removeprefix("0x").rjust(64, "0")


def first_block_at(urls, t):
    head = int(mc.rpc(urls, "eth_blockNumber", []), 16)
    lo, hi = max(0, head - 20_000_000), head
    while lo < hi:
        mid = (lo + hi) // 2
        if mc.block_time(urls, mid) < t:
            lo = mid + 1
        else:
            hi = mid
    return lo, head


def swaps_since(urls, window, contracts, t, prev=None):
    """Vault Swap events from these contracts from time t to the latest block. With the previous run's count for this
    network, only the blocks after it are read and added, so an hourly run stays as fast on day ten as on day one."""
    head = int(mc.rpc(urls, "eth_blockNumber", []), 16)
    if prev:
        start, count, b = prev["fromBlock"], prev["swaps"], prev["toBlock"] + 1
    else:
        start, head = first_block_at(urls, t)
        count, b = 0, start
    while b <= head:
        e = min(b + window - 1, head)
        try:
            logs = mc.rpc(urls, "eth_getLogs", [{"address": contracts, "topics": [mc.SWAP], "fromBlock": hex(b),
                                                 "toBlock": hex(e)}])
        except RuntimeError:
            if window > 500:
                window //= 2
                continue
            raise
        count += len(logs)
        b = e + 1
        time.sleep(mc.PAUSE.get(urls[0], 0.3))
    return {"fromBlock": start, "toBlock": head, "swaps": count}


def logs(urls, address, topic, frm):
    head = int(mc.rpc(urls, "eth_blockNumber", []), 16)
    out, b = [], frm
    while b <= head:
        e = min(b + 9_999, head)
        out += mc.rpc(urls, "eth_getLogs", [{"address": address, "topics": [topic], "fromBlock": hex(b), "toBlock": hex(e)}])
        b = e + 1
    return out


def run_json(script, chain):
    return json.loads((ROOT / "broadcast" / script / str(chain) / "run-latest.json").read_text())


def main():
    w = json.loads((DEP / "1597.json").read_text())["watcher"]
    deploy = run_json("DeployMainnetWatcher.s.sol", 1597)
    prepaid = sum(int(t["transaction"].get("value", "0x0"), 16) for t in deploy["transactions"]) / 1e18
    deploy_block = int(deploy["receipts"][0]["blockNumber"], 16)
    configured = run_json("ConfigureMainnetWatcher.s.sol", 1597)
    since_block = int(configured["receipts"][-1]["blockNumber"], 16)
    since = mc.block_time(REACTIVE, since_block)
    now = int(time.time())

    filters = mc.rpc(REACTIVE, "rnk_getFilters", [])["TopicFilters"]
    mine, code_wide, code_wide_owners, vault_code_owners = [], 0, set(), set()
    for f in filters:
        active = [c for c in f["Configs"] if c.get("Active")]
        if f["Topics"][0] == mc.SWAP and active:
            vault_code_owners.update(c["Contract"].lower() for c in active)
        if not f["Contract"] and active:
            code_wide += 1
            code_wide_owners.update(c["Contract"].lower() for c in active)
        if any(c["Contract"].lower() == w.lower() for c in active):
            mine.append({"chainId": f["ChainId"], "contract": f["Contract"] or "any", "topic0": f["Topics"][0]})
    reserve = cast_reserve(w)
    debt = cast_debt(w)
    spent = prepaid - reserve
    days = (now - since) / 86400
    alarms = logs(REACTIVE, w, ALARM, deploy_block)

    live = json.loads((ROOT / "site" / "data" / "copies-live.json").read_text())["vaults"]
    path = ROOT / "site" / "data" / "mainnet-live.json"
    old = json.loads(path.read_text()) if path.exists() else {}
    old_read = old.get("read", {}) if old.get("watchingSince") == datetime.datetime.fromtimestamp(
        since, datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ") else {}
    read = {}
    for name, (urls, window) in mc.CHAINS.items():
        contracts = sorted({v["vault"] for v in live if v["chain"] == name and v["hasSwapLog"]})
        read[name] = swaps_since(urls, window, contracts, since, old_read.get(name))
        print(name, read[name], flush=True)

    vaults = {}
    for chain, (name, urls) in NETS.items():
        d = json.loads((DEP / f"{chain}.json").read_text())
        v, proxy, bpt, pid = d["vault"], d["callbackProxy"], d["bpt"], d["poolId"]
        armed = u(call(urls, v, "0x" + sel("armed()"))) == 1
        res = u(call(urls, proxy, "0x" + sel("reserves(address)") + pad(v))) / 1e18
        vdebt = u(call(urls, proxy, "0x" + sel("debt(address)") + pad(v))) / 1e18
        held = u(call(urls, bpt, "0x" + sel("balanceOf(address)") + pad(v)))
        supply = u(call(urls, bpt, "0x" + sel("totalSupply()")))
        raw = call(urls, d["balancerVault"], "0x" + sel("getPoolTokens(bytes32)") + pid.removeprefix("0x"))[2:]
        words = [raw[i:i + 64] for i in range(0, len(raw), 64)]
        n = u(words[3])
        tokens = ["0x" + words[4 + i][-40:] for i in range(n)]
        bal_at = u(words[1]) // 32
        bals = [u(words[bal_at + 1 + i]) for i in range(n)]
        share = []
        for tok, b in zip(tokens, bals):
            dec = u(call(urls, tok, "0x" + sel("decimals()")))
            sym = bytes.fromhex(call(urls, tok, "0x" + sel("symbol()"))[2:][128:192]).rstrip(b"\0").decode(errors="replace")
            share.append({"token": tok, "symbol": sym, "amount": b * held / supply / 10**dec})
        exits = logs(urls, v, EXITED, int(run_json("DeployBalancerVault.s.sol", chain)["receipts"][0]["blockNumber"], 16))
        vaults[name] = {"address": v, "armed": armed, "callbackReserveETH": res, "debtETH": vdebt, "poolId": pid,
                        "pool": bpt, "poolTokens": held / 1e18, "share": share, "exits": len(exits)}

    out = {
        "measuredAt": datetime.datetime.fromtimestamp(now, datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "watchingSince": datetime.datetime.fromtimestamp(since, datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "hoursWatching": round((now - since) / 3600, 2),
        "watcher": {"address": w, "chainId": 1597, "subscriptions": mine, "codeWideSubscriptionsOnReactive": code_wide,
                    "contractsWithCodeWideSubscriptions": len(code_wide_owners),
                    "contractsReadingBalancerSwaps": sorted(vault_code_owners), "prepaidREACT": prepaid,
                    "reserveREACT": round(reserve, 4), "debtREACT": debt, "spentREACT": round(spent, 4),
                    "reactPerDay": round(spent / days, 2) if days > 0 else None,
                    "daysLeft": round(reserve / (spent / days), 1) if spent > 0 else None, "alarms": len(alarms)},
        "reactUsd": mc.get(mc.PRICE_URL)["reactive-network"]["usd"],
        "read": read,
        "swapsRead": sum(r["swaps"] for r in read.values()),
        "vaults": vaults,
    }
    path.write_text(json.dumps(out, indent=1) + "\n")
    print(json.dumps({k: out[k] for k in ("watchingSince", "hoursWatching", "swapsRead")}),
          json.dumps(out["watcher"]["reactPerDay"]), out["watcher"]["alarms"], "alarms")


SELECTORS = {  # keccak256 of each signature, first four bytes (cast sig)
    "armed()": "2f411093",
    "reserves(address)": "d66bd524",
    "debt(address)": "9b6c56ec",
    "debts(address)": "2ecd4e7d",
    "balanceOf(address)": "70a08231",
    "totalSupply()": "18160ddd",
    "getPoolTokens(bytes32)": "f94d4668",
    "decimals()": "313ce567",
    "symbol()": "95d89b41",
}


def sel(sig):
    return SELECTORS[sig]


def cast_reserve(w):
    return u(call(REACTIVE, SYSTEM, "0x" + sel("reserves(address)") + pad(w))) / 1e18


def cast_debt(w):
    return u(call(REACTIVE, SYSTEM, "0x" + sel("debts(address)") + pad(w))) / 1e18


if __name__ == "__main__":
    main()
