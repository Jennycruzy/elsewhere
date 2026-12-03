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
OWN_PER_CHAIN = ["vault", "tokenA", "tokenB", "tokenC", "patternAttacker", "replayer", "publicDrain"]


def load(path):
    return json.loads(path.read_text()) if path.exists() else None


def own_contracts():
    out = []
    for path in sorted((ROOT / "deployments").glob("*.json")):
        dep = json.loads(path.read_text())
        chain = int(path.stem)
        keys = ["watcher"] if chain == 5318007 else OWN_PER_CHAIN
        out += [(chain, k, dep[k]) for k in keys if k in dep]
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
                 "medianSeconds": num(summary["fullLoop"]["median"]), "maxSeconds": summary["fullLoop"]["max"]},
        "nearMiss": summary.get("nearMiss"),
        "verify": verify,
        "sourcify": {"verified": sum(m in ("match", "exact_match") for m in matches), "total": len(contracts)},
        "tests": tests,
        "attackerGaps": gaps,
    }
    (DATA / "proof.json").write_text(json.dumps(proof, indent=1) + "\n")
    write_readme(proof)
    print(json.dumps(proof, indent=1))


def write_readme(p):
    path = ROOT / "README.md"
    s = path.read_text()
    r, nm, v, sf, t = p["runs"], p["nearMiss"], p["verify"], p["sourcify"], p["tests"]
    gaps = sorted(p["attackerGaps"], key=lambda g: g["seconds"])
    rows = [
        f"| Live runs: a drain, the alarm on Lasna, both networks out | **{r['complete']} of {r['total']}** complete; "
        f"out on both networks in **{r['medianSeconds']} s** at the median, **{r['maxSeconds']} s** at the slowest |",
    ]
    if nm:
        rows.append(f"| Near misses: the drain's shape on too few pools | **{nm['quiet']} of {nm['runs']}** quiet: "
                    f"no alarm, no exit |")
    rows.append(f"| Real attacks replayed from the attacker's own logs | **{len(gaps)}**; the attacker needed "
                f"**{fmt_gap(gaps[0]['seconds'])} to {fmt_gap(gaps[-1]['seconds'])}** to reach the next chain |")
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
    s = re.sub(r"Sourcify-\d+%2F\d+%20verified", f"Sourcify-{sf['verified']}%2F{sf['total']}%20verified", s)
    if t:
        s = re.sub(r"forge%20tests-\d+%20passing", f"forge%20tests-{t['passing']}%20passing", s)
    path.write_text(s)


if __name__ == "__main__":
    main()
