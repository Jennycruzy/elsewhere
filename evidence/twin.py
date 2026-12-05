"""Two depositors through the real Balancer drain on Base: one in ELSEWHERE's vault, one holding plainly.

Runs test/TwinBaseFork.t.sol (a Base mainnet fork at the end of the block before the attacker's first Base transaction,
the vault's exit through Base's real Reactive callback proxy, then every Base drain from 07:48:15 to 07:48:21 UTC
re-executed from its own hash), reads what each depositor took out, and prices it with DefiLlama at the drain's
own second. Writes site/data/twin/base.json.

    python3 evidence/twin.py            # run the fork test, then price
    python3 evidence/twin.py --no-run   # price the last run's site/data/twin/base-raw.json
"""
import json
import os
import subprocess
import sys
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "site/data/twin/base-raw.json")
OUT = os.path.join(ROOT, "site/data/twin/base.json")

FIRST_DRAIN_TIME = 1762156095  # 2025-11-03 07:48:15 UTC, block 37683374 on Base
FIRST_ALARM_TIME = 1762156007  # 2025-11-03 07:46:47 UTC, block 23717397 on Ethereum, the rule's first fire
ATTACKER = "0x506d1f9efe24f0d47853adca907eb8d89ae03207"

POOLS = {
    "0xc771c1a5905420daec317b154eb13e4198ba97d0000000000000000000000023": "rETH/WETH",
    "0xab99a3e856deb448ed99713dfce62f937e2d4d74000000000000000000000118": "weETH/WETH",
    "0xfb4c2e6e6e27b5b4a07a36360c89ede29bb3c9b6000000000000000000000026": "cbETH/WETH",
}
SYMBOLS = {
    "0x4200000000000000000000000000000000000006": "WETH",
    "0xb6fe221fe9eef5aba221c348ba20a1bf5e73624c": "rETH",
    "0x04c0599ae5a44757c0af6f9ec3b93da8976c150a": "weETH",
    "0x2ae3f1ec7f1f5012cfeab0185bfc7aa3cf0dec22": "cbETH",
}


def price(token, t):
    key = f"base:{token.lower()}"
    url = f"https://coins.llama.fi/prices/historical/{t}/{key}?searchWidth=1h"
    for attempt in range(5):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "curl/8"})
            got = json.load(urllib.request.urlopen(req, timeout=30))["coins"].get(key)
            if not got:
                raise SystemExit(f"DefiLlama has no price for {key} at {t}")
            return got["price"]
        except SystemExit:
            raise
        except Exception:  # noqa: BLE001
            time.sleep(2 + 2 * attempt)
    raise SystemExit(f"DefiLlama unreachable for {key}")


def side(raw, name, prices):
    pools, total = [], 0.0
    for i in "012":
        row = raw[name][i]
        toks = []
        for tok, amt in zip(row["tokens"], row["amounts"]):
            sym = SYMBOLS.get(tok.lower())
            if sym is None:  # the pool's own BPT slot
                continue
            n = amt / 1e18
            usd = n * prices[tok.lower()]
            toks.append({"token": tok, "symbol": sym, "amount": n, "usd": round(usd, 6)})
            total += usd
        pools.append({"poolId": row["poolId"], "pool": POOLS[row["poolId"].lower()],
                      "exitSucceeded": row["exitSucceeded"], "tokens": toks,
                      "usd": round(sum(t["usd"] for t in toks), 6)})
    return {"pools": pools, "usd": round(total, 6)}


def main():
    if "--no-run" not in sys.argv:
        subprocess.run(["forge", "test", "--match-contract", "TwinBaseForkTest", "-vv"], cwd=ROOT, check=True)
    raw = json.load(open(RAW))
    tokens = {t.lower() for i in "012" for t in raw["before"][i]["tokens"] if t.lower() in SYMBOLS}
    prices = {t: price(t, FIRST_DRAIN_TIME) for t in sorted(tokens)}

    before = side(raw, "before", prices)
    protected = side(raw, "protected", prices)
    plain = side(raw, "plain", prices)
    out = {
        "measuredAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "what": "two depositors with the same Balancer positions on Base through the real 3 Nov 2025 drain, "
                "replayed on a Base mainnet fork from the attackers' own transactions; one in ElsewhereBalancerVault, "
                "one holding plainly; USD at DefiLlama's price for the drain's second",
        "test": "test/TwinBaseFork.t.sol",
        "network": "Base",
        "firstDrainTx": raw["firstDrain"],
        "firstDrainBlock": 37683374,
        "forkBlock": 37683373,  # forked at the end of this block, the one before the first drain
        "attacker": ATTACKER,
        "drainTxs": 13,
        "firstAlarmUtc": "2025-11-03 07:46:47",
        "firstDrainUtc": "2025-11-03 07:48:15",
        "secondsAlarmToDrain": FIRST_DRAIN_TIME - FIRST_ALARM_TIME,
        "wethInPerPool": [w / 1e18 for w in raw["wethIn"]],
        "prices": {SYMBOLS[t]: prices[t] for t in prices},
        "before": before,
        "protected": protected,
        "plain": plain,
        "protectedKeptPct": round(100 * protected["usd"] / before["usd"], 1),
        "plainKeptPct": round(100 * plain["usd"] / before["usd"], 6),
        "replayMatchesChain": "test_replay_matchesTheChain: with no depositors added, the replay leaves every "
                              "pool with the balances Base recorded after the drain, to 0.01% of the pool",
    }
    json.dump(out, open(OUT, "w"), indent=1)
    print(json.dumps({k: out[k] for k in ("protectedKeptPct", "plainKeptPct")}),
          "before", before["usd"], "protected", protected["usd"], "plain", plain["usd"])


if __name__ == "__main__":
    main()
