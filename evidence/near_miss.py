#!/usr/bin/env python3
"""Live near misses: the drain's exact shape, one step short of the rule, must never move anyone's money.

  python3 evidence/near_miss.py --on base --runs 25

Each run sends the pattern (add liquidity, swap twice, remove, in one transaction) on only 1 or 2 watched pools,
where the rule needs 3. Then it waits WAIT seconds (a real alarm lands within about a second, exits within three)
and reads the chains: no Alarm on Reactive Lasna and no Exited on either vault may name that transaction.
Rows go to site/data/controls/near-miss.json.

Env: PRIVATE_KEY (the deployer, which owns the pattern attacker). Needs `cast` on PATH.
"""
import argparse
import json
import os
import time

from race import ALARM, EXITED, LASNA, NETS, ROOT, Finder, block_time, deployment, rpc, send

WAIT = int(os.environ.get("NEAR_MISS_WAIT", "60"))


def fire(net, dep, k):
    pools = "[" + ",".join(dep["pools"][:k]) + "]"
    out = send(net["rpc"], dep["patternAttacker"], "run(address[],uint256,uint256)", pools, 10 * 10**18, 10**18)
    return out["transactionHash"], int(out["blockNumber"], 16)


def one(on, k):
    net = NETS[on]
    deps = {name: deployment(n["chainId"]) for name, n in NETS.items()}
    watcher = deployment(LASNA["chainId"])["watcher"]
    start = {name: int(rpc(n["rpc"], "eth_blockNumber", []), 16) for name, n in NETS.items()}
    lasna_start = int(rpc(LASNA["rpc"], "eth_blockNumber", []), 16)
    tx, block = fire(net, deps[on], k)
    t0 = block_time(net["rpc"], block)
    finders = {"alarm": Finder(LASNA["rpc"], watcher, ALARM, tx, lasna_start, 0)}
    for name, n in NETS.items():
        finders[name] = Finder(n["rpc"], deps[name]["vault"], EXITED, tx, start[name], 1)
    seen = {}
    end = time.time() + WAIT
    while time.time() < end:
        for key, f in finders.items():
            if key not in seen and f.poll():
                seen[key] = True
        time.sleep(2)
    # one last full read, so a slow RPC cannot turn "not read yet" into "not there"
    for key, f in finders.items():
        if key not in seen and f.poll():
            seen[key] = True
    read_to = {key: f.next - 1 for key, f in finders.items()}
    # "quiet" only if every chain was really read through at least 30 s after the near miss (Lasna and Unichain
    # make about a block a second, Base five); otherwise the row says so instead of claiming silence
    need = {"alarm": lasna_start + 30, "base": None, "unichain": None}
    for name, n in NETS.items():
        need[name] = (block if name == on else start[name]) + 30 * (5 if n["chainId"] == 84532 else 1)
    read_enough = all(read_to[key] >= need[key] for key in finders)
    return {"on": on, "pools": k, "originTx": tx, "originBlock": block, "originTime": t0, "waited": WAIT,
            "alarm": bool(seen.get("alarm")), "exits": sorted(n for n in NETS if seen.get(n)), "readFrom": {"alarm": lasna_start, **start}, "readTo": read_to,
            "readEnough": read_enough, "quiet": not seen and read_enough}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--on", choices=list(NETS), required=True)
    ap.add_argument("--runs", type=int, default=1)
    a = ap.parse_args()
    path = ROOT / "site" / "data" / "controls" / "near-miss.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    rows = json.loads(path.read_text()) if path.exists() else []
    for i in range(a.runs):
        k = 1 + (len(rows) % 2)  # alternate: the shape on one pool, then on two
        try:
            row = one(a.on, k)
        except Exception as e:  # noqa: BLE001
            print(f"run failed: {str(e)[-500:]}", flush=True)
            continue
        row["run"] = len(rows) + 1
        row["at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        rows.append(row)
        path.write_text(json.dumps(rows, indent=1))
        print(f"near miss {row['run']}: {k} pool(s) on {a.on} {row['originTx'][:12]} -> "
              f"{'quiet' if row['quiet'] else 'NOT READ FAR ENOUGH' if not row['readEnough'] else 'ALARM ' + str(row)}", flush=True)


if __name__ == "__main__":
    main()
