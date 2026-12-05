"""How often a DeFi protocol is drained on more than one chain.

Reads DefiLlama's public hacks list (https://api.llama.fi/hacks) and counts, per year since 2023, the hacks of DeFi
protocols (bridges excluded) that DefiLlama lists on two or more chains. Writes site/data/hack-frequency.json.
"""
import datetime
import json
import pathlib
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
URL = "https://api.llama.fi/hacks"


def main():
    req = urllib.request.Request(URL, headers={"User-Agent": "elsewhere-evidence"})
    hacks = json.load(urllib.request.urlopen(req, timeout=60))
    years, rows = {}, []
    for h in hacks:
        when = datetime.datetime.fromtimestamp(h["date"], datetime.UTC)
        chains = h.get("chain") or []
        if when.year < 2023 or h.get("targetType") != "DeFi Protocol" or h.get("bridgeHack") or len(chains) < 2:
            continue
        y = years.setdefault(str(when.year), {"hacks": 0, "usd": 0})
        y["hacks"] += 1
        y["usd"] += h.get("amount") or 0
        rows.append({"date": when.strftime("%Y-%m-%d"), "name": h["name"], "chains": chains, "usd": h.get("amount")})
    rows.sort(key=lambda r: r["date"])
    last = max(datetime.datetime.fromtimestamp(h["date"], datetime.UTC) for h in hacks)
    out = {
        "source": URL,
        "rule": "DeFi protocol hacks (bridges excluded) that DefiLlama lists on two or more chains, 2023 onward",
        "listUpTo": last.strftime("%Y-%m-%d"),
        "total": {"hacks": len(rows), "usd": sum(r["usd"] or 0 for r in rows)},
        "byYear": years,
        "hacks": rows,
    }
    (ROOT / "site" / "data" / "hack-frequency.json").write_text(json.dumps(out, indent=1) + "\n")
    print(json.dumps({k: out[k] for k in ("listUpTo", "total", "byYear")}))


if __name__ == "__main__":
    main()
