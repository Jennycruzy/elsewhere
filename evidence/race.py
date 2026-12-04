#!/usr/bin/env python3
"""Live races on the test networks: fire a drain, then time how fast the vaults get out, on both chains.

  python3 evidence/race.py pattern --on base [--runs N]
      The pattern attacker runs the Kyber drain shape on three real Uniswap v3 pools (family 1) on one network.
  python3 evidence/race.py replay --fixture replay_balancer_eth --on base [--runs N]
      The replayer plays a real mainnet attack transaction again, byte for byte (families 2-4).
  ELSEWHERE_SET=copies python3 evidence/race.py replay --fixture replay_bex_berachain --on base [--runs N]
      The copies set (deployments/copies/): a watcher that watches the Balancer V2 Vault code instead of listed
      addresses. The replayer plays a drain of a copy run by another team (BEX on Berachain, Beets on Sonic) from a
      stand-in that no watcher lists; rows go to site/data/copies/races/<name>.json. Runs are spaced past the
      family's cooldown (RACE_GAP, default 70 s): inside the cooldown a drain joins the open incident, whose vaults
      have already confirmed their exit, so it raises an Alarm but asks nobody to exit again.
  ELSEWHERE_SET=curve python3 evidence/race.py replay --fixture replay_peth_curve --on base [--runs N]
      The Curve set (deployments/curve/): a watcher that watches the Curve code. The replayer plays the first of the
      four Curve drains of 30 Jul 2023 (pETH/ETH, JPEG'd) from a stand-in that no watcher lists; the watcher reads
      the pool's value per share from its own AddLiquidity logs. Rows go to site/data/curve/races/<name>.json.

For each run it records the origin tx and its block time, the watcher's Alarm on Reactive Lasna, and every vault's
Exited for that tx on Base Sepolia and Unichain Sepolia, with block times; "seconds" is exit block time minus origin
block time. Replay rows also carry how long the real attacker took to reach the next chain. Before each run every
pool of the family is put back in the pool (`reenter`) once the vault's re-entry delay has passed. Rows are appended
to site/data/races/<name>.json.

Env: PRIVATE_KEY (the deployer, which owns the vaults, attacker and replayer). Needs `cast` and `forge` on PATH.
"""
import argparse
import json
import os
import pathlib
import subprocess
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
NETS = {
    "base": {"chainId": 84532, "rpc": os.environ.get("RPC_BASE_SEPOLIA", "https://sepolia.base.org")},
    "unichain": {"chainId": 1301, "rpc": os.environ.get("RPC_UNICHAIN_SEPOLIA", "https://sepolia.unichain.org")},
}
LASNA = {"chainId": 5318007, "rpc": os.environ.get("RPC_LASNA", "https://lasna-rpc.rnk.dev/")}
EXITED = "0x" + subprocess.run(
    ["cast", "keccak", "Exited(uint256,uint256,uint256,uint256,uint256)"], capture_output=True, text=True, check=True
).stdout.strip()[2:]
ALARM = "0x" + subprocess.run(
    ["cast", "keccak", "Alarm(uint256,uint256,uint256,uint256,address,uint256)"], capture_output=True, text=True, check=True
).stdout.strip()[2:]
PULLED = "0x" + subprocess.run(
    ["cast", "keccak", "Pulled(uint256,uint256,address,uint128,uint256,uint256)"], capture_output=True, text=True,
    check=True
).stdout.strip()[2:]
REPLAYS = {
    # fixture: (family, incident file, chain the real attacker reached next)
    "replay_kyber_base": (2, "kyber-2023-11-22"),
    "replay_balancer_eth": (3, "balancer-2025-11-03"),
    "replay_crosscurve_eth": (4, "crosscurve-2026-02-01"),
}
POOL_KEYS = {1: "pools", 2: "kyberReplayPools", 3: "balancerReplayPools", 4: "crosscurveReplayPools"}
TIMEOUT = int(os.environ.get("RACE_TIMEOUT", "300"))
SET = os.environ.get("ELSEWHERE_SET", "")  # "" = the main deployment, "copies" / "curve" = deployments/<set>/
if SET == "copies":
    REPLAYS = {
        "replay_bex_berachain": (1, "copies-2025-11-03"),
        "replay_beets_sonic": (1, "copies-2025-11-03"),
    }
elif SET == "curve":
    REPLAYS = {"replay_peth_curve": (1, "curve-2023-07-30")}


def rpc(url, method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    for attempt in range(5):
        try:
            req = urllib.request.Request(url, body, {"Content-Type": "application/json", "User-Agent": "curl/8"})
            out = json.load(urllib.request.urlopen(req, timeout=30))
            if "error" in out:
                raise RuntimeError(out["error"])
            return out["result"]
        except Exception:  # noqa: BLE001
            if attempt == 4:
                raise
            time.sleep(1 + attempt)


def cast(*args):
    for _ in range(6):  # public RPCs can lag a moment behind our own last send
        r = subprocess.run(["cast", *args], capture_output=True, text=True)
        if r.returncode == 0 or "nonce too low" not in r.stderr:
            break
        time.sleep(2)
    if r.returncode != 0:
        shown = ["<key>" if a == os.environ.get("PRIVATE_KEY") else a for a in args]
        raise RuntimeError(f"cast {' '.join(shown)} failed: {(r.stderr.strip() or r.stdout.strip())[-400:]}")
    return r.stdout.strip()


_next_nonce = {}


def send(url, to, sig, *args):
    """Send one transaction from PRIVATE_KEY and wait for its receipt.

    Load-balanced public RPCs can report a nonce from before our own last transaction, and then a plain `cast send`
    fails. So the transaction is signed here with an explicit nonce (the larger of the RPC's count and our own),
    its hash is known before it is published, and publishing the same signed bytes again can never send it twice.
    """
    key = os.environ["PRIVATE_KEY"]
    me = cast("wallet", "address", "--private-key", key)
    for attempt in range(6):
        pending = int(rpc(url, "eth_getTransactionCount", [me, "pending"]), 16)
        nonce = max(pending, _next_nonce.get(url, 0))
        raw = cast("mktx", to, sig, *map(str, args), "--nonce", str(nonce), "--rpc-url", url, "--private-key", key)
        tx = cast("keccak", raw)
        for _ in range(3):
            pub = subprocess.run(["cast", "publish", raw, "--async", "--rpc-url", url], capture_output=True, text=True)
            err = (pub.stdout + pub.stderr).lower()
            if pub.returncode == 0 or "already known" in err or "nonce too low" in err:
                break
            time.sleep(2)
        taken_for = 0
        for _ in range(90):
            r = rpc(url, "eth_getTransactionReceipt", [tx])
            if r:
                _next_nonce[url] = nonce + 1
                if r["status"] != "0x1":
                    raise RuntimeError(f"{sig} reverted: {tx}")
                return {"transactionHash": tx, "blockNumber": r["blockNumber"], "status": r["status"]}
            # The nonce is used but our receipt is not there. A lagging backend can show that for a moment even when
            # the transaction is ours, so only after 10 s of it is the nonce taken by another one: build again.
            if int(rpc(url, "eth_getTransactionCount", [me, "latest"]), 16) > nonce:
                taken_for += 1
                if taken_for >= 10:
                    _next_nonce[url] = nonce + 1
                    break
            else:
                taken_for = 0
            time.sleep(1)
        else:
            raise RuntimeError(f"{sig}: no receipt for {tx} after 90 s")
    raise RuntimeError(f"{sig}: could not get a transaction in after 6 tries")


def block_time(url, number):
    for _ in range(20):  # a load-balanced RPC may not have the block on every backend yet
        b = rpc(url, "eth_getBlockByNumber", [hex(number), False])
        if b:
            return int(b["timestamp"], 16)
        time.sleep(1)
    raise RuntimeError(f"block {number} not found on {url}")


def deployment(chain_id):
    return json.loads((ROOT / "deployments" / SET / f"{chain_id}.json").read_text())


def reenter_all(net, dep, family):
    """Put every pool of `family` back in, waiting out the re-entry delay if a recent exit is still inside it."""
    delay = int(cast("call", dep["vault"], "reentryDelay()(uint32)", "--rpc-url", net["rpc"]).split()[0])

    def state(pool):
        info = cast("call", dep["vault"], "pool(address)((bool,bool,uint256,address,address,uint24,int24,int24,"
                    "uint256,uint256,uint256,uint256,uint64,uint256))", pool, "--rpc-url", net["rpc"])
        fields = [f.strip() for f in info.strip("()").split(",")]
        return fields[1] == "true", int(fields[12].split()[0])

    for pool in dep[POOL_KEYS[family]]:
        out, exited_at = state(pool)
        if not out:
            continue
        wait = exited_at + delay - int(time.time()) + 3
        if wait > 0:
            time.sleep(wait)
        for attempt in range(10):  # the chain's clock can trail ours by a few seconds
            if attempt and not state(pool)[0]:
                break  # a shareholder (the keeper) put it back first
            try:
                send(net["rpc"], dep["vault"], "reenter(address,uint256,uint256)", pool, 0, 0)
                break
            except RuntimeError:
                if attempt == 9:
                    raise
                time.sleep(3)


def fire_pattern(net, dep):
    pools = "[" + ",".join(dep["pools"][:3]) + "]"
    out = send(net["rpc"], dep["patternAttacker"], "run(address[],uint256,uint256)", pools, 10 * 10**18, 10**18)
    return out["transactionHash"], int(out["blockNumber"], 16)


def fire_replay(net, fixture):
    env = dict(os.environ, REPLAY=fixture)
    r = subprocess.run(["forge", "script", "script/PlayReplay.s.sol", "--rpc-url", net["rpc"], "--broadcast", "--slow"],
                       cwd=ROOT, env=env, capture_output=True, text=True)
    if r.returncode != 0:
        tail = (r.stdout + r.stderr).strip()[-600:].replace(os.environ.get("PRIVATE_KEY") or "\0", "<key>")
        raise RuntimeError(f"forge script failed on {net['chainId']}: {tail}")
    run = json.loads((ROOT / "broadcast" / "PlayReplay.s.sol" / str(net["chainId"]) / "run-latest.json").read_text())
    r = run["receipts"][-1]
    return r["transactionHash"], int(r["blockNumber"], 16)


SPAN = 100  # public Base Sepolia RPC answers 413 past a few hundred blocks (5 a second), Unichain 400 past ~1,000


class Finder:
    """Watches one contract for the first log of `topic0` whose data word `data_word` equals origin_tx. Reads only
    blocks it has not read yet, SPAN at a time, so a long wait never asks the RPC for a range it refuses."""

    def __init__(self, url, address, topic0, origin_tx, from_block, data_word):
        self.url, self.address, self.topic0 = url, address, topic0
        self.origin, self.word, self.next = int(origin_tx, 16), data_word, from_block

    def poll(self):
        try:
            head = int(rpc(self.url, "eth_blockNumber", []), 16)
            while self.next <= head:
                to = min(self.next + SPAN - 1, head)
                logs = rpc(self.url, "eth_getLogs", [{"fromBlock": hex(self.next), "toBlock": hex(to),
                                                      "address": self.address, "topics": [self.topic0]}])
                for log in logs:
                    w = log["data"][2 + 64 * self.word: 2 + 64 * (self.word + 1)]
                    if int(w, 16) == self.origin:
                        return log
                self.next = to + 1
        except Exception:  # noqa: BLE001  a refused or failed read is retried on the next poll, from the same block
            pass
        return None


def topup_guard(net, dep, family):
    """Put liquidity back in the guarded holder's family-1 positions after an exit, as that holder would: with
    script/GuardHolder.s.sol and HOLDER_KEY. Positions stay registered, so they are guarded again with no new step."""
    if family != 1 or "guard" not in dep or not os.environ.get("HOLDER_KEY"):
        return
    ids = cast("call", dep["guard"], "familyPositions(uint256)(uint256[])", "1", "--rpc-url", net["rpc"])
    ids = [i.strip().split()[0] for i in ids.strip("[]").split(",") if i.strip()]
    if not ids:
        return
    empty = [i for i in ids if cast("call", dep["guard"], "ready(uint256)(bool)", i, "--rpc-url", net["rpc"]) != "true"]
    if not empty:
        return
    env = dict(os.environ, POSITION_IDS=",".join(ids[:2]))
    r = subprocess.run(["forge", "script", "script/GuardHolder.s.sol", "--rpc-url", net["rpc"], "--broadcast", "--slow"],
                       cwd=ROOT, env=env, capture_output=True, text=True)
    if r.returncode != 0:
        tail = (r.stdout + r.stderr).strip()[-600:].replace(os.environ["HOLDER_KEY"], "<key>")
        raise RuntimeError(f"guard holder top-up failed on {net['chainId']}: {tail}")


def guard_pulls(url, tx):
    """The positions one guard exit pulled, from its receipt: which position, to which wallet, how much."""
    rec = rpc(url, "eth_getTransactionReceipt", [tx])
    out = []
    for log in rec["logs"]:
        if log["topics"][0] == PULLED:
            d = log["data"][2:]
            out.append({"tokenId": int(log["topics"][1], 16), "holder": "0x" + log["topics"][3][-40:],
                        "liquidity": int(d[0:64], 16), "amount0": str(int(d[64:128], 16)),
                        "amount1": str(int(d[128:192], 16))})
    return out


def race(kind, on, fixture=None):
    origin_net = NETS[on]
    deps = {name: deployment(n["chainId"]) for name, n in NETS.items()}
    watcher = deployment(LASNA["chainId"])["watcher"]
    family = 1 if kind == "pattern" else REPLAYS[fixture][0]
    for name, n in NETS.items():
        reenter_all(n, deps[name], family)
        topup_guard(n, deps[name], family)
    start = {name: int(rpc(n["rpc"], "eth_blockNumber", []), 16) for name, n in NETS.items()}
    lasna_start = int(rpc(LASNA["rpc"], "eth_blockNumber", []), 16)

    if kind == "pattern":
        tx, block = fire_pattern(origin_net, deps[on])
    else:
        tx, block = fire_replay(origin_net, fixture)
    t0 = block_time(origin_net["rpc"], block)

    row = {"kind": kind, "fixture": fixture, "family": family, "on": on, "originTx": tx, "originBlock": block,
           "originTime": t0, "alarm": None, "exits": {}}
    # Alarm data: originTxHash, emitter, count. Exited data: originChainId, originTxHash, poolsPulled
    alarm_finder = Finder(LASNA["rpc"], watcher, ALARM, tx, lasna_start, 0)
    exit_finders = {name: Finder(n["rpc"], deps[name]["vault"], EXITED, tx, start[name], 1) for name, n in NETS.items()}
    guards = {name: deps[name]["guard"] for name in NETS if deps[name].get("guard")}
    guard_finders = {name: Finder(NETS[name]["rpc"], g, EXITED, tx, start[name], 1) for name, g in guards.items()}
    if guards:
        row["guard"] = {}
    deadline = time.time() + TIMEOUT
    while time.time() < deadline and (row["alarm"] is None or len(row["exits"]) < len(NETS)
                                      or len(row.get("guard", {})) < len(guards)):
        if row["alarm"] is None:
            log = alarm_finder.poll()
            if log:
                bn = int(log["blockNumber"], 16)
                row["alarm"] = {"tx": log["transactionHash"], "block": bn,
                                "seconds": block_time(LASNA["rpc"], bn) - t0}
        for name, n in NETS.items():
            if name in row["exits"]:
                continue
            log = exit_finders[name].poll()
            if log:
                bn = int(log["blockNumber"], 16)
                row["exits"][name] = {"tx": log["transactionHash"], "block": bn,
                                      "poolsPulled": int(log["data"][2 + 128: 2 + 192], 16),
                                      "seconds": block_time(n["rpc"], bn) - t0}
        for name, f in guard_finders.items():
            if name in row["guard"]:
                continue
            log = f.poll()
            if log:
                bn = int(log["blockNumber"], 16)
                url = NETS[name]["rpc"]
                row["guard"][name] = {"tx": log["transactionHash"], "block": bn,
                                      "positionsPulled": int(log["data"][2 + 128: 2 + 192], 16),
                                      "seconds": block_time(url, bn) - t0, "pulls": guard_pulls(url, log["transactionHash"])}
        time.sleep(1)
    row["complete"] = (row["alarm"] is not None and len(row["exits"]) == len(NETS)
                       and len(row.get("guard", {})) == len(guards))
    if fixture and SET == "copies":
        inc = json.loads((ROOT / "site" / "data" / "incidents" / f"{REPLAYS[fixture][1]}.json").read_text())
        origin = json.loads((ROOT / "test" / "fixtures" / f"{fixture}.json").read_text())["originTxHash"]
        real = next(f for f in inc["fires"] if f["tx"] == origin)
        row["realDrain"] = {"chain": real["chain"], "team": real["team"], "from": real["from"],
                            "secondsAfterEthereumAlarm": real["secondsAfterEthereumAlarm"]}
    elif fixture and SET == "curve":
        inc = json.loads((ROOT / "site" / "data" / "incidents" / f"{REPLAYS[fixture][1]}.json").read_text())
        origin = json.loads((ROOT / "test" / "fixtures" / f"{fixture}.json").read_text())["originTxHash"]
        real = next(d for d in inc["drains"] if d["tx"] == origin)
        after = [d for d in inc["drains"] if d["timestamp"] > real["timestamp"]]
        row["realDrain"] = {"pool": real["pool"], "team": real["team"], "from": real["from"],
                            "dropBps": real["dropBps"],
                            "nextDrains": [{"pool": d["pool"], "team": d["team"],
                                            "secondsLater": d["timestamp"] - real["timestamp"]} for d in after]}
    elif fixture:
        inc = json.loads((ROOT / "site" / "data" / "incidents" / f"{REPLAYS[fixture][1]}.json").read_text())
        row["attackerNextChain"] = {"chain": inc["arrivals"][0]["chain"],
                                    "seconds": inc["arrivals"][0]["secondsAfterAlarm"]}
    return row


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kind", choices=["pattern", "replay"])
    ap.add_argument("--on", choices=list(NETS), required=True)
    ap.add_argument("--fixture", choices=list(REPLAYS))
    ap.add_argument("--runs", type=int, default=1)
    ap.add_argument("--skip-health", action="store_true", help="fire even if evidence/health.py is not green")
    a = ap.parse_args()
    if a.kind == "replay" and not a.fixture:
        ap.error("replay needs --fixture")
    name = "pattern" if a.kind == "pattern" else a.fixture.removeprefix("replay_")
    path = ROOT / "site" / "data" / (f"{SET}/races" if SET else "races") / f"{name}.json"
    gap = int(os.environ.get("RACE_GAP", "70" if SET else "0"))
    path.parent.mkdir(parents=True, exist_ok=True)
    rows = json.loads(path.read_text()) if path.exists() else []
    fails = 0
    for i in range(a.runs):
        if gap:  # past the cooldown of the last run of this set, on any network or fixture
            last = max((r["originTime"] for p in path.parent.glob("*.json") if p.stem != "index"
                        for r in json.loads(p.read_text())), default=0)
            wait = last + gap - int(time.time())
            if wait > 0:
                print(f"waiting {wait} s past the cooldown", flush=True)
                time.sleep(wait)
        # a watcher or vault in debt silently drops the alarm or the exit, so never fire into one
        if not a.skip_health and subprocess.run(["python3", str(ROOT / "evidence" / "health.py")]).returncode != 0:
            raise SystemExit("health check is not green; fund or fix before racing (or pass --skip-health)")
        try:
            row = race(a.kind, a.on, a.fixture)
            fails = 0
        except Exception as e:  # noqa: BLE001  one failed run is reported and the next one still goes
            fails += 1
            print(f"run failed: {str(e)[-700:]}", flush=True)
            if fails >= 3:
                raise SystemExit("three runs in a row failed; stopping")
            continue
        row["run"] = len(rows) + 1
        row["at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        rows.append(row)
        path.write_text(json.dumps(rows, indent=1))
        exits = ", ".join(f"{k} {v['seconds']} s" for k, v in row["exits"].items())
        exits += "".join(f" | guard {k} {v['seconds']} s, {v['positionsPulled']} held positions"
                         for k, v in row.get("guard", {}).items())
        print(f"run {row['run']}: {row['originTx'][:12]} alarm "
              f"{row['alarm']['seconds'] if row['alarm'] else '-'} s | exits: {exits or 'none'}"
              f"{'' if row['complete'] else ' | INCOMPLETE'}", flush=True)


if __name__ == "__main__":
    main()
