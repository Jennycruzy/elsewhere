#!/usr/bin/env python3
"""Fires the public drain for visitors who have no wallet, so anyone can watch the whole loop from a browser.

  python3 ops/relay.py      # serves POST /api/drain?net=base|unichain on 127.0.0.1:8799 (nginx proxies /api/)

The relay can do exactly one thing: call `drain()` on the PublicDrain contract of the network asked for. The contract
already lets one drain through every two minutes for everyone; the relay checks that before it spends gas, and also
lets each visitor fire once a minute. It answers with the drain's transaction hash and block, and the page reads every
later step (the alarm on Lasna, both exits) straight from the chains, the same way it does for a wallet drain.

Env: RELAY_PRIVATE_KEY (an address with a little test ETH on both networks, nothing else), optionally RELAY_PORT,
RPC_BASE_SEPOLIA, RPC_UNICHAIN_SEPOLIA. Needs `cast` on PATH. Reads deployments/ from this repository.
"""
import json
import os
import pathlib
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

from sender import Sender, rpc_call

ROOT = pathlib.Path(__file__).resolve().parent.parent
NETS = {
    "base": (84532, os.environ.get("RPC_BASE_SEPOLIA", "https://sepolia.base.org")),
    "unichain": (1301, os.environ.get("RPC_UNICHAIN_SEPOLIA", "https://sepolia.unichain.org")),
}
DRAINS = {n: json.loads((ROOT / "deployments" / f"{cid}.json").read_text())["publicDrain"] for n, (cid, _) in NETS.items()}
PER_VISITOR = 60  # seconds between two drains from the same visitor
_last_by_visitor = {}
_firing = threading.Lock()  # check-then-send as one step, so two visitors can't both pass the cooldown check


def say(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime()), msg, flush=True)


def wait_left(net):
    """Seconds until the contract lets the next drain through (0 = ready), read from the chain's own clock."""
    _, rpc = NETS[net]
    next_at = int(rpc_call(rpc, "eth_call", [{"to": DRAINS[net], "data": "0x40d39441"}, "latest"]), 16)  # nextAt()
    now = int(rpc_call(rpc, "eth_getBlockByNumber", ["latest", False])["timestamp"], 16)
    return max(0, next_at - now)


class Handler(BaseHTTPRequestHandler):
    sender = None

    def answer(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):  # noqa: N802
        url = urlparse(self.path)
        if url.path != "/api/drain":
            return self.answer(404, {"error": "not found"})
        net = parse_qs(url.query).get("net", [""])[0]
        if net not in NETS:
            return self.answer(400, {"error": "net must be base or unichain"})
        visitor = self.headers.get("X-Real-IP") or self.client_address[0]
        since = time.time() - _last_by_visitor.get(visitor, 0)
        if since < PER_VISITOR:
            return self.answer(429, {"error": "one drain a minute per visitor", "wait": int(PER_VISITOR - since) + 1})
        with _firing:
            try:
                left = wait_left(net)
                if left:
                    return self.answer(429, {"error": "someone fired one recently", "wait": left})
                _last_by_visitor[visitor] = time.time()
                _, rpc = NETS[net]
                tx = self.sender.send(rpc, DRAINS[net], "drain()")
                block = int(rpc_call(rpc, "eth_getTransactionReceipt", [tx])["blockNumber"], 16)
                say(f"{net} drain {tx} block {block}")
                return self.answer(200, {"net": net, "hash": tx, "block": block})
            except Exception as e:  # noqa: BLE001
                say(f"{net} drain failed: {e}")
                try:
                    left = wait_left(net)
                except Exception:  # noqa: BLE001
                    left = 0
                if left:
                    return self.answer(429, {"error": "someone fired one a moment ago", "wait": left})
                return self.answer(502, {"error": "the drain could not be sent; try again in a minute"})

    def log_message(self, *args):  # requests are logged by say(), without addresses
        pass


def main():
    Handler.sender = Sender(os.environ["RELAY_PRIVATE_KEY"])
    port = int(os.environ.get("RELAY_PORT", "8799"))
    say(f"relay {Handler.sender.address} on 127.0.0.1:{port}, drains {DRAINS}")
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()


if __name__ == "__main__":
    main()
