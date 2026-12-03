#!/usr/bin/env python3
"""Add millisecond timings to every recorded live run, read from the block grid of each network.

  python3 evidence/add_ms.py          # fill in "ms" for every exit and "fullLoopMs" for every complete run
  python3 evidence/add_ms.py --grid   # first show that the grid holds: blocks per timestamp on each network

Base Sepolia stamps whole seconds but makes exactly five blocks a second, so a block's slot time is its timestamp plus
200 ms for each earlier block with the same timestamp. Unichain Sepolia makes exactly one block a second. A drain's
exit time in ms is then the exit block's slot time minus the drain block's slot time, on either network. Reactive
Lasna's block spacing varies, so the alarm stays in whole seconds. evidence/verify.py recomputes every figure.
"""
import argparse
import collections
import json
import pathlib
from concurrent.futures import ThreadPoolExecutor

from verify import GRID_MS, NET_IDS, block_ms, block_time, rpc

ROOT = pathlib.Path(__file__).resolve().parent.parent


def grid(n=300):
    for name, cid in [("Base Sepolia", 84532), ("Unichain Sepolia", 1301), ("Reactive Lasna", 5318007)]:
        head = int(rpc(cid, "eth_blockNumber", []), 16) - 20
        with ThreadPoolExecutor(8) as ex:
            ts = list(ex.map(lambda b: block_time(cid, b), range(head - n, head)))
        per = collections.Counter(collections.Counter(ts).values())
        print(f"{name}: {n} blocks; seconds holding k blocks -> {dict(sorted(per.items()))}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--grid", action="store_true")
    if ap.parse_args().grid:
        return grid()
    for path in sorted((ROOT / "site" / "data" / "races").glob("*.json")):
        if path.stem == "index":
            continue
        rows = json.loads(path.read_text())
        added = 0
        for row in rows:
            origin = NET_IDS[row["on"]]
            if origin not in GRID_MS or not row.get("exits"):
                continue
            t0 = None
            for name, ex in row["exits"].items():
                if "ms" in ex:
                    continue
                t0 = t0 if t0 is not None else block_ms(origin, row["originBlock"])
                ex["ms"] = block_ms(NET_IDS[name], ex["block"]) - t0
                added += 1
            if row.get("complete") and all("ms" in e for e in row["exits"].values()):
                row["fullLoopMs"] = max(e["ms"] for e in row["exits"].values())
        path.write_text(json.dumps(rows, indent=1) + "\n")
        print(f"{path.name}: {len(rows)} runs, {added} exit times added")


if __name__ == "__main__":
    main()
