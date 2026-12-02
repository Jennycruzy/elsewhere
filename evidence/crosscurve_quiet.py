#!/usr/bin/env python3
"""How often did CrossCurve's receiver emit ExpressExecuted before the attack? (The tripwire's false-alarm base rate.)

Scans the receiver (same address on Ethereum and Arbitrum) for ExpressExecuted from 30 days before the attacker's
Ethereum tx to 2 hours after it, and writes every event found to site/data/incidents/crosscurve-quiet.json.
Result when run: zero events on either chain before 1 Feb 2026 18:14:23 UTC.

Usage: python3 evidence/crosscurve_quiet.py
  Ethereum goes through Blockscout's free log API (public RPCs do not serve archive logs); Arbitrum through
  arb1.arbitrum.io or RPC_ARB.
"""
import datetime
import json
import pathlib
import sys
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from build_fixtures import CROSSCURVE_RECEIVER, EXPRESS_EXECUTED, ROOT, rpc  # noqa: E402

ATTACK = int(datetime.datetime(2026, 2, 1, 18, 38, 23, tzinfo=datetime.UTC).timestamp())
STEP = {"arb": 5_000_000}


def block_at(chain, t):
    lo, hi = 1, int(rpc(chain, "eth_blockNumber", []), 16)
    while lo < hi:
        m = (lo + hi) // 2
        if int(rpc(chain, "eth_getBlockByNumber", [hex(m), False])["timestamp"], 16) < t:
            lo = m + 1
        else:
            hi = m
    return lo


def blockscout_eth(lo, hi):
    url = (
        "https://eth.blockscout.com/api?module=logs&action=getLogs"
        f"&address={CROSSCURVE_RECEIVER}&topic0={EXPRESS_EXECUTED}&fromBlock={lo}&toBlock={hi}"
    )
    req = urllib.request.Request(url, headers={"User-Agent": "curl/8"})
    out = json.load(urllib.request.urlopen(req, timeout=120))
    if out.get("status") != "1" and out.get("message") != "No logs found":
        raise RuntimeError(out)
    return [
        {
            "block": int(l["blockNumber"], 16),
            "utc": datetime.datetime.fromtimestamp(int(l["timeStamp"], 16), datetime.UTC).strftime("%Y-%m-%d %H:%M:%S"),
            "tx": l["transactionHash"],
            "executor": "0x" + l["topics"][2][-40:],
        }
        for l in out.get("result") or []
    ]


def scan(chain):
    lo, hi = block_at(chain, ATTACK - 30 * 86400), block_at(chain, ATTACK + 2 * 3600)
    if chain == "eth":
        return {"fromBlock": lo, "toBlock": hi, "events": sorted(blockscout_eth(lo, hi), key=lambda x: x["block"])}
    events, b, step = [], lo, STEP[chain]
    while b <= hi:
        e = min(b + step - 1, hi)
        q = {"fromBlock": hex(b), "toBlock": hex(e), "address": CROSSCURVE_RECEIVER, "topics": [EXPRESS_EXECUTED]}
        try:
            logs = rpc(chain, "eth_getLogs", [q])
        except RuntimeError:
            if step <= 10:
                raise
            step = max(10, step // 5)  # the endpoint refused the range: ask for less
            continue
        for log in logs:
            bn = int(log["blockNumber"], 16)
            ts = int(rpc(chain, "eth_getBlockByNumber", [hex(bn), False])["timestamp"], 16)
            events.append({
                "block": bn,
                "utc": datetime.datetime.fromtimestamp(ts, datetime.UTC).strftime("%Y-%m-%d %H:%M:%S"),
                "tx": log["transactionHash"],
                "executor": "0x" + log["topics"][2][-40:],
            })
        b = e + 1
    return {"fromBlock": lo, "toBlock": hi, "events": events}


def main():
    out = {chain: scan(chain) for chain in ("eth", "arb")}
    path = ROOT / "site" / "data" / "incidents" / "crosscurve-quiet.json"
    path.write_text(json.dumps(out, indent=1))
    for chain, r in out.items():
        first = r["events"][0]["utc"] if r["events"] else "none"
        print(chain, "blocks", r["fromBlock"], "-", r["toBlock"], "| ExpressExecuted:", len(r["events"]), "| first:", first)


if __name__ == "__main__":
    main()
