#!/usr/bin/env python3
"""One table of every live run: how long the full loop took, from the drain's block to the last vault out.

  python3 evidence/summary.py
Reads site/data/races/*.json and site/data/controls/near-miss.json; writes site/data/summary.json.

"Full loop" for a run is the later of the two exits (both networks out), in seconds after the drain's block time,
so it covers every leg: origin chain -> Reactive Lasna -> the watcher's rule -> both callbacks -> both vaults.
The "Ms" figures are the same on the networks' block grid (evidence/add_ms.py).
"""
import json
import pathlib
import statistics

ROOT = pathlib.Path(__file__).resolve().parent.parent
NAMES = {"pattern": "Drain pattern (KyberSwap shape)", "kyber_base": "KyberSwap Elastic replay",
         "balancer_eth": "Balancer V2 replay", "crosscurve_eth": "CrossCurve replay"}


def stats(values):
    v = sorted(values)
    if not v:
        return None
    return {"n": len(v), "min": v[0], "median": statistics.median(v), "p90": v[int(0.9 * (len(v) - 1))], "max": v[-1]}


def main():
    groups, all_loops, all_ms, total, complete = [], [], [], 0, 0
    for path in sorted((ROOT / "site" / "data" / "races").glob("*.json")):
        if path.stem == "index":
            continue
        rows = json.loads(path.read_text())
        for on in ("base", "unichain"):
            rs = [r for r in rows if r["on"] == on]
            if not rs:
                continue
            done = [r for r in rs if r.get("complete")]
            loops = [max(e["seconds"] for e in r["exits"].values()) for r in done]
            loops_ms = [r["fullLoopMs"] for r in done if "fullLoopMs" in r]
            other = "unichain" if on == "base" else "base"
            total += len(rs)
            complete += len(done)
            all_loops += loops
            groups.append({
                "race": path.stem, "name": NAMES.get(path.stem, path.stem), "on": on, "runs": len(rs),
                "complete": len(done), "fullLoop": stats(loops),
                "alarm": stats([r["alarm"]["seconds"] for r in done]),
                "exitSameChain": stats([r["exits"][on]["seconds"] for r in done]),
                "exitOtherChain": stats([r["exits"][other]["seconds"] for r in done]),
                "fullLoopMs": stats(loops_ms),
                "exitSameChainMs": stats([r["exits"][on]["ms"] for r in done if "ms" in r["exits"][on]]),
                "exitOtherChainMs": stats([r["exits"][other]["ms"] for r in done if "ms" in r["exits"][other]]),
            })
            all_ms += loops_ms
    out = {"runs": total, "complete": complete, "fullLoop": stats(all_loops), "fullLoopMs": stats(all_ms),
           "groups": groups}
    nm = ROOT / "site" / "data" / "controls" / "near-miss.json"
    if nm.exists():
        rows = json.loads(nm.read_text())
        out["nearMiss"] = {"runs": len(rows), "quiet": sum(r["quiet"] for r in rows),
                           "alarms": sum(r["alarm"] for r in rows), "exits": sum(bool(r["exits"]) for r in rows),
                           "unread": sum(not r["readEnough"] for r in rows)}
    (ROOT / "site" / "data" / "summary.json").write_text(json.dumps(out, indent=1) + "\n")
    f = out["fullLoop"]
    print(f"{complete} of {total} runs complete; full loop median {f['median']} s, p90 {f['p90']} s, max {f['max']} s")
    if out["fullLoopMs"]:
        m = out["fullLoopMs"]
        print(f"on the block grid: median {m['median']} ms, p90 {m['p90']} ms, max {m['max']} ms")
    for g in groups:
        fl = g["fullLoop"]
        print(f"  {g['name']:<34} on {g['on']:<8} {g['complete']:>3}/{g['runs']:<3} "
              f"full loop median {fl['median']} s, max {fl['max']} s" if fl else f"  {g['name']} on {g['on']}: none")
    if "nearMiss" in out:
        print("near misses:", out["nearMiss"])


if __name__ == "__main__":
    main()
