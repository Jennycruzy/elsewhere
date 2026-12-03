#!/usr/bin/env python3
"""Puts the watched pools back after every exit, so the next drain (anyone's) pulls real liquidity again.

The vault lets a pool back in only after `reentryDelay` and only when the owner or a shareholder of that pool asks.
The keeper is an ordinary shareholder: `setup` gives it a token's worth of shares in each watched pool on both
networks, from the tokens' public faucets. It holds no owner rights on anything.

  python3 ops/keeper.py setup   # once: faucet, approve, deposit 1 of each token into every watched pool
  python3 ops/keeper.py run     # forever: re-enter any pool that is out and past the delay, checking every 5 s

Env: KEEPER_PRIVATE_KEY (and optionally KEEPER_NETS=base,unichain, RPC_BASE_SEPOLIA, RPC_UNICHAIN_SEPOLIA). Needs `cast` on PATH. Reads deployments/ from this repository.
"""
import json
import os
import pathlib
import subprocess
import sys
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
NETS = {
    "base": (84532, os.environ.get("RPC_BASE_SEPOLIA", "https://sepolia.base.org")),
    "unichain": (1301, os.environ.get("RPC_UNICHAIN_SEPOLIA", "https://sepolia.unichain.org")),
}
if os.environ.get("KEEPER_NETS"):  # e.g. KEEPER_NETS=base to run on one network
    NETS = {k: v for k, v in NETS.items() if k in os.environ["KEEPER_NETS"].split(",")}
POOL = ("pool(address)((bool,bool,uint256,address,address,uint24,int24,int24,uint256,uint256,uint256,uint256,"
        "uint64,uint256))")
ONE = 10**18


def say(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime()), msg, flush=True)


def cast(*args):
    r = subprocess.run(["cast", *args], capture_output=True, text=True, timeout=120)
    if r.returncode != 0:
        err = r.stderr.strip()
        key = os.environ.get("KEEPER_PRIVATE_KEY", "")
        if key:
            err = err.replace(key, "<key>").replace(key.removeprefix("0x"), "<key>")
        raise RuntimeError(err[-300:])
    return r.stdout.strip()


def num(s):
    return int(s.split()[0])


_next_nonce = {}


def rpc_call(url, method, params):
    req = urllib.request.Request(url, json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode(),
                                 {"Content-Type": "application/json", "User-Agent": "curl/8"})
    out = json.load(urllib.request.urlopen(req, timeout=30))
    if "error" in out:
        raise RuntimeError(out["error"])
    return out["result"]


def send(rpc, to, sig, *args):
    """Sign with an explicit nonce (the larger of the RPC's count and our own), then wait on that exact hash.

    Public load-balanced RPCs can report a nonce from before our last transaction; a plain `cast send` then fails
    ("replacement transaction underpriced"). Publishing the same signed bytes again can never send it twice.
    """
    key = os.environ["KEEPER_PRIVATE_KEY"]
    addr = me()
    for _ in range(6):
        nonce = max(int(rpc_call(rpc, "eth_getTransactionCount", [addr, "pending"]), 16), _next_nonce.get(rpc, 0))
        raw = cast("mktx", to, sig, *map(str, args), "--nonce", str(nonce), "--rpc-url", rpc, "--private-key", key)
        tx = cast("keccak", raw)
        subprocess.run(["cast", "publish", raw, "--async", "--rpc-url", rpc], capture_output=True, text=True, timeout=60)
        taken_for = 0
        for _ in range(90):
            r = rpc_call(rpc, "eth_getTransactionReceipt", [tx])
            if r:
                _next_nonce[rpc] = nonce + 1
                if r["status"] != "0x1":
                    raise RuntimeError(f"{sig} reverted: {tx}")
                return tx
            # nonce used but no receipt for ours: a lagging backend for a moment, or really another tx after 10 s
            if int(rpc_call(rpc, "eth_getTransactionCount", [addr, "latest"]), 16) > nonce:
                taken_for += 1
                if taken_for >= 10:
                    _next_nonce[rpc] = nonce + 1
                    break
            else:
                taken_for = 0
            time.sleep(1)
        else:
            raise RuntimeError(f"{sig}: no receipt for {tx} after 90 s")
    raise RuntimeError(f"{sig}: could not get a transaction in after 6 tries")


def pool_state(rpc, vault, pool):
    f = [x.strip() for x in cast("call", vault, POOL, pool, "--rpc-url", rpc).strip("()").split(",")]
    return {"out": f[1] == "true", "token0": f[3], "token1": f[4], "exitedAt": num(f[12])}


def deployment(chain_id):
    return json.loads((ROOT / "deployments" / f"{chain_id}.json").read_text())


_me = None


def me():
    global _me
    if _me is None:
        _me = cast("wallet", "address", "--private-key", os.environ["KEEPER_PRIVATE_KEY"])
    return _me


def setup():
    keeper = me()
    say(f"keeper {keeper}")
    for name, (chain_id, rpc) in NETS.items():
        dep = deployment(chain_id)
        vault = dep["vault"]
        for pool in dep["pools"]:
            if num(cast("call", vault, "shares(address,address)(uint256)", pool, keeper, "--rpc-url", rpc)) > 0:
                say(f"{name} {pool}: already a shareholder")
                continue
            st = pool_state(rpc, vault, pool)
            if st["out"]:
                say(f"{name} {pool}: out right now; run setup again once it is back in")
                continue
            for token in (st["token0"], st["token1"]):
                if num(cast("call", token, "balanceOf(address)(uint256)", keeper, "--rpc-url", rpc)) < ONE:
                    send(rpc, token, "faucet()")
                if num(cast("call", token, "allowance(address,address)(uint256)", keeper, vault, "--rpc-url", rpc)) < ONE:
                    send(rpc, token, "approve(address,uint256)", vault, 2**256 - 1)
            tx = send(rpc, vault, "deposit(address,uint256,uint256,uint256,uint256)", pool, ONE, ONE, 0, 0)
            say(f"{name} {pool}: deposited 1 of each, {tx}")


def run():
    keeper = me()
    say(f"keeper {keeper} watching {', '.join(NETS)}")
    deps = {name: deployment(cid) for name, (cid, _) in NETS.items()}
    delays = {}
    while True:
        for name, (_, rpc) in NETS.items():
            dep = deps[name]
            try:
                if name not in delays:
                    delays[name] = num(cast("call", dep["vault"], "reentryDelay()(uint32)", "--rpc-url", rpc))
                now = num(cast("block", "latest", "--field", "timestamp", "--rpc-url", rpc))
                for pool in dep["pools"]:
                    st = pool_state(rpc, dep["vault"], pool)
                    if st["out"] and now >= st["exitedAt"] + delays[name]:
                        try:
                            tx = send(rpc, dep["vault"], "reenter(address,uint256,uint256)", pool, 0, 0)
                            say(f"{name} {pool}: back in, {tx}")
                        except RuntimeError as e:
                            # someone else (the owner's runner) may have put it back in the same block
                            if pool_state(rpc, dep["vault"], pool)["out"]:
                                say(f"{name} {pool}: re-entry failed: {e}")
            except Exception as e:  # noqa: BLE001  a public RPC hiccup must never stop the keeper
                say(f"{name}: {e}")
        time.sleep(5)


if __name__ == "__main__":
    {"setup": setup, "run": run}.get(sys.argv[1] if len(sys.argv) > 1 else "", lambda: sys.exit(__doc__))()
