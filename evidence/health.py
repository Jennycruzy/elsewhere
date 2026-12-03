#!/usr/bin/env python3
"""Is ELSEWHERE armed right now? One check across all three chains, run before every race.

Lasna: the watcher is funded and not in debt (a watcher in debt stops reacting), not paused, has its four families,
every vault is registered in every family, and every emitter in deployments/*.json is watched.
Base Sepolia and Unichain Sepolia: each vault's callback reserve covers an exit and it is not in debt (a vault in
debt receives no callbacks), and which pools are in or out.

  python3 evidence/health.py          # prints the report, exits 1 if anything is not green
Writes site/data/health.json. Needs `cast` on PATH.
"""
import datetime
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SYSTEM = "0x8888888888888888888888888888888888888888"
LASNA = {"chainId": 5318007, "rpc": "https://lasna-rpc.rnk.dev/"}
NETS = {"base": {"chainId": 84532, "rpc": "https://sepolia.base.org"},
        "unichain": {"chainId": 1301, "rpc": "https://sepolia.unichain.org"}}
FAMILIES = {1: ("live drain pattern", "pools"), 2: ("Kyber replay", "kyberReplayEmitters"),
            3: ("Balancer replay", "balancerReplayEmitters"), 4: ("CrossCurve replay", "crosscurveReplayEmitters")}
FAMILY_POOLS = {1: "pools", 2: "kyberReplayPools", 3: "balancerReplayPools", 4: "crosscurveReplayPools"}


def call(rpc, to, sig, *args):
    for attempt in range(4):
        r = subprocess.run(["cast", "call", to, sig, *map(str, args), "--rpc-url", rpc], capture_output=True, text=True)
        if r.returncode == 0:
            return r.stdout.strip()
    raise RuntimeError(f"{sig} on {to}: {r.stderr.strip()[-300:]}")


def num(s):
    return int(s.split()[0])


def main():
    deps = {name: json.loads((ROOT / "deployments" / f"{n['chainId']}.json").read_text()) for name, n in NETS.items()}
    watcher = json.loads((ROOT / "deployments" / "5318007.json").read_text())["watcher"]
    problems = []
    report = {"checkedAt": datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ")}

    reserve = num(call(LASNA["rpc"], SYSTEM, "reserves(address)(uint256)", watcher))
    debt = num(call(LASNA["rpc"], SYSTEM, "debts(address)(uint256)", watcher))
    paused = call(LASNA["rpc"], watcher, "paused()(bool)") == "true"
    families = num(call(LASNA["rpc"], watcher, "familyCount()(uint256)"))
    cost = ROOT / "site" / "data" / "cost.json"
    per_cycle = json.loads(cost.read_text())["watcherReserve"].get("spentPerDrainCycle") if cost.exists() else None
    w = {"address": watcher, "reserveREACT": reserve / 1e18, "debtREACT": debt / 1e18, "paused": paused,
         "families": families, "drainCyclesLeft": int(reserve / 1e18 / per_cycle) if per_cycle else None,
         "familyChecks": []}
    if debt:
        problems.append(f"watcher owes {debt / 1e18} lREACT and will not react until it is paid")
    if paused:
        problems.append("watcher is paused")
    if families < len(FAMILIES):
        problems.append(f"watcher has {families} families, expected {len(FAMILIES)}")
    if per_cycle and reserve / 1e18 < per_cycle:
        problems.append(f"watcher reserve {reserve / 1e18:.3f} lREACT is below one drain cycle ({per_cycle:.3f})")

    for fid, (label, emitter_key) in FAMILIES.items():
        if fid > families:
            continue
        unwatched, unregistered = [], []
        for name, dep in deps.items():
            chain = NETS[name]["chainId"]
            if call(LASNA["rpc"], watcher, "isVault(uint256,uint256,address)(bool)", fid, chain, dep["vault"]) != "true":
                unregistered.append(name)
            for e in dep[emitter_key]:
                k = subprocess.run(["cast", "keccak", subprocess.run(
                    ["cast", "abi-encode", "f(uint256,address)", str(chain), e], capture_output=True, text=True,
                    check=True).stdout.strip()], capture_output=True, text=True, check=True).stdout.strip()
                if num(call(LASNA["rpc"], watcher, "familyOfEmitter(bytes32)(uint256)", k)) != fid:
                    unwatched.append(f"{name}:{e}")
        w["familyChecks"].append({"family": fid, "label": label, "unwatched": unwatched, "vaultsMissing": unregistered})
        if unwatched:
            problems.append(f"family {fid} ({label}): {len(unwatched)} emitters not watched")
        if unregistered:
            problems.append(f"family {fid} ({label}): vault not registered on {', '.join(unregistered)}")
    report["watcher"] = w

    report["vaults"] = {}
    for name, dep in deps.items():
        rpc, vault, proxy = NETS[name]["rpc"], dep["vault"], dep["callbackProxy"]
        armed = call(rpc, vault, "armed()(bool)") == "true"
        res = num(call(rpc, proxy, "reserves(address)(uint256)", vault))
        vdebt = num(call(rpc, proxy, "debt(address)(uint256)", vault))
        need = num(call(rpc, vault, "minReserve()(uint256)"))
        pools = {}
        for fid, key in FAMILY_POOLS.items():
            for p in dep[key]:
                info = call(rpc, vault, "pool(address)((bool,bool,uint256,address,address,uint24,int24,int24,"
                                        "uint256,uint256,uint256,uint256,uint64,uint256))", p)
                fields = [f.strip() for f in info.strip("()").split(",")]
                pools[p] = {"family": fid, "out": fields[1] == "true"}
        out = [p for p, v in pools.items() if v["out"]]
        report["vaults"][name] = {"address": vault, "armed": armed, "reserveETH": res / 1e18, "debtETH": vdebt / 1e18,
                                  "minReserveETH": need / 1e18, "poolsOut": out, "pools": pools}
        if not armed:
            problems.append(f"{name} vault is not armed (reserve {res / 1e18}, debt {vdebt / 1e18})")

    report["green"] = not problems
    report["problems"] = problems
    path = ROOT / "site" / "data" / "health.json"
    path.write_text(json.dumps(report, indent=2) + "\n")

    print(f"watcher  reserve {w['reserveREACT']:.4f} lREACT, debt {w['debtREACT']}, families {families}, "
          f"~{w['drainCyclesLeft']} drain cycles left")
    for name, v in report["vaults"].items():
        print(f"{name:<9}armed {v['armed']}, reserve {v['reserveETH']:.6f} ETH, debt {v['debtETH']}, "
              f"{len(v['poolsOut'])} of {len(v['pools'])} pools out")
    print("GREEN" if report["green"] else "NOT GREEN:\n  " + "\n  ".join(problems))
    sys.exit(0 if report["green"] else 1)


if __name__ == "__main__":
    main()
