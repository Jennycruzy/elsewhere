#!/usr/bin/env python3
"""Check every number this repository shows against the chains themselves. Python 3 only, no keys, no installs.

  python3 evidence/verify.py              # everything
  python3 evidence/verify.py --only races # one part: deployments, races, controls or incidents

deployments  every address in deployments/*.json has code on its network
races        every live run in site/data/races/*.json: the origin tx succeeded in the recorded block, the watcher's
             Alarm on Reactive Lasna names that origin tx, each vault's Exited names it too, and every "seconds"
             figure equals exit block time minus origin block time (every "ms" figure, the same on the block grid)
controls     every live near miss (the drain's shape on too few pools): the tx succeeded, and no Alarm on Lasna
             and no Exited on either vault names it in the blocks the run read
incidents    every real attack tx in site/data/incidents/*.json exists on mainnet, sent by the attacker, in the
             recorded block, at the recorded time, with the recorded number of logs

Exit code 0 when every check passes. Public RPCs only; set RPC_<CHAIN> (e.g. RPC_ETHEREUM) to use your own.
"""
import argparse
import json
import os
import pathlib
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent

# keccak256 of the event signatures, as emitted by src/ElsewhereVault.sol and src/ElsewhereWatcher.sol
EXITED = "0x4ff94b654c8e442c1e10506fd57b6f0b98974ddb5473704be01fb8c0d55e3cc3"  # Exited(uint256,uint256,uint256,uint256,uint256)
ALARM = "0x07333f68679d1820a36b607875b3093fbf4d2941c5bf0d07308453397db708d1"  # Alarm(uint256,uint256,uint256,uint256,address,uint256)

RPCS = {
    84532: ("BASE_SEPOLIA", ["https://sepolia.base.org", "https://base-sepolia-rpc.publicnode.com"]),
    1301: ("UNICHAIN_SEPOLIA", ["https://sepolia.unichain.org", "https://unichain-sepolia-rpc.publicnode.com"]),
    5318007: ("LASNA", ["https://lasna-rpc.rnk.dev/"]),
    1: ("ETHEREUM", ["https://ethereum-rpc.publicnode.com", "https://eth.drpc.org"]),
    8453: ("BASE", ["https://mainnet.base.org", "https://base.drpc.org"]),
    42161: ("ARBITRUM", ["https://arb1.arbitrum.io/rpc", "https://arbitrum-one-rpc.publicnode.com"]),
    10: ("OPTIMISM", ["https://mainnet.optimism.io", "https://optimism-rpc.publicnode.com"]),
}
NET_IDS = {"base": 84532, "unichain": 1301}


def urls(chain_id):
    env, defaults = RPCS[chain_id]
    own = os.environ.get(f"RPC_{env}")
    return [own] if own else defaults


def rpc(chain_id, method, params, want=True):
    """Call each RPC in turn, retrying; a load-balanced backend can answer null for data another backend has."""
    last = None
    for attempt in range(4):
        for url in urls(chain_id):
            try:
                body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
                req = urllib.request.Request(url, body, {"Content-Type": "application/json", "User-Agent": "curl/8"})
                out = json.load(urllib.request.urlopen(req, timeout=30))
                if "error" in out:
                    last = out["error"]
                    continue
                if out["result"] or not want:
                    return out["result"]
            except Exception as e:  # noqa: BLE001
                last = e
        time.sleep(1 + attempt)
    if want:
        raise RuntimeError(f"chain {chain_id}: {method} {params[0] if params else ''} gave nothing ({last})")
    return None


_times = {}


def block_time(chain_id, number):
    key = (chain_id, number)
    if key not in _times:
        _times[key] = int(rpc(chain_id, "eth_getBlockByNumber", [hex(number), False])["timestamp"], 16)
    return _times[key]


# Chains whose blocks sit on a fixed grid, in ms per block. Base Sepolia makes exactly five blocks a second under
# whole-second timestamps, Unichain Sepolia exactly one (measured: evidence/add_ms.py --grid). Reactive Lasna's
# spacing varies, so its times stay in whole seconds.
GRID_MS = {84532: 200, 1301: 1000}


def block_ms(chain_id, number):
    """A block's slot time in ms: its timestamp plus one grid step for every earlier block with the same timestamp."""
    step = GRID_MS[chain_id]
    ts = block_time(chain_id, number)
    k = 0
    while k < 1000 // step - 1 and block_time(chain_id, number - k - 1) == ts:
        k += 1
    return ts * 1000 + k * step


def receipt(t, chain_id, tx, tag):
    """The receipt, or None after recording a failure: a hash that is not on chain is a failed check, not a crash."""
    try:
        return rpc(chain_id, "eth_getTransactionReceipt", [tx])
    except RuntimeError:
        t.check(False, f"{tag}: tx {tx} not found on chain {chain_id}")
        return None


def word(data, i):
    return int(data[2 + 64 * i: 2 + 64 * (i + 1)], 16)


class Tally:
    def __init__(self):
        self.ok = 0
        self.failed = []

    def check(self, cond, what):
        if cond:
            self.ok += 1
        else:
            self.failed.append(what)
            print(f"  FAIL {what}")


def addresses(obj):
    if isinstance(obj, str) and obj.startswith("0x") and len(obj) == 42:
        yield obj
    elif isinstance(obj, list):
        for x in obj:
            yield from addresses(x)
    elif isinstance(obj, dict):
        for x in obj.values():
            yield from addresses(x)


def verify_deployments(t):
    for path in sorted((ROOT / "deployments").glob("*.json")):
        dep = json.loads(path.read_text())
        chain_id = int(path.stem)
        found = sorted(set(addresses(dep)))
        for a in found:
            code = rpc(chain_id, "eth_getCode", [a, "latest"], want=False) or "0x"
            t.check(len(code) > 2, f"deployments/{path.name}: no code at {a}")
        print(f"deployments/{path.name}: {len(found)} addresses checked")


def verify_races(t):
    watcher = json.loads((ROOT / "deployments" / "5318007.json").read_text())["watcher"].lower()
    vaults = {n: json.loads((ROOT / "deployments" / f"{c}.json").read_text())["vault"].lower()
              for n, c in NET_IDS.items()}
    for path in sorted((ROOT / "site" / "data" / "races").glob("*.json")):
        if path.stem == "index":
            continue
        rows = json.loads(path.read_text())
        before = len(t.failed)
        for row in rows:
            tag = f"{path.name} run {row.get('run')}"
            origin = NET_IDS[row["on"]]
            tx = row["originTx"]
            r = receipt(t, origin, tx, f"{tag} origin")
            if r is None:
                continue
            t.check(r["status"] == "0x1", f"{tag}: origin tx {tx} did not succeed")
            t.check(int(r["blockNumber"], 16) == row["originBlock"], f"{tag}: origin block differs")
            t0 = block_time(origin, row["originBlock"])
            t.check(t0 == row["originTime"], f"{tag}: origin time differs")

            a = receipt(t, 5318007, row["alarm"]["tx"], f"{tag} alarm") if row.get("alarm") else None
            if a:
                hit = [lg for lg in a["logs"] if lg["address"].lower() == watcher and lg["topics"][0] == ALARM
                       and word(lg["data"], 0) == int(tx, 16) and int(lg["topics"][3], 16) == origin]
                t.check(bool(hit), f"{tag}: Lasna tx {row['alarm']['tx']} has no Alarm for {tx}")
                secs = block_time(5318007, int(a["blockNumber"], 16)) - t0
                t.check(secs == row["alarm"]["seconds"], f"{tag}: alarm seconds {row['alarm']['seconds']} != {secs}")
            elif not row.get("alarm"):
                t.check(not row.get("complete"), f"{tag}: marked complete without an alarm")

            for name, ex in row.get("exits", {}).items():
                cid = NET_IDS[name]
                e = receipt(t, cid, ex["tx"], f"{tag} {name} exit")
                if e is None:
                    continue
                hit = [lg for lg in e["logs"] if lg["address"].lower() == vaults[name] and lg["topics"][0] == EXITED
                       and word(lg["data"], 1) == int(tx, 16) and word(lg["data"], 0) == origin]
                t.check(bool(hit), f"{tag}: {name} tx {ex['tx']} has no Exited for {tx}")
                if hit:
                    t.check(word(hit[0]["data"], 2) == ex["poolsPulled"], f"{tag}: {name} poolsPulled differs")
                secs = block_time(cid, int(e["blockNumber"], 16)) - t0
                t.check(secs == ex["seconds"], f"{tag}: {name} exit seconds {ex['seconds']} != {secs}")
                if "ms" in ex:
                    ms = block_ms(cid, int(e["blockNumber"], 16)) - block_ms(origin, row["originBlock"])
                    t.check(ms == ex["ms"], f"{tag}: {name} exit ms {ex['ms']} != {ms}")
        print(f"site/data/races/{path.name}: {len(rows)} runs, {len(t.failed) - before} failures")


def logs_between(chain_id, address, topic0, frm, to, span):
    out, b = [], frm
    while b <= to:
        e = min(b + span - 1, to)
        got = rpc(chain_id, "eth_getLogs", [{"address": address, "topics": [topic0], "fromBlock": hex(b),
                                              "toBlock": hex(e)}], want=False)
        if got is None:  # every endpoint failed: never let an unread range pass as an empty one
            raise RuntimeError(f"chain {chain_id}: could not read logs {b}-{e}")
        out += got
        b = e + 1
    return out


def verify_controls(t):
    """Near misses: each tx succeeded, and no Alarm or Exited names it anywhere in the blocks the run read."""
    path = ROOT / "site" / "data" / "controls" / "near-miss.json"
    if not path.exists():
        return
    watcher = json.loads((ROOT / "deployments" / "5318007.json").read_text())["watcher"]
    vaults = {n: json.loads((ROOT / "deployments" / f"{c}.json").read_text())["vault"] for n, c in NET_IDS.items()}
    rows = json.loads(path.read_text())
    before = len(t.failed)
    for row in rows:
        tag = f"near-miss.json run {row['run']}"
        r = receipt(t, NET_IDS[row["on"]], row["originTx"], tag)
        if r is None:
            continue
        t.check(r["status"] == "0x1", f"{tag}: tx did not succeed")
        tx = int(row["originTx"], 16)
        try:
            check_near_miss(t, tag, row, tx, watcher, vaults)
        except RuntimeError as e:
            t.check(False, f"{tag}: {e}")
    quiet = sum(r["quiet"] for r in rows)
    print(f"site/data/controls/near-miss.json: {len(rows)} near misses ({quiet} quiet), {len(t.failed) - before} failures")


def check_near_miss(t, tag, row, tx, watcher, vaults):
    """The chain must agree with the file: an Alarm or Exited names the near miss only where the file says so."""
    alarms = logs_between(5318007, watcher, ALARM, row["readFrom"]["alarm"], row["readTo"]["alarm"], 1000)
    named = any(word(lg["data"], 0) == tx for lg in alarms)
    t.check(named == row["alarm"], f"{tag}: file says alarm={row['alarm']}, chain says {named}")
    for name, cid in NET_IDS.items():
        exits = logs_between(cid, vaults[name], EXITED, row["readFrom"][name], row["readTo"][name], 100)
        named = any(word(lg["data"], 1) == tx for lg in exits)
        t.check(named == (name in row["exits"]), f"{tag}: {name} exit file/chain disagree")


def verify_incidents(t):
    for path in sorted((ROOT / "site" / "data" / "incidents").glob("*.json")):
        inc = json.loads(path.read_text())
        if "alarm" not in inc:
            continue  # quiet-period summaries, not single transactions
        before = len(t.failed)
        events = [inc["alarm"]] + inc.get("arrivals", [])
        for ev in events:
            tag = f"{path.name} {ev['chain']}"
            r = receipt(t, ev["chainId"], ev["tx"], tag)
            if r is None:
                continue
            t.check(r["from"].lower() == ev["from"].lower(), f"{tag}: sender differs")
            t.check(int(r["blockNumber"], 16) == ev["block"], f"{tag}: block differs")
            t.check(block_time(ev["chainId"], ev["block"]) == ev["timestamp"], f"{tag}: time differs")
            if "logs" in ev:
                t.check(len(r["logs"]) == ev["logs"], f"{tag}: {len(r['logs'])} logs, file says {ev['logs']}")
            t.check(ev["timestamp"] - inc["alarm"]["timestamp"] == ev["secondsAfterAlarm"], f"{tag}: gap differs")
        print(f"site/data/incidents/{path.name}: {len(events)} transactions, {len(t.failed) - before} failures")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--only", choices=["deployments", "races", "controls", "incidents"])
    a = ap.parse_args()
    t = Tally()
    parts = {"deployments": verify_deployments, "races": verify_races, "controls": verify_controls,
             "incidents": verify_incidents}
    for name, fn in parts.items():
        if a.only in (None, name):
            fn(t)
    print(f"\n{t.ok} checks passed, {len(t.failed)} failed")
    if a.only is None:  # a full run is the one the site and README quote
        out = {"checkedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "passed": t.ok,
               "failed": len(t.failed), "parts": list(parts)}
        (ROOT / "site" / "data" / "verify.json").write_text(json.dumps(out, indent=1) + "\n")
    raise SystemExit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
