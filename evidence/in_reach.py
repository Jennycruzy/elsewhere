#!/usr/bin/env python3
"""How much was still taken after the first alarm would have fired, drain by drain, read from the chains.

For each of the real incidents in site/data/incidents/, every drain transaction that came after the transaction the
watcher's rule first fires on, on every network where the same code was hit:

  1. finds the drain transactions with the watcher's own rules:
       Balancer V2 and its copies   20 Vault Swap events on one poolId in one tx, 07:40-12:40 UTC on 3 Nov 2025, on
                                    Ethereum, Base, Arbitrum, Optimism, Polygon, Sonic (Beets) and Berachain (BEX)
       KyberSwap Elastic            Mint, Burn and two Swaps on one pool, on three pools in one tx, the three hours
                                    after the first alarm, on Ethereum, Base, Arbitrum, Optimism, Polygon, Avalanche
       Curve                        the drains in site/data/incidents/curve-2023-07-30.json after the first
       CrossCurve                   the drain on Arbitrum in site/data/incidents/crosscurve-2026-02-01.json
  2. reads what the victim held just before and just after that transaction (the drained pools' balances in the
     Vault, the drained pools' token balances, the Curve pool's balances, the CrossCurve receiver's transfers out);
  3. prices what left with DefiLlama's historical price of each token at the block's time.

Measured per transaction, so the totals are "at least": a drain this misses adds to them, never subtracts.
Writes site/data/in-reach.json. Public, keyless endpoints only.
"""
import datetime
import json
import pathlib
import sys
import time
import urllib.request
from collections import Counter, defaultdict

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from build_fixtures import CROSSCURVE_RECEIVER  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent
INC = ROOT / "site" / "data" / "incidents"

NETS = {  # name: (archive state endpoints, DefiLlama chain key, Reactive mainnet serves it, log endpoints, log span)
    "Ethereum": (["https://eth-mainnet.public.blastapi.io", "https://eth-pokt.nodies.app", "https://rpc.mevblocker.io"],
                 "ethereum", True, ["https://rpc.mevblocker.io"], 2000),
    "Base": (["https://base-mainnet.public.blastapi.io", "https://base-pokt.nodies.app", "https://mainnet.base.org"],
             "base", True, ["https://base.drpc.org", "https://mainnet.base.org"], 2000),
    "Arbitrum": (["https://arbitrum-one.public.blastapi.io", "https://arb-pokt.nodies.app"], "arbitrum", True,
                 ["https://arb1.arbitrum.io/rpc"], 2000),
    "Optimism": (["https://mainnet.optimism.io"], "optimism", False, None, 2000),
    "Polygon": (["https://rpc-mainnet.matic.quiknode.pro", "https://polygon.drpc.org"], "polygon", False, None, 1000),
    "Avalanche": (["https://api.avax.network/ext/bc/C/rpc"], "avax", True, None, 100),
    "Sonic": (["https://rpc.soniclabs.com"], "sonic", False, None, 2000),
    "Berachain": (["https://rpc.berachain.com"], "berachain", False, None, 2000),
}
BAL_VAULT = "0xBA12222222228d8Ba445958a75a0704d566BF2C8"
VAULTS = {"Berachain": "0x4Be03f781C497A489E3cB0287833452cA9B9E80B"}  # BEX; every other network: Balancer's own
VAULT_SWAP = "0x2170c741c41531aec20e7c107c24eecfdd15e69c9bb0a8dd37b1840b9e0b207b"
CL_SWAP = "0xc42079f94a6350d7e6235f29174924f928cc2ac818eb64fed8004e115fbcca67"
CL_MINT = "0x7a53080ba414158be7ec69b987b5fb7d07dee101fe85488f0853ae16239d0bde"
CL_BURN = "0x0c396cd989a39f4459b5fa1aed6a9a8dcdbc45908acfd67e028cd568da98982c"
TRANSFER = "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"
ETH = "0xeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
SEL = {"getPoolTokens": "f94d4668", "balanceOf": "70a08231", "token0": "0dfe1681", "token1": "d21220a7",
       "coins": "c6610657", "balances": "4903b0d1", "decimals": "313ce567"}


class Reverted(RuntimeError):
    pass


def rpc(urls, method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    last = None
    for attempt in range(8):
        for url in urls:
            try:
                req = urllib.request.Request(url, body, {"Content-Type": "application/json", "User-Agent": "curl/8"})
                out = json.load(urllib.request.urlopen(req, timeout=60))
                err = out.get("error")
                if err and "revert" in json.dumps(err).lower():
                    raise Reverted(json.dumps(err))
                if err or out.get("result") is None:
                    raise RuntimeError(err or "empty result")
                return out["result"]
            except Reverted:
                raise
            except Exception as e:  # noqa: BLE001
                last = e
                print(f"  retry {method} {url}: {str(e)[:100]}", file=sys.stderr, flush=True)
        time.sleep(2 + 3 * attempt)
    raise RuntimeError(f"{method} {str(params)[:160]}: {last}")


def call(net, to, data, block):
    return rpc(NETS[net][0], "eth_call", [{"to": to, "data": "0x" + data}, hex(block)])


def words(hexdata):
    h = hexdata[2:]
    return [h[i:i + 64] for i in range(0, len(h), 64)]


def pad(x):
    return x.lower().removeprefix("0x").rjust(64, "0")


def block_time(net, n):
    return int(rpc(NETS[net][0], "eth_getBlockByNumber", [hex(n), False])["timestamp"], 16)


def block_at(net, t):
    """First block at or after unix time t."""
    head = int(rpc(NETS[net][0], "eth_blockNumber", []), 16)
    # Step back from the head in doubling steps until a block is older than t, then bisect: no block far older than
    # the answer is read (public nodes are slow or refuse those), and a chain whose block time changed is fine.
    hi, step = head, 1000
    lo = max(1, head - step)
    while lo > 1 and block_time(net, lo) >= t:
        hi, step = lo, step * 2
        lo = max(1, head - step)
    while lo < hi:
        mid = (lo + hi) // 2
        if block_time(net, mid) < t:
            lo = mid + 1
        else:
            hi = mid
    return lo


def get_logs(net, flt, frm, to, step=None):
    urls = NETS[net][3] or NETS[net][0]
    step = step or NETS[net][4]
    out, b = [], frm
    while b <= to:
        e = min(b + step - 1, to)
        try:
            out += rpc(urls, "eth_getLogs", [dict(flt, fromBlock=hex(b), toBlock=hex(e))])
        except RuntimeError:
            if step > 50:
                step //= 4
                continue
            raise
        b = e + 1
    return out


CACHE = pathlib.Path("/tmp") / "elsewhere-in-reach-cache.json"


def cached(key, fn):
    """Drains found on one network are kept between runs, so a run cut short resumes where it stopped."""
    data = json.loads(CACHE.read_text()) if CACHE.exists() else {}
    if key not in data:
        data[key] = fn()
        CACHE.write_text(json.dumps(data))
    return data[key]


# ------------------------------------------------------------------ prices

_prices = {}


def price(net, token, t):
    """USD price of a token at time t from DefiLlama, or None when DefiLlama has none."""
    key = ("coingecko:ethereum" if token == ETH else f"{NETS[net][1]}:{token.lower()}")
    if (key, t) in _prices:
        return _prices[(key, t)]
    url = f"https://coins.llama.fi/prices/historical/{t}/{key}?searchWidth=1h"
    for attempt in range(5):
        try:
            got = json.load(urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "curl/8"}),
                                                   timeout=30))["coins"].get(key)
            _prices[(key, t)] = (got["price"], got.get("decimals"), got.get("symbol")) if got else None
            return _prices[(key, t)]
        except Exception:  # noqa: BLE001
            time.sleep(2 + 2 * attempt)
    _prices[(key, t)] = None
    return None


def decimals(net, token, block):
    if token == ETH:
        return 18
    try:
        return int(call(net, token, SEL["decimals"], block), 16)
    except RuntimeError:
        return 18


def value(net, lost, t, block):
    """lost: {token: raw amount}. Returns (usd, rows, unpriced)."""
    usd, rows, unpriced = 0.0, [], 0
    for tok, amt in lost.items():
        if amt <= 0:
            continue
        p = price(net, tok, t)
        if not p:
            unpriced += 1
            rows.append({"token": tok, "raw": str(amt), "usd": None})
            continue
        dec = p[1] if p[1] is not None else decimals(net, tok, block)
        v = amt / 10**dec * p[0]
        usd += v
        rows.append({"token": tok, "symbol": p[2], "amount": amt / 10**dec, "usd": round(v, 2)})
    return usd, rows, unpriced


# ------------------------------------------------------------------ victims' balances around one tx

def balancer_lost(net, vault, pool_ids, block):
    lost = Counter()
    for pid in pool_ids:
        pool = "0x" + pid[2:42]
        before = words(call(net, vault, SEL["getPoolTokens"] + pid[2:], block - 1))
        after = words(call(net, vault, SEL["getPoolTokens"] + pid[2:], block))

        def parse(w):
            n = int(w[3], 16)
            toks = ["0x" + w[4 + i][-40:] for i in range(n)]
            at = int(w[1], 16) // 32
            return dict(zip(toks, (int(w[at + 1 + i], 16) for i in range(n))))
        b, a = parse(before), parse(after)
        for tok in b:
            if tok.lower() == pool.lower():
                continue  # a composable pool lists its own pool token; that is not a holding
            lost[tok.lower()] += b[tok] - a.get(tok, 0)
    return lost


def erc20_bal(net, token, holder, block):
    if token == ETH:
        return int(rpc(NETS[net][0], "eth_getBalance", [holder, hex(block)]), 16)
    return int(call(net, token, SEL["balanceOf"] + pad(holder), block), 16)


def pools_lost(net, pools, block):
    lost = Counter()
    for p in pools:
        for s in ("token0", "token1"):
            tok = "0x" + call(net, p, SEL[s], block)[-40:]
            lost[tok.lower()] += erc20_bal(net, tok, p, block - 1) - erc20_bal(net, tok, p, block)
    return lost


def curve_lost(net, pool, block):
    lost = Counter()
    for i in range(4):
        try:
            tok = "0x" + call(net, pool, SEL["coins"] + pad(hex(i)), block)[-40:]
        except RuntimeError:
            break
        b = int(call(net, pool, SEL["balances"] + pad(hex(i)), block - 1), 16)
        a = int(call(net, pool, SEL["balances"] + pad(hex(i)), block), 16)
        lost[tok.lower()] += b - a
    return lost


def transfers_to_sender(net, tx):
    """Tokens the transaction's sender received in it, net of what it sent: for a drain paid straight to the
    attacker's wallet out of contracts whose balances are not otherwise read."""
    got = Counter()
    rec = rpc(NETS[net][0], "eth_getTransactionReceipt", [tx])
    me = rec["from"].lower()[2:]
    for lg in rec["logs"]:
        if not lg["topics"] or lg["topics"][0] != TRANSFER or len(lg["topics"]) != 3:
            continue
        if lg["topics"][2][-40:] == me:
            got[lg["address"].lower()] += int(lg["data"], 16)
        if lg["topics"][1][-40:] == me:
            got[lg["address"].lower()] -= int(lg["data"], 16)
    return got


# ------------------------------------------------------------------ finding the drains with the watcher's rules

def balancer_drains_on(net, alarm_t, alarm_tx):
    t0, t1 = 1762155600, 1762173600  # 07:40 -> 12:40 UTC, 3 Nov 2025
    vault = VAULTS.get(net, BAL_VAULT)
    frm, to = block_at(net, t0), block_at(net, t1)
    logs = get_logs(net, {"address": vault, "topics": [VAULT_SWAP]}, frm, to)
    per, blk = defaultdict(Counter), {}
    for lg in logs:
        per[lg["transactionHash"]][lg["topics"][1]] += 1
        blk[lg["transactionHash"]] = int(lg["blockNumber"], 16)
    out = []
    for tx, c in per.items():
        hit = [pid for pid, k in c.items() if k >= 20]
        if not hit or tx == alarm_tx:
            continue
        t = block_time(net, blk[tx])
        if t < alarm_t:
            continue
        out.append({"net": net, "tx": tx, "block": blk[tx], "t": t, "victims": hit, "kind": "balancer",
                    "vault": vault})
    print(f"balancer {net}: {len(per)} txs, {len(out)} drains after the alarm", flush=True)
    return out


def kyber_drains_on(net, alarm_t, alarm_tx):
    frm, to = block_at(net, alarm_t - 60), block_at(net, alarm_t + 3 * 3600)
    per = defaultdict(lambda: defaultdict(Counter))
    blk = {}
    for topic in (CL_MINT, CL_BURN):
        for lg in get_logs(net, {"topics": [topic]}, frm, to, step=min(500, NETS[net][4])):
            per[lg["transactionHash"]][lg["address"].lower()][topic] += 1
            blk[lg["transactionHash"]] = int(lg["blockNumber"], 16)
    out = []
    for tx, pools in per.items():
        both = [p for p, c in pools.items() if c[CL_MINT] and c[CL_BURN]]
        if len(both) < 3 or tx == alarm_tx:
            continue
        rec = rpc(NETS[net][0], "eth_getTransactionReceipt", [tx])
        swaps = Counter(lg["address"].lower() for lg in rec["logs"] if lg["topics"] and lg["topics"][0] == CL_SWAP)
        hit = [p for p in both if swaps[p] >= 2]
        if len(hit) < 3:
            continue
        t = block_time(net, blk[tx])
        if t < alarm_t:
            continue
        out.append({"net": net, "tx": tx, "block": blk[tx], "t": t, "victims": hit, "kind": "pools"})
    print(f"kyber {net}: {len(per)} txs with Mint or Burn, {len(out)} drains after the alarm", flush=True)
    return out


def balancer_drains(alarm_t, alarm_tx):
    return [d for net in ("Ethereum", "Base", "Arbitrum", "Optimism", "Polygon", "Sonic", "Berachain")
            for d in cached(f"balancer:{net}", lambda net=net: balancer_drains_on(net, alarm_t, alarm_tx))]


def kyber_drains(alarm_t, alarm_tx):
    return [d for net in ("Ethereum", "Base", "Arbitrum", "Optimism", "Polygon", "Avalanche")
            for d in cached(f"kyber:{net}", lambda net=net: kyber_drains_on(net, alarm_t, alarm_tx))]


def main():
    rows = []
    bal = json.loads((INC / "balancer-2025-11-03.json").read_text())
    kyb = json.loads((INC / "kyber-2023-11-22.json").read_text())
    crv = json.loads((INC / "curve-2023-07-30.json").read_text())
    cc = json.loads((INC / "crosscurve-2026-02-01.json").read_text())

    found = [("Balancer V2 and its copies", "balancer-2025-11-03", bal["alarm"], d)
             for d in balancer_drains(bal["alarm"]["timestamp"], bal["alarm"]["tx"])]
    found += [("KyberSwap Elastic", "kyber-2023-11-22", kyb["alarm"], d)
              for d in kyber_drains(kyb["alarm"]["timestamp"], kyb["alarm"]["tx"])]
    first = crv["drains"][0]
    for d in crv["drains"][1:]:
        found.append(("Curve", "curve-2023-07-30", {"timestamp": first["timestamp"], "chain": "Ethereum"},
                      {"net": "Ethereum", "tx": d["tx"], "block": d["block"], "t": d["timestamp"],
                       "victims": [d["address"]], "kind": "curve", "label": f"{d['pool']} ({d['team']})"}))
    for a in cc["arrivals"]:
        found.append(("CrossCurve", "crosscurve-2026-02-01", cc["alarm"],
                      {"net": a["chain"], "tx": a["tx"], "block": a["block"], "t": a["timestamp"],
                       "victims": [CROSSCURVE_RECEIVER],
                       "kind": "transfers"}))

    # Drains in the same block are measured together: balances are read block to block, so two drains of one pool
    # in one block, measured one by one, would each count the whole block's loss.
    groups = {}
    for proto, inc, alarm, d in found:
        k = (inc, d["net"], d["block"])
        if k not in groups:
            groups[k] = (proto, inc, alarm, dict(d, txs=[d["tx"]], victims=list(d["victims"])))
        else:
            g = groups[k][3]
            g["txs"].append(d["tx"])
            g["victims"] += [v for v in d["victims"] if v not in g["victims"]]
    for proto, inc, alarm, d in groups.values():
        net = d["net"]

        def measure(d=d, net=net):
            if d["kind"] == "balancer":
                lost = balancer_lost(net, d["vault"], d["victims"], d["block"])
            elif d["kind"] == "pools":
                lost = pools_lost(net, d["victims"], d["block"])
            elif d["kind"] == "curve":
                lost = curve_lost(net, d["victims"][0], d["block"])
            else:
                lost = Counter()
                for tx in d["txs"]:
                    lost.update(transfers_to_sender(net, tx))
            return value(net, lost, d["t"], d["block"])
        usd, toks, unpriced = cached(f"block:{inc}:{net}:{d['block']}", measure)
        rows.append({"incident": inc, "protocol": proto, "chain": net, "reactiveServes": NETS[net][2],
                     "txs": d["txs"], "block": d["block"], "timestamp": d["t"], "kind": d["kind"],
                     "utc": datetime.datetime.fromtimestamp(d["t"], datetime.UTC).strftime("%Y-%m-%d %H:%M:%S"),
                     "secondsAfterFirstAlarm": d["t"] - alarm["timestamp"], "victims": d["victims"],
                     "label": d.get("label"), "usd": round(usd, 2), "tokens": toks, "unpricedTokens": unpriced})
        print(f"{proto} {net} block {d['block']} ({len(d['txs'])} tx) +{d['t'] - alarm['timestamp']} s  ${usd:,.0f}"
              f"{f' ({unpriced} unpriced)' if unpriced else ''}", flush=True)

    rows.sort(key=lambda r: (r["incident"], r["timestamp"]))
    total = sum(r["usd"] for r in rows)
    served = sum(r["usd"] for r in rows if r["reactiveServes"])
    by = defaultdict(float)
    for r in rows:
        by[r["incident"]] += r["usd"]
    out = {"measuredAt": datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
           "what": "value that left the victims in the drain transactions after the one the watcher's rule first "
                   "fires on, measured block by block from the victims' balances (CrossCurve: tokens paid to the "
                   "sender), priced at the block's time (DefiLlama historical prices); a token with no price counts "
                   "as nothing",
           "drains": sum(len(r["txs"]) for r in rows), "blocks": len(rows), "usd": round(total, 2), "usdOnNetworksReactiveServes": round(served, 2),
           "byIncident": {k: round(v, 2) for k, v in by.items()}, "rows": rows}
    (ROOT / "site" / "data" / "in-reach.json").write_text(json.dumps(out, indent=1) + "\n")
    print(f"{out['drains']} drains in {len(rows)} blocks after the first alarm: ${total:,.0f} (${served:,.0f} on networks Reactive serves)")


if __name__ == "__main__":
    main()
