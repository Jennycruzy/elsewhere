"""Nonce-safe transaction sending through `cast`, shared by the keeper and the drain relay.

Public load-balanced RPCs can report a nonce from before our last transaction; a plain `cast send` then fails
("replacement transaction underpriced") or waits on the wrong hash. A Sender signs with an explicit nonce (the larger
of the RPC's count and its own), publishes, and waits on that exact hash. Publishing the same signed bytes again can
never send it twice.
"""
import json
import subprocess
import threading
import time
import urllib.request


def rpc_call(url, method, params):
    req = urllib.request.Request(url, json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode(),
                                 {"Content-Type": "application/json", "User-Agent": "curl/8"})
    out = json.load(urllib.request.urlopen(req, timeout=30))
    if "error" in out:
        raise RuntimeError(out["error"])
    return out["result"]


class Sender:
    def __init__(self, key):
        self.key = key
        self._next = {}  # rpc url -> next nonce we know is free
        self._lock = threading.Lock()
        self.address = self.cast("wallet", "address", "--private-key", key)

    def cast(self, *args):
        r = subprocess.run(["cast", *args], capture_output=True, text=True, timeout=120)
        if r.returncode != 0:
            err = (r.stderr.strip() or r.stdout.strip())
            if self.key:  # never let the key reach a log
                err = err.replace(self.key, "<key>").replace(self.key.removeprefix("0x"), "<key>")
            raise RuntimeError(err[-300:])
        return r.stdout.strip()

    def send(self, rpc, to, sig, *args):
        """Send one transaction and return its hash once it is mined with status 1 (raises otherwise)."""
        with self._lock:  # one transaction in flight per sender, so nonces never race
            for _ in range(6):
                nonce = max(int(rpc_call(rpc, "eth_getTransactionCount", [self.address, "pending"]), 16),
                            self._next.get(rpc, 0))
                raw = self.cast("mktx", to, sig, *map(str, args), "--nonce", str(nonce), "--rpc-url", rpc,
                                "--private-key", self.key)
                tx = self.cast("keccak", raw)
                subprocess.run(["cast", "publish", raw, "--async", "--rpc-url", rpc], capture_output=True, text=True,
                               timeout=60)
                taken_for = 0
                for _ in range(90):
                    r = rpc_call(rpc, "eth_getTransactionReceipt", [tx])
                    if r:
                        self._next[rpc] = nonce + 1
                        if r["status"] != "0x1":
                            raise RuntimeError(f"{sig} reverted: {tx}")
                        return tx
                    # nonce used but no receipt for ours: a lagging backend for a moment, or really another tx
                    if int(rpc_call(rpc, "eth_getTransactionCount", [self.address, "latest"]), 16) > nonce:
                        taken_for += 1
                        if taken_for >= 10:
                            self._next[rpc] = nonce + 1
                            break
                    else:
                        taken_for = 0
                    time.sleep(1)
                else:
                    raise RuntimeError(f"{sig}: no receipt for {tx} after 90 s")
            raise RuntimeError(f"{sig}: could not get a transaction in after 6 tries")
