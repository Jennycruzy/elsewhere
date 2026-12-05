#!/usr/bin/env python3
"""Check every number this repository shows against the chains themselves. Python 3 only, no keys, no installs.

  python3 evidence/verify.py              # everything
  python3 evidence/verify.py --only races # one part: deployments, races, controls, incidents, copies, curve, mainnet, in_reach or twin

deployments  every address in deployments/*.json has code on its network
races        every live run in site/data/races/*.json: the origin tx succeeded in the recorded block, the watcher's
             Alarm on Reactive Lasna names that origin tx, each vault's Exited names it too, and every "seconds"
             figure equals exit block time minus origin block time (every "ms" figure, the same on the block grid);
             for runs with a guard exit, the guard's Exited names the drain, and every recorded pull is a Pulled log
             paying that holder that amount, with the tokens transferred to that holder in the same tx
controls     every live near miss (the drain's shape on too few pools): the tx succeeded, and no Alarm on Lasna
             and no Exited on either vault names it in the blocks the run read
incidents    every real attack tx in site/data/incidents/*.json exists on mainnet, sent by the attacker, in the
             recorded block, at the recorded time, with the recorded number of logs
copies       copies of the Balancer V2 Vault run by other teams: each real drain in
             site/data/incidents/copies-2025-11-03.json is on Sonic or Berachain, from the recorded wallet, at the
             recorded time, with at least 20 Vault Swap logs on one pool; each contract in site/data/copies-live.json
             carries the Swap log in its code today; and for each copies live run (site/data/races/copies-*.json),
             the watcher that lists addresses (deployments/5318007.json) raised no Alarm for that drain
curve        the four Curve drains of 30 Jul 2023 in site/data/incidents/curve-2023-07-30.json: each tx is on
             Ethereum, from the recorded wallet, in the recorded block, at the recorded time and gap; and the value per
             share read from the pool's own AddLiquidity logs in that tx (invariant / LP supply) falls by the recorded
             amount, over the 10% line for the three pools whose log carries it
mainnet      the mainnet deployment in site/data/mainnet-live.json: the watcher's subscriptions are active in Reactive
             mainnet's own list (rnk_getFilters), its Alarm logs and prepaid balance match, and each vault on Base and
             Arbitrum is armed as recorded and holds the recorded Balancer pool tokens
in_reach     every block of drains after the first alarm in site/data/in-reach.json: each tx succeeded in that block,
             at the recorded time, and the victims' balances just before and just after the block (CrossCurve: the
             tokens paid to the sender), read again, give the recorded amount of every token taken
twin         the two-depositor replay in site/data/twin/base.json: each of the 13 Base drains test/TwinBaseFork.t.sol
             re-executes succeeded on Base in chain order (the first three from the attacker), 88 s after the
             Ethereum alarm block; each pool's real balances after the drain equal the ones the test asserts, under
             0.01% of what it held; each side's total is the sum of its pools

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
    1597: ("REACTIVE", ["https://mainnet-rpc.rnk.dev/"]),
    1: ("ETHEREUM", ["https://ethereum-rpc.publicnode.com", "https://eth.drpc.org", "https://rpc.mevblocker.io"]),
    8453: ("BASE", ["https://mainnet.base.org", "https://base.drpc.org", "https://base-mainnet.public.blastapi.io"]),
    42161: ("ARBITRUM", ["https://arb1.arbitrum.io/rpc", "https://arbitrum-one-rpc.publicnode.com"]),
    10: ("OPTIMISM", ["https://mainnet.optimism.io", "https://optimism-rpc.publicnode.com"]),
    146: ("SONIC", ["https://rpc.soniclabs.com"]),
    80094: ("BERACHAIN", ["https://rpc.berachain.com"]),
    43114: ("AVALANCHE", ["https://avalanche-c-chain-rpc.publicnode.com", "https://api.avax.network/ext/bc/C/rpc"]),
    56: ("BSC", ["https://bsc-rpc.publicnode.com", "https://bsc-dataseed.bnbchain.org"]),
    999: ("HYPEREVM", ["https://rpc.hyperliquid.xyz/evm"]),
}
VAULT_SWAP = "0x2170c741c41531aec20e7c107c24eecfdd15e69c9bb0a8dd37b1840b9e0b207b"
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
    sets = [ROOT / "deployments", ROOT / "deployments" / "copies", ROOT / "deployments" / "curve",
            ROOT / "deployments" / "mainnet"]
    for path in [p for d in sets for p in sorted(d.glob("*.json"))]:
        dep = json.loads(path.read_text())
        chain_id = int(path.stem)
        if chain_id not in (5318007, 1597):
            dep = {k: v for k, v in dep.items() if k != "watcher"}  # the watcher lives on Reactive, not this network
        found = sorted(set(addresses(dep)))
        for a in found:
            code = rpc(chain_id, "eth_getCode", [a, "latest"], want=False) or "0x"
            t.check(len(code) > 2, f"{path.relative_to(ROOT)}: no code at {a}")
        print(f"{path.relative_to(ROOT)}: {len(found)} addresses checked")


def deployed(sub=""):
    """(watcher, {network: vault}) of the main deployment, or of deployments/<sub>/."""
    d = ROOT / "deployments" / sub
    return (json.loads((d / "5318007.json").read_text())["watcher"].lower(),
            {n: json.loads((d / f"{c}.json").read_text())["vault"].lower() for n, c in NET_IDS.items()})


def verify_races(t):
    main = [(p, "") for p in sorted((ROOT / "site" / "data" / "races").glob("*.json"))]
    sets = [(p, sub) for sub in ("copies", "curve") for p in sorted((ROOT / "site" / "data" / sub / "races").glob("*.json"))]
    for path, sub in main + sets:
        if path.stem == "index":
            continue
        # copies and curve runs belong to their own set (deployments/<set>/): its own watcher and vaults
        watcher, vaults = deployed(sub)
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
            for name, g in (row.get("guard") or {}).items():
                verify_guard_exit(t, tag, name, g, tx, origin, t0, sub)
        print(f"{path.relative_to(ROOT)}: {len(rows)} runs, {len(t.failed) - before} failures")


PULLED = "0x6f0456cb06edc90a8efdf3aab0cda4596a1497fee7bb2af6ca16486ab73a7f51"  # Pulled(uint256,uint256,address,uint128,uint256,uint256)
TRANSFER = "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"


def verify_guard_exit(t, tag, name, g, tx, origin, t0, sub):
    """A guard exit: the guard's Exited names the drain, its seconds are block time minus the drain's, and every
    recorded pull is a Pulled log in that tx, paying that holder that much, with the tokens transferred to that
    holder in the same tx."""
    cid = NET_IDS[name]
    guard = json.loads((ROOT / "deployments" / sub / f"{cid}.json").read_text()).get("guard", "").lower()
    e = receipt(t, cid, g["tx"], f"{tag} {name} guard exit")
    if e is None:
        return
    hit = [lg for lg in e["logs"] if lg["address"].lower() == guard and lg["topics"][0] == EXITED
           and word(lg["data"], 1) == int(tx, 16) and word(lg["data"], 0) == origin]
    t.check(bool(hit), f"{tag}: {name} guard tx {g['tx']} has no Exited for {tx}")
    if hit:
        t.check(word(hit[0]["data"], 2) == g["positionsPulled"], f"{tag}: {name} guard positionsPulled differs")
    secs = block_time(cid, int(e["blockNumber"], 16)) - t0
    t.check(secs == g["seconds"], f"{tag}: {name} guard seconds {g['seconds']} != {secs}")
    pulled = {int(lg["topics"][1], 16): lg for lg in e["logs"]
              if lg["address"].lower() == guard and lg["topics"][0] == PULLED}
    for p in g["pulls"]:
        lg = pulled.get(p["tokenId"])
        t.check(lg is not None, f"{tag}: {name} guard tx has no Pulled for position {p['tokenId']}")
        if lg is None:
            continue
        holder = "0x" + lg["topics"][3][-40:]
        t.check(holder == p["holder"].lower(), f"{tag}: {name} position {p['tokenId']} paid {holder}, not {p['holder']}")
        t.check(word(lg["data"], 1) == int(p["amount0"]) and word(lg["data"], 2) == int(p["amount1"]),
                f"{tag}: {name} position {p['tokenId']} amounts differ")
        got = sum(int(x["data"], 16) for x in e["logs"] if x["topics"][0] == TRANSFER and len(x["topics"]) == 3
                  and x["topics"][2][-40:] == holder[2:])
        t.check(got >= int(p["amount0"]) + int(p["amount1"]) - 2,
                f"{tag}: {name} tokens transferred to {holder} in the guard tx fall short")


def verify_mainnet(t):
    """The mainnet deployment as site/data/mainnet-live.json describes it: the watcher's subscriptions are live in
    Reactive mainnet's own list, its Alarm count and prepaid balance match the chain, and each vault is armed and holds
    its Balancer position."""
    m = json.loads((ROOT / "site" / "data" / "mainnet-live.json").read_text())
    w = m["watcher"]["address"].lower()
    filters = rpc(1597, "rnk_getFilters", [])["TopicFilters"]
    live = {(f["ChainId"], (f["Contract"] or "any").lower(), f["Topics"][0]) for f in filters
            if any(c.get("Active") and c["Contract"].lower() == w for c in f["Configs"])}
    for s_ in m["watcher"]["subscriptions"]:
        t.check((s_["chainId"], s_["contract"].lower(), s_["topic0"]) in live,
                f"mainnet: subscription {s_['chainId']} {s_['contract']} not active on Reactive mainnet")
    readers = {c["Contract"].lower() for f in filters if f["Topics"][0] == VAULT_SWAP for c in f["Configs"]
               if c.get("Active")}
    t.check(readers >= set(m["watcher"]["contractsReadingBalancerSwaps"]), "mainnet: Balancer swap readers differ")
    run = json.loads((ROOT / "broadcast" / "DeployMainnetWatcher.s.sol" / "1597" / "run-latest.json").read_text())
    head = int(rpc(1597, "eth_blockNumber", []), 16)
    alarms = logs_between(1597, w, ALARM, int(run["receipts"][0]["blockNumber"], 16), head, 10_000)
    t.check(len(alarms) >= m["watcher"]["alarms"], "mainnet: fewer Alarm logs on chain than recorded")
    reserve = int(rpc(1597, "eth_call", [{"to": "0x8888888888888888888888888888888888888888",
                                          "data": "0xd66bd524" + w[2:].rjust(64, "0")}, "latest"]), 16) / 1e18
    t.check(reserve <= m["watcher"]["reserveREACT"] + 0.001, "mainnet: watcher reserve above what was recorded")
    for name, v in m["vaults"].items():
        cid = 8453 if name == "Base" else 42161
        armed = int(rpc(cid, "eth_call", [{"to": v["address"], "data": "0x2f411093"}, "latest"]), 16) == 1
        t.check(armed == v["armed"], f"mainnet: {name} vault armed differs")
        held = int(rpc(cid, "eth_call", [{"to": v["pool"], "data": "0x70a08231" + v["address"][2:].lower().rjust(64, "0")},
                                         "latest"]), 16) / 1e18
        t.check(abs(held - v["poolTokens"]) < 1e-12 or v["exits"], f"mainnet: {name} vault pool tokens differ")
    print(f"mainnet: {len(m['watcher']['subscriptions'])} subscriptions, {len(m['vaults'])} vaults checked")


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


def verify_copies(t):
    inc = json.loads((ROOT / "site" / "data" / "incidents" / "copies-2025-11-03.json").read_text())
    before = len(t.failed)
    for f in inc["fires"]:
        tag = f"copies-2025-11-03.json {f['chain']} {f['tx'][:10]}"
        r = receipt(t, f["chainId"], f["tx"], tag)
        if r is None:
            continue
        t.check(r["from"].lower() == f["from"], f"{tag}: sender differs")
        t.check(int(r["blockNumber"], 16) == f["block"], f"{tag}: block differs")
        t.check(block_time(f["chainId"], f["block"]) == f["timestamp"], f"{tag}: time differs")
        t.check(f["timestamp"] - inc["ethereumAlarm"] == f["secondsAfterEthereumAlarm"], f"{tag}: gap differs")
        per_pool = {}
        for lg in r["logs"]:
            if lg["topics"] and lg["topics"][0] == VAULT_SWAP and lg["address"].lower() == f["vault"].lower():
                per_pool[lg["topics"][1]] = per_pool.get(lg["topics"][1], 0) + 1
        top = max(per_pool.values()) if per_pool else 0
        t.check(top == f["maxSwapsOnOnePool"] and top >= 20, f"{tag}: {top} swaps on one pool, file says "
                                                             f"{f['maxSwapsOnOnePool']}")
    t.check(len({f["from"] for f in inc["fires"]} - {inc["ethereumAttacker"].lower()})
            == len(inc["sendersOtherThanEthereumAttacker"]), "copies: wallet count differs")
    print(f"site/data/incidents/copies-2025-11-03.json: {len(inc['fires'])} drains, {len(t.failed) - before} failures")

    before = len(t.failed)
    live = json.loads((ROOT / "site" / "data" / "copies-live.json").read_text())
    for v in live["vaults"]:
        code = (rpc(v["chainId"], "eth_getCode", [v["vault"], "latest"], want=False) or "0x").lower()
        t.check((VAULT_SWAP[2:] in code) == v["hasSwapLog"], f"copies-live.json {v['team']} {v['chain']}: log differs")
    print(f"site/data/copies-live.json: {len(live['vaults'])} contracts, {len(t.failed) - before} failures")

    # The watcher that lists addresses saw the same drains and stayed silent.
    listed, _ = deployed()
    before = len(t.failed)
    n = 0
    head = int(rpc(5318007, "eth_blockNumber", []), 16)
    for path in sorted((ROOT / "site" / "data" / "copies" / "races").glob("*.json")):
        if path.stem == "index":
            continue
        for row in json.loads(path.read_text()):
            if not row.get("alarm"):
                continue
            b = row["alarm"]["block"]
            got = logs_between(5318007, listed, ALARM, b - 100, min(b + 300, head), 400)
            hit = [lg for lg in got if word(lg["data"], 0) == int(row["originTx"], 16)]
            t.check(not hit, f"{path.name} run {row.get('run')}: the address-listed watcher alarmed too")
            n += 1
    print(f"copies live runs: the address-listed watcher silent on {n}, {len(t.failed) - before} failures")


CURVE_ADD = {"0x26f55a85081d24974e85c6c00045d0f0453991e95873f52bff0d21af4079a768": 2,
             "0x423f6495a08fc652425cf4ed0d1f9e37e571d9b9529b1c1c23cce780b2e7df0d": 3,
             "0x3f1915775e0c9a38a57a7bb7f1f9005f486fb904e1f84aa215364d567319a58d": 4}


def verify_curve(t):
    inc = json.loads((ROOT / "site" / "data" / "incidents" / "curve-2023-07-30.json").read_text())
    before = len(t.failed)
    first = inc["drains"][0]["timestamp"]
    for d in inc["drains"]:
        tag = f"curve-2023-07-30.json {d['pool']} {d['tx'][:10]}"
        r = receipt(t, 1, d["tx"], tag)
        if r is None:
            continue
        t.check(r["from"].lower() == d["from"], f"{tag}: sender differs")
        t.check(int(r["blockNumber"], 16) == d["block"], f"{tag}: block differs")
        t.check(block_time(1, d["block"]) == d["timestamp"], f"{tag}: time differs")
        t.check(d["timestamp"] - first == d["secondsAfterFirst"], f"{tag}: gap differs")
        vps = []
        for lg in sorted(r["logs"], key=lambda x: int(x["logIndex"], 16)):
            if lg["address"].lower() != d["address"] or lg["topics"][0] not in CURVE_ADD:
                continue
            c = CURVE_ADD[lg["topics"][0]]
            invariant, supply = word(lg["data"], 2 * c), word(lg["data"], 2 * c + 1)
            if supply >= int(inc["minSupply"]):
                vps.append(invariant * 10**18 // supply)
        drop = max((10_000 - b * 10_000 // a for i, a in enumerate(vps) for b in vps[i + 1:] if b < a), default=0)
        if d["dropBps"] is None:
            t.check(not vps and not d["ruleFires"], f"{tag}: file says no value per share, the logs carry one")
        else:
            t.check(drop == d["dropBps"], f"{tag}: value per share fell {drop} bps, file says {d['dropBps']}")
            t.check((drop > inc["dropBps"]) == d["ruleFires"], f"{tag}: rule verdict differs")
    t.check(len({d["from"] for d in inc["drains"]}) == len(inc["wallets"]), "curve: wallet count differs")
    print(f"site/data/incidents/curve-2023-07-30.json: {len(inc['drains'])} drains, {len(t.failed) - before} failures")


def verify_in_reach(t):
    """Each drain in site/data/in-reach.json, read again from its own network with evidence/in_reach.py's readers."""
    import sys

    sys.path.insert(0, str(ROOT / "evidence"))
    import in_reach as ir

    path = ROOT / "site" / "data" / "in-reach.json"
    if not path.exists():
        return
    d = json.loads(path.read_text())
    for r in d["rows"]:
        net, tag = r["chain"], f"in reach: {r['chain']} block {r['block']}"
        for tx in r["txs"]:
            rec = ir.rpc(ir.NETS[net][0], "eth_getTransactionReceipt", [tx])
            t.check(rec["status"] == "0x1" and int(rec["blockNumber"], 16) == r["block"], f"{tag}: {tx} not in block")
        t.check(ir.block_time(net, r["block"]) == r["timestamp"], f"{tag}: block time differs")
        if r["kind"] == "balancer":
            lost = ir.balancer_lost(net, ir.VAULTS.get(net, ir.BAL_VAULT), r["victims"], r["block"])
        elif r["kind"] == "pools":
            lost = ir.pools_lost(net, r["victims"], r["block"])
        elif r["kind"] == "curve":
            lost = ir.curve_lost(net, r["victims"][0], r["block"])
        else:
            lost = ir.Counter()
            for tx in r["txs"]:
                lost.update(ir.transfers_to_sender(net, tx))
        for tok in r["tokens"]:
            got = lost.get(tok["token"], 0)
            if tok.get("raw") is not None:
                t.check(str(got) == tok["raw"], f"{tag}: {tok['token']} taken differs")
            else:
                want = tok["amount"]
                dec = ir.decimals(net, tok["token"], r["block"])
                t.check(abs(got / 10**dec - want) <= max(abs(want) * 1e-9, 1e-12) or
                        abs(got / 10**18 - want) <= max(abs(want) * 1e-9, 1e-12),
                        f"{tag}: {tok.get('symbol')} taken differs")
    t.check(abs(sum(r["usd"] for r in d["rows"]) - d["usd"]) < 1, "in reach: total is not the sum of the drains")
    print(f"in reach: {d['drains']} drains in {len(d['rows'])} blocks after the first alarm read again")


def verify_twin(t):
    """The two-depositor replay of the real Base drain: every drain it re-executes is on Base where the test says,
    the alarm and the drain are at the recorded seconds, the pools held and lost what the test starts and ends from,
    and the recorded outcome is what the priced amounts add up to. The replay itself is `forge test --match-contract
    TwinBaseForkTest` (it needs a Base archive RPC)."""
    import re

    path = ROOT / "site" / "data" / "twin" / "base.json"
    if not path.exists():
        return
    d = json.loads(path.read_text())
    src = (ROOT / "test" / "TwinBaseFork.t.sol").read_text()
    drains = re.findall(r"drains\.push\((0x[0-9a-f]{64})\)", src)
    t.check(len(drains) == d["drainTxs"], "twin: drain count differs from the test")
    blocks = []
    for i, tx in enumerate(drains):
        rec = receipt(t, 8453, tx, "twin")
        if rec is None:
            continue
        t.check(rec["status"] == "0x1", f"twin: drain {tx} did not succeed on Base")
        blocks.append(int(rec["blockNumber"], 16))
        if i < 3:
            t.check(rec["from"].lower() == d["attacker"], f"twin: drain {tx} not sent by the attacker")
    t.check(blocks == sorted(blocks) and blocks[0] == d["firstDrainBlock"] == d["forkBlock"] + 1
            and blocks[-1] <= d["firstDrainBlock"] + 3,
            "twin: drains not in chain order in blocks 37683374-37683377")
    t.check(drains[0] == d["firstDrainTx"], "twin: the first drain differs from the test's")
    t.check(block_time(8453, d["firstDrainBlock"]) - block_time(1, 23717397) == d["secondsAlarmToDrain"],
            "twin: seconds from the Ethereum alarm to the Base drain differ")
    # the pools the test ends on: what Base recorded after the last drain, against what they held before
    after = {m.group(1): (int(m.group(2)), int(m.group(3))) for m in re.finditer(
        r"_assertBalances\((\d), start\[\d\], \[uint256\((\d+)\), (\d+)\]\)", src)}
    for i, p in enumerate(d["before"]["pools"]):
        pid = p["poolId"]
        call = {"to": "0xBA12222222228d8Ba445958a75a0704d566BF2C8", "data": "0xf94d4668" + pid[2:]}
        def bal(block):
            out = rpc(8453, "eth_call", [call, hex(block)])[2:]
            n = int(out[64 * 3:64 * 4], 16)  # length of the tokens array (offsets: tokens, balances, lastChange)
            boff = int(out[64:128], 16) // 32
            return [int(out[64 * (boff + 1 + k):64 * (boff + 2 + k)], 16) for k in range(n)]
        pre, post = bal(d["forkBlock"]), bal(d["firstDrainBlock"] + 3)
        want = after[str(i)]
        t.check(post[:2] == list(want), f"twin: {p['pool']} balances after the drain differ from the test's")
        t.check(all(post[k] < pre[k] // 10_000 for k in range(2)), f"twin: {p['pool']} not emptied on chain")
    for side in ("before", "protected", "plain"):
        tot = sum(p["usd"] for p in d[side]["pools"])
        t.check(abs(tot - d[side]["usd"]) < 1e-4, f"twin: {side} total is not the sum of its pools")
    t.check(d["protected"]["usd"] >= 0.999 * d["before"]["usd"], "twin: protected depositor lost money")
    t.check(d["plain"]["usd"] <= 0.0001 * d["before"]["usd"], "twin: plain depositor kept more than 0.01%")
    print(f"twin: {len(drains)} Base drains and 3 pools read again; protected ${d['protected']['usd']:,.2f}, "
          f"plain ${d['plain']['usd']:,.4f} of ${d['before']['usd']:,.2f}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--only", choices=["deployments", "races", "controls", "incidents", "copies", "curve", "mainnet",
                                        "in_reach", "twin"])
    a = ap.parse_args()
    t = Tally()
    parts = {"deployments": verify_deployments, "races": verify_races, "controls": verify_controls,
             "incidents": verify_incidents, "copies": verify_copies, "curve": verify_curve, "mainnet": verify_mainnet,
             "in_reach": verify_in_reach, "twin": verify_twin}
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
