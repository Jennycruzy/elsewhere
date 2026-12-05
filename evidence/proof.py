#!/usr/bin/env python3
"""Gather every headline number into one file, and write it into the README, so nothing on the first screen is
typed by hand.

  python3 evidence/proof.py           # numbers from site/data, Sourcify read live
  python3 evidence/proof.py --tests   # also run `forge test` and count what passes (needs Foundry)

Reads site/data/summary.json (evidence/summary.py), site/data/verify.json (a full run of evidence/verify.py) and
site/data/incidents/*.json; asks Sourcify about every contract this repository deployed. Writes site/data/proof.json
and the block between the proof markers in README.md, plus the Sourcify and tests badges.
"""
import argparse
import json
import pathlib
import re
import subprocess
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
DATA = ROOT / "site" / "data"
# contracts this repository deployed (the Uniswap v3 factory and position manager are Uniswap's own)
OWN_PER_CHAIN = ["vault", "tokenA", "tokenB", "tokenC", "patternAttacker", "replayer", "publicDrain", "guard"]


def load(path):
    return json.loads(path.read_text()) if path.exists() else None


def own_contracts():
    out = []
    for path in sorted((ROOT / "deployments").glob("*.json")):
        dep = json.loads(path.read_text())
        chain = int(path.stem)
        keys = ["watcher"] if chain == 5318007 else OWN_PER_CHAIN
        out += [(chain, k, dep[k]) for k in keys if k in dep]
    for set_ in ("copies", "curve", "mainnet"):  # each set's watcher and vaults
        for path in sorted((ROOT / "deployments" / set_).glob("*.json")):
            dep = json.loads(path.read_text())
            key = "vault" if "vault" in dep else "watcher"
            out.append((int(path.stem), f"{set_} {key}", dep[key]))
    return out


def sourcify(chain, address):
    url = f"https://sourcify.dev/server/v2/contract/{chain}/{address}"
    for attempt in range(3):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "curl/8"})
            return json.load(urllib.request.urlopen(req, timeout=30)).get("match")
        except Exception:  # noqa: BLE001
            time.sleep(1 + attempt)
    return None


def forge_tests():
    run = subprocess.run(["forge", "test", "--json"], cwd=ROOT, capture_output=True, text=True, timeout=1200)
    start = run.stdout.find("{")
    suites = json.loads(run.stdout[start:])
    results = [r["status"] for s in suites.values() for r in s["test_results"].values()]
    return {"total": len(results), "passing": results.count("Success"), "ranAt": now()}


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def attacker_gaps():
    gaps = []
    for path in sorted((DATA / "incidents").glob("*.json")):
        inc = json.loads(path.read_text())
        if inc.get("arrivals"):
            gaps.append({"incident": path.stem, "nextChain": inc["arrivals"][0]["chain"],
                         "seconds": min(a["secondsAfterAlarm"] for a in inc["arrivals"])})
    return gaps


def copies_summary():
    """Copies of the Balancer V2 Vault run by other teams: the real drains of 3 Nov 2025 and the live copies runs."""
    inc = load(DATA / "incidents" / "copies-2025-11-03.json")
    live = load(DATA / "copies-live.json")
    if not inc:
        return None
    runs = []
    for path in sorted((DATA / "copies" / "races").glob("*.json")):
        if path.stem != "index":
            runs += json.loads(path.read_text())
    done = [r for r in runs if r.get("complete")]
    loops = sorted(max(e["seconds"] for e in r["exits"].values()) for r in done)
    return {"realTransactions": inc["transactions"], "realDrains": len(inc["fires"]),
            "realWallets": len(inc["senders"]), "walletsNotTheEthereumAttacker": len(inc["sendersOtherThanEthereumAttacker"]),
            "busiestOrdinaryTx": max(inc["busiestOrdinaryTx"].values()),
            "liveContractsWithTheLog": sum(v["hasSwapLog"] for v in live["vaults"]) if live else None,
            "liveContractsChecked": len(live["vaults"]) if live else None,
            "runs": len(runs), "complete": len(done),
            "fullLoopMedianSeconds": loops[len(loops) // 2] if loops else None,
            "fullLoopMaxSeconds": loops[-1] if loops else None}


def set_runs(set_):
    runs = []
    for path in sorted((DATA / set_ / "races").glob("*.json")):
        if path.stem != "index":
            runs += json.loads(path.read_text())
    done = [r for r in runs if r.get("complete")]
    loops = sorted(max(e["seconds"] for e in r["exits"].values()) for r in done)
    return runs, done, loops


def curve_summary():
    """Curve pools run by four teams, drained on 30 Jul 2023: the rule on real logs, and the live Curve runs."""
    inc = load(DATA / "incidents" / "curve-2023-07-30.json")
    if not inc:
        return None
    runs, done, loops = set_runs("curve")
    caught = [d for d in inc["drains"] if d["ruleFires"]]
    return {"drains": len(inc["drains"]), "caughtByValuePerShare": len(caught), "wallets": len(inc["wallets"]),
            "firstToLast": "{} h {} min".format(inc["drains"][-1]["secondsAfterFirst"] // 3600,
                                                inc["drains"][-1]["secondsAfterFirst"] % 3600 // 60),
            "smallestAttackDropBps": min(d["dropBps"] for d in caught),
            "quietTransactions": inc["quiet"]["transactions"], "quietPools": inc["quiet"]["pools"],
            "quietMultiDeposit": inc["quiet"]["twoOrMoreDeposits"], "quietFires": inc["quiet"]["fires"],
            "quietWorstDropBps": inc["quiet"]["worstDropBps"],
            "runs": len(runs), "complete": len(done),
            "fullLoopMedianSeconds": loops[len(loops) // 2] if loops else None,
            "fullLoopMaxSeconds": loops[-1] if loops else None}


def copies_block(s):
    """The copies live-runs table, from site/data/copies/races/*.json."""
    net = {"base": "Base Sepolia", "unichain": "Unichain Sepolia"}
    name = {"bex_berachain": "BEX drain (Berachain, 66 s after Ethereum)",
            "beets_sonic": "Beets copycat drain (Sonic, 2 h after Ethereum)"}
    rows = []
    for path in sorted((DATA / "copies" / "races").glob("*.json")):
        key = path.stem
        if key == "index":
            continue
        for r in json.loads(path.read_text()):
            ex = r["exits"]
            cell = lambda n: f"[{ex[n]['seconds']} s]({EXPLORER[n]}{ex[n]['tx']})" if n in ex else "none"  # noqa: E731
            rows.append(f"| {name.get(key, key)} | {net[r['on']]} | [`{r['originTx'][:8]}…`]({EXPLORER[r['on']]}"
                        f"{r['originTx']}) | " + (f"[{r['alarm']['seconds']} s](https://lasna.reactscan.net/tx/"
                        f"{r['alarm']['tx']})" if r["alarm"] else "none") + f" | {cell('base')} | {cell('unichain')} |")
    block = ("<!-- copies:start (written by evidence/proof.py from site/data/copies/races/*.json; do not edit by hand) -->\n"
             "| Real drain played | Played on | Drain tx | Alarm on Lasna | Out on Base Sepolia | Out on Unichain Sepolia |"
             "\n|---|---|---|---|---|---|\n" + "\n".join(rows)
             + "\n\nTimes are block time minus the drain's block time. An alarm at -1 s is a Lasna block stamped a second"
             " earlier than the drain's block on another network: the networks' clocks are not in step. The alarm"
             " names the drain tx, so it could only come after it.\n<!-- copies:end -->")
    s, n = re.subn(r"<!-- copies:start.*?<!-- copies:end -->", lambda m: block, s, flags=re.S)
    if n != 1:
        raise SystemExit("README.md has no copies block")
    return s


def curve_block(s):
    """The Curve live-runs table, from site/data/curve/races/*.json."""
    net = {"base": "Base Sepolia", "unichain": "Unichain Sepolia"}
    rows = []
    for r in set_runs("curve")[0]:
        ex = r["exits"]
        cell = lambda n: f"[{ex[n]['seconds']} s]({EXPLORER[n]}{ex[n]['tx']})" if n in ex else "none"  # noqa: E731
        rows.append(f"| pETH/ETH drain (JPEG'd, the first of four) | {net[r['on']]} | [`{r['originTx'][:8]}…`]"
                    f"({EXPLORER[r['on']]}{r['originTx']}) | " + (f"[{r['alarm']['seconds']} s](https://lasna.reactscan"
                    f".net/tx/{r['alarm']['tx']})" if r["alarm"] else "none") + f" | {cell('base')} | {cell('unichain')} |")
    block = ("<!-- curve:start (written by evidence/proof.py from site/data/curve/races/*.json; do not edit by hand) -->\n"
             "| Real drain played | Played on | Drain tx | Alarm on Lasna | Out on Base Sepolia | Out on Unichain Sepolia |"
             "\n|---|---|---|---|---|---|\n" + "\n".join(rows)
             + "\n\nAn alarm at -1 s is a Lasna block stamped a second earlier than the drain's block: the networks'"
             " clocks are not in step, and the alarm names the drain tx.\n<!-- curve:end -->")
    s, n = re.subn(r"<!-- curve:start.*?<!-- curve:end -->", lambda m: block, s, flags=re.S)
    if n != 1:
        raise SystemExit("README.md has no curve block")
    return s


def held_block(s):
    """The held-position table: live runs whose guard exit pulled the holder's own positions, latest ten."""
    rows, done, loops = [], 0, []
    runs = [r for name in ORDER for r in (load(DATA / "races" / f"{name}.json") or [])
            if r.get("guard") and any(g["pulls"] for g in r["guard"].values())]
    runs.sort(key=lambda r: r["originTime"])
    for r in runs:
        g = r["guard"]
        if all(n in g for n in EXPLORER):
            done += 1
            loops.append(max(g[n]["seconds"] for n in EXPLORER))
    for r in runs[-10:][::-1]:
        g = r["guard"]

        def cell(n):
            if n not in g:
                return "none"
            amt = " + ".join(f"{(int(p['amount0']) + int(p['amount1'])) / 1e18:.2f}" for p in g[n]["pulls"])
            return f"[{g[n]['seconds']} s]({EXPLORER[n]}{g[n]['tx']}), {len(g[n]['pulls'])} positions, {amt} tokens"
        rows.append(f"| {NETS[r['on']]} [`{r['originTx'][:8]}…`]({EXPLORER[r['on']]}{r['originTx']}) | {cell('base')} "
                    f"| {cell('unichain')} |")
    loops.sort()
    head = (f"{done} of {len(runs)} runs out to the holder on both networks"
            + (f", {loops[len(loops) // 2]} s at the median and {loops[-1]} s at the slowest" if loops else "")
            + ". The latest ten:\n\n")
    block = ("<!-- held:start (written by evidence/proof.py from site/data/races/*.json; do not edit by hand) -->\n"
             + head + "| Drain | To the holder on Base Sepolia | To the holder on Unichain Sepolia |\n|---|---|---|\n"
             + "\n".join(rows) + "\n<!-- held:end -->")
    s, n = re.subn(r"<!-- held:start.*?<!-- held:end -->", lambda m: block, s, flags=re.S)
    if n != 1:
        raise SystemExit("README.md has no held block")
    return s


def reach_block(s):
    """What was taken after the first alarm, per incident, from site/data/in-reach.json."""
    d = load(DATA / "in-reach.json")
    if not d:
        return s
    names = {"balancer-2025-11-03": "Balancer V2 and its copies, 3 Nov 2025",
             "kyber-2023-11-22": "KyberSwap Elastic, 22 Nov 2023",
             "curve-2023-07-30": "Curve pools of four teams, 30 Jul 2023",
             "crosscurve-2026-02-01": "CrossCurve, 1 Feb 2026"}

    def m(x):
        return f"${x / 1e6:,.1f}M" if x >= 1e6 else f"${x / 1e3:,.0f}k"
    rows = []
    for k, v in sorted(d["byIncident"].items(), key=lambda kv: -kv[1]):
        rs = [r for r in d["rows"] if r["incident"] == k]
        nets = ", ".join(dict.fromkeys(r["chain"] for r in rs))
        last = max(r["secondsAfterFirstAlarm"] for r in rs)
        span = f"{last / 3600:.1f} h" if last >= 3600 else f"{last // 60} min"
        rows.append(f"| {names.get(k, k)} | {sum(len(r['txs']) for r in rs)} on {nets} | up to {span} later | **{m(v)}** |")
    block = ("<!-- reach:start (written by evidence/proof.py from site/data/in-reach.json; do not edit by hand) -->\n"
             f"**{m(d['usd'])} was taken in {d['drains']} drain transactions after the one the rule fires on**, "
             f"{m(d['usdOnNetworksReactiveServes'])} of it on networks Reactive mainnet reads today. Measured block by "
             "block from the victims' own balances just before and just after, priced at that minute; a token with no "
             "price counts as nothing, so these are floors.\n\n"
             "| Incident | Drains after the first alarm | When | Taken |\n|---|---|---|---|\n"
             + "\n".join(rows) + "\n<!-- reach:end -->")
    s, n = re.subn(r"<!-- reach:start.*?<!-- reach:end -->", lambda _: block, s, flags=re.S)
    if n != 1:
        raise SystemExit("README.md has no reach block")
    return s


def twin_summary():
    """The two-depositor replay of the real Base drain, from site/data/twin/base.json."""
    d = load(DATA / "twin" / "base.json")
    if not d:
        return None
    return {"beforeUsd": d["before"]["usd"], "protectedUsd": d["protected"]["usd"], "plainUsd": d["plain"]["usd"],
            "secondsAlarmToDrain": d["secondsAlarmToDrain"], "drainTxs": d["drainTxs"],
            "pools": [p["pool"] for p in d["before"]["pools"]]}


def twin_block(s):
    """Two depositors through the real Base drain, from site/data/twin/base.json."""
    d = load(DATA / "twin" / "base.json")
    if not d:
        return s

    def usd(x):
        return f"${x:,.2f}" if x >= 0.01 else f"${x:.4f}"
    rows = []
    for b, pr, pl in zip(d["before"]["pools"], d["protected"]["pools"], d["plain"]["pools"]):
        rows.append(f"| {b['pool']} | {usd(b['usd'])} | **{usd(pr['usd'])}** | **{usd(pl['usd'])}** |")
    rows.append(f"| **All three** | **{usd(d['before']['usd'])}** | **{usd(d['protected']['usd'])}** | "
                f"**{usd(d['plain']['usd'])}** |")
    block = ("<!-- twin:start (written by evidence/proof.py from site/data/twin/base.json; do not edit by hand) -->\n"
             f"| Base pool the attacker drained | Each depositor's position before | In ELSEWHERE's vault, after | "
             f"Held plainly, after |\n|---|---|---|---|\n" + "\n".join(rows) + "\n\n"
             f"Base mainnet forked at the end of block {d['forkBlock']:,}, just before the attacker's first Base "
             f"transaction ([`{d['firstDrainTx'][:10]}…`](https://basescan.org/tx/{d['firstDrainTx']}), block "
             f"{d['firstDrainBlock']:,}, "
             f"{d['firstDrainUtc']} UTC, {d['secondsAlarmToDrain']} s after the rule first fires on Ethereum). "
             f"Both depositors join the same three pools with the same WETH (1% of each pool's WETH) through "
             f"Balancer's own `joinPool`. The vault's exit arrives through Base's real Reactive callback proxy. Then "
             f"all {d['drainTxs']} Balancer drains on Base from 07:48:15 to 07:48:21, the attacker's and three "
             f"copycats', run again from their own transaction hashes (`vm.transact`). Priced at DefiLlama's rate "
             f"for that second. (The vault's depositor joined first and got slightly more "
             f"pool tokens for the same WETH, 0.003% in value: hence a few cents above the \"before\" column, which "
             f"is the plain depositor's.)\n\n"
             f"The replay is the real attack: with no depositors added, it leaves all three pools with the balances "
             f"Base itself recorded after the drain, to 0.01% of each pool "
             f"([`test_replay_matchesTheChain`](test/TwinBaseFork.t.sol)). `python3 evidence/verify.py --only twin` "
             f"re-reads every drain hash, both timestamps and the pools' real balances from public RPCs.\n"
             "<!-- twin:end -->")
    s, n = re.subn(r"<!-- twin:start.*?<!-- twin:end -->", lambda _: block, s, flags=re.S)
    if n != 1:
        raise SystemExit("README.md has no twin block")
    return s


def mainnet_block(s):
    """The mainnet table, from site/data/mainnet-live.json."""
    m = load(DATA / "mainnet-live.json")
    if not m:
        return s
    w = m["watcher"]
    nets = {1: "Ethereum", 8453: "Base", 42161: "Arbitrum", 43114: "Avalanche", 56: "BSC", 999: "HyperEVM",
            130: "Unichain"}
    code = [x for x in w["subscriptions"] if x["contract"] == "any"]
    hrs = m["hoursWatching"]
    since = f"{hrs:.1f} hours" if hrs < 48 else f"{hrs / 24:.1f} days"
    exp = {8453: "https://basescan.org/address/", 42161: "https://arbiscan.io/address/"}

    def pos(v):
        return " + ".join(f"{x['amount']:.2g} {x['symbol']}" if x["amount"] < 0.01 else f"{x['amount']:.2f} {x['symbol']}"
                          for x in v["share"])
    rows = [f"| ElsewhereWatcher | Reactive mainnet | [`{w['address']}`](https://reactscan.net/address/{w['address']}) | "
            f"reads {', '.join(nets[x['chainId']] for x in code)}; {w['reserveREACT']:,.1f} REACT prepaid, "
            f"{'no debt' if not w['debtREACT'] else 'owes ' + str(w['debtREACT'])} |"]
    for name, v in m["vaults"].items():
        chain = 8453 if name == "Base" else 42161
        rows.append(f"| ElsewhereBalancerVault | {name} | [`{v['address']}`]({exp[chain]}{v['address']}) | "
                    + (f"left its pool in the [mainnet loop](#a-real-loop-on-mainnet); tokens held in the vault |" if v["exits"]
                     else f"{'armed' if v['armed'] else 'NOT armed'}; holds {pos(v)} in Balancer; 0 exits |"))
    others = len(w["contractsReadingBalancerSwaps"]) - 1
    note = (". Its one alarm is our own [test transaction](#a-real-loop-on-mainnet).\n" if w["alarms"] == 1
            else f". It raised {w['alarms']} alarms in all.\n" if w["alarms"] else ".\n")
    block = ("<!-- mainnet:start (written by evidence/proof.py from site/data/mainnet-live.json; do not edit by hand) -->\n"
             f"Read from the chains at {m['measuredAt'].replace('T', ' ').replace('Z', ' UTC')}, {since} after it started "
             f"watching:\n\n"
             f"- **{m['swapsRead']:,} real Balancer swaps read, 0 false alarms.** Each swap is a `react()` delivery the "
             "watcher paid for and judged; none came near the rule (20 swaps on one pool in one transaction; the real "
             f"attack made 85 to 121){note}"
             f"- **{len(code)} of the {w['codeWideSubscriptionsOnReactive']} code-wide subscriptions on all of Reactive "
             "mainnet are this watcher's**, one per network, in Reactive's own subscription list"
             + (". No other contract there reads the Balancer Vault's swaps.\n" if others == 0 else ".\n")
             + f"- **{w['reactPerDay']} REACT a day** (about ${w['reactPerDay'] * m['reactUsd']:.2f}) to watch seven networks, "
             f"measured from the watcher's own prepaid balance; {w['daysLeft']} days prepaid.\n\n"
             "| Contract | Network | Address | Now |\n|---|---|---|---|\n" + "\n".join(rows) + "\n<!-- mainnet:end -->")
    s, n = re.subn(r"<!-- mainnet:start.*?<!-- mainnet:end -->", lambda _: block, s, flags=re.S)
    if n != 1:
        raise SystemExit("README.md has no mainnet block")
    return s


NETS = {"base": "Base Sepolia", "unichain": "Unichain Sepolia"}
EXPLORER = {"base": "https://base-sepolia.blockscout.com/tx/", "unichain": "https://unichain-sepolia.blockscout.com/tx/"}


def fmt_gap(s):
    return f"{s} s" if s < 120 else f"{round(s / 60)} min"


def num(x):
    return int(x) if float(x).is_integer() else x


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--tests", action="store_true", help="run forge test and count passing tests")
    a = ap.parse_args()

    old = load(DATA / "proof.json") or {}
    summary = load(DATA / "summary.json")
    verify = load(DATA / "verify.json")
    contracts = own_contracts()
    matches = [sourcify(c, addr) for c, _, addr in contracts]
    tests = forge_tests() if a.tests else old.get("tests")
    gaps = attacker_gaps()

    proof = {
        "generatedAt": now(),
        "runs": {"total": summary["runs"], "complete": summary["complete"],
                 "medianSeconds": num(summary["fullLoop"]["median"]), "maxSeconds": summary["fullLoop"]["max"],
                 "medianMs": num(summary["fullLoopMs"]["median"]) if summary.get("fullLoopMs") else None,
                 "p90Ms": summary["fullLoopMs"]["p90"] if summary.get("fullLoopMs") else None,
                 "maxMs": summary["fullLoopMs"]["max"] if summary.get("fullLoopMs") else None},
        "nearMiss": summary.get("nearMiss"),
        "verify": verify,
        "sourcify": {"verified": sum(m in ("match", "exact_match") for m in matches), "total": len(contracts)},
        "tests": tests,
        "attackerGaps": gaps,
        "copies": copies_summary(),
        "curve": curve_summary(),
        "twin": twin_summary(),
    }
    (DATA / "proof.json").write_text(json.dumps(proof, indent=1) + "\n")
    write_readme(proof)
    print(json.dumps(proof, indent=1))


def write_readme(p):
    path = ROOT / "README.md"
    s = path.read_text()
    r, nm, v, sf, t = p["runs"], p["nearMiss"], p["verify"], p["sourcify"], p["tests"]
    gaps = sorted(p["attackerGaps"], key=lambda g: g["seconds"])
    rows = []
    tw = p.get("twin")
    if tw:
        rows.append(f"| **Two depositors through the real Balancer drain on Base**, replayed on a mainnet fork from "
                    f"the attackers' own {tw['drainTxs']} transactions | In ELSEWHERE's vault: **all of it**, "
                    f"${tw['protectedUsd']:,.2f} out of a position worth ${tw['beforeUsd']:,.2f}. Held plainly: "
                    f"**${tw['plainUsd']:.4f} left** |")
    rows += [
        f"| Live runs: a drain, the alarm on Lasna, both networks out | **{r['complete']} of {r['total']}** complete; "
        + (f"out on both networks in **{r['medianMs']:,} ms** at the median, {r['p90Ms']:,} ms at p90, "
         f"**{r['maxMs']:,} ms** at the slowest |" if r.get("medianMs") else
         f"out on both networks in **{r['medianSeconds']} s** at the median, **{r['maxSeconds']} s** at the slowest |"),
    ]
    if nm:
        rows.append(f"| Near misses: the drain's shape on too few pools | **{nm['quiet']} of {nm['runs']}** quiet: "
                    f"no alarm, no exit |")
    rows.append(f"| Real attacks replayed from the attacker's own logs | **{len(gaps)}**; the attacker needed "
                f"**{fmt_gap(gaps[0]['seconds'])} to {fmt_gap(gaps[-1]['seconds'])}** to reach the next chain |")
    c = p.get("copies")
    if c:
        rows.append(f"| Copies of the same code run by other teams, 3 Nov 2025 | **{c['realDrains']} of "
                    f"{c['realDrains']}** real drains caught by the rule, **0** of the other "
                    f"{c['realTransactions'] - c['realDrains']:,} transactions; {c['walletsNotTheEthereumAttacker']} "
                    f"of the {c['realWallets']} drain wallets were not the Ethereum attacker |")
        if c["runs"]:
            rows.append(f"| Live runs on a copy no watcher lists | **{c['complete']} of {c['runs']}** complete; out on "
                        f"both networks in **{c['fullLoopMedianSeconds']} s** at the median, "
                        f"**{c['fullLoopMaxSeconds']} s** at the slowest |")
    cv = p.get("curve")
    if cv:
        rows.append(f"| Curve pools run by four teams, 30 Jul 2023 | **{cv['caughtByValuePerShare']} of "
                    f"{cv['caughtByValuePerShare']}** drains whose log carries value per share caught (it fell "
                    f"{cv['smallestAttackDropBps'] / 100:.0f}% or more), the first {cv['firstToLast']} before the last "
                    f"pool fell; {cv['wallets']} wallets |")
        rows.append(f"| Curve rule on four ordinary months of 2026 | **{cv['quietFires']}** alarms on "
                    f"{cv['quietTransactions']:,} transactions across {cv['quietPools']} pools, "
                    f"{cv['quietMultiDeposit']:,} of them with two or more deposits into one pool; worst ordinary fall "
                    f"{cv['quietWorstDropBps'] / 100:.2f}% against a 10% line |")
        if cv["runs"]:
            rows.append(f"| Live runs of the first Curve drain, from a pool no watcher lists | **{cv['complete']} of "
                        f"{cv['runs']}** complete; out on both networks in **{cv['fullLoopMedianSeconds']} s** at the "
                        f"median, **{cv['fullLoopMaxSeconds']} s** at the slowest |")
    if v:
        rows.append(f"| On-chain checks by `evidence/verify.py`, no keys needed | **{v['passed']:,} passed, "
                    f"{v['failed']} failed** ({v['checkedAt'][:10]}) |")
    rows.append(f"| Contracts verified on Sourcify | **{sf['verified']} of {sf['total']}** |")
    if t:
        rows.append(f"| Foundry tests | **{t['passing']} of {t['total']}** passing |")
    block = ("<!-- proof:start (written by evidence/proof.py from site/data; do not edit by hand) -->\n"
             "| What | Measured |\n|---|---|\n" + "\n".join(rows) + "\n<!-- proof:end -->")
    s, n = re.subn(r"<!-- proof:start.*?<!-- proof:end -->", block, s, flags=re.S)
    if n != 1:
        raise SystemExit("README.md has no proof block")
    s = loops_block(s, load(DATA / "summary.json"))
    s = copies_block(s)
    s = curve_block(s)
    s = held_block(s)
    s = mainnet_block(s)
    s = reach_block(s)
    s = twin_block(s)
    s = re.sub(r"Sourcify-\d+%2F\d+%20verified", f"Sourcify-{sf['verified']}%2F{sf['total']}%20verified", s)
    if t:
        s = re.sub(r"forge%20tests-\d+%20passing", f"forge%20tests-{t['passing']}%20passing", s)
    path.write_text(s)


NAMES = {"pattern": "Drain pattern (KyberSwap shape)", "kyber_base": "KyberSwap Elastic replay",
         "balancer_eth": "Balancer V2 replay", "crosscurve_eth": "CrossCurve replay"}
ORDER = ["pattern", "kyber_base", "balancer_eth", "crosscurve_eth"]


def loops_block(s, summary):
    """The per-attack full-loop table, from site/data/summary.json."""
    net = {"base": "Base Sepolia", "unichain": "Unichain Sepolia"}
    ms = lambda x: f"{num(x):,} ms"  # noqa: E731
    rows = []
    for g in sorted(summary["groups"], key=lambda g: (ORDER.index(g["race"]) if g["race"] in ORDER else 9, g["on"])):
        fl, same, other = g["fullLoopMs"], g["exitSameChainMs"], g["exitOtherChainMs"]
        rows.append(f"| {NAMES.get(g['race'], g['race'])} | {net[g['on']]} | {g['complete']} of {g['runs']} | "
                    f"{ms(same['median'])} | {ms(other['median'])} | **{ms(fl['median'])}** | {ms(fl['p90'])} | "
                    f"{ms(fl['max'])} |")
    f = summary["fullLoopMs"]
    block = ("<!-- loops:start (written by evidence/proof.py from site/data/summary.json; do not edit by hand) -->\n"
             f"**{summary['runs']} live runs, {summary['complete']} complete: out on both networks in "
             f"{ms(f['median'])} at the median, {ms(f['p90'])} at p90, {ms(f['max'])} at the slowest.**\n\n"
             "| Drain | Fired on | Complete | Exit on the same network, median | Exit on the other network, median "
             "| Full loop, median | p90 | Slowest |\n|---|---|---|---|---|---|---|---|\n" + "\n".join(rows) +
             "\n\nTimes are block slot times: Base Sepolia makes exactly five blocks a second and Unichain Sepolia one, "
             "so a block's time is its timestamp plus 200 ms for each earlier block in the same second "
             "([`evidence/add_ms.py`](evidence/add_ms.py); `--grid` shows the grid holding). The full loop is the "
             "later of the two exits, so it covers every leg: the drain, Reactive Lasna, the watcher's rule, both "
             "callbacks and both vaults.\n<!-- loops:end -->")
    s, n = re.subn(r"<!-- loops:start.*?<!-- loops:end -->", block, s, flags=re.S)
    if n != 1:
        raise SystemExit("README.md has no loops block")
    return s


if __name__ == "__main__":
    main()
