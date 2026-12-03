// Read-only chain access from the browser: public JSON-RPC endpoints, no wallet, nothing signed.

export const NETWORKS = {
  lasna: { chainId: 5318007, name: "Reactive Lasna", rpc: "https://lasna-rpc.rnk.dev/", tx: "https://lasna.reactscan.net/tx/", address: "https://lasna.reactscan.net/address/" },
  base: { chainId: 84532, name: "Base Sepolia", rpc: "https://sepolia.base.org", tx: "https://base-sepolia.blockscout.com/tx/", address: "https://base-sepolia.blockscout.com/address/" },
  unichain: { chainId: 1301, name: "Unichain Sepolia", rpc: "https://sepolia.unichain.org", tx: "https://unichain-sepolia.blockscout.com/tx/", address: "https://unichain-sepolia.blockscout.com/address/" },
};

export const SYSTEM = "0x8888888888888888888888888888888888888888";

export const SEL = {
  armed: "0x2f411093",
  reserves: "0xd66bd524",
  debts: "0x2ecd4e7d",
  debt: "0x9b6c56ec",
  paused: "0x5c975abb",
  incidentCount: "0xa09b86ac",
  familyCount: "0x784f7a93",
  minReserve: "0x1b4a2001",
  pool: "0x156522a8",
};

export const TOPIC = {
  alarm: "0x07333f68679d1820a36b607875b3093fbf4d2941c5bf0d07308453397db708d1",
  exited: "0x4ff94b654c8e442c1e10506fd57b6f0b98974ddb5473704be01fb8c0d55e3cc3",
};

let id = 1;

export async function rpc(net, method, params = [], tries = 3) {
  const url = NETWORKS[net].rpc;
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(url, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ jsonrpc: "2.0", id: id++, method, params }),
      });
      const j = await r.json();
      if (j.error) throw new Error(j.error.message);
      return j.result;
    } catch (e) {
      if (i === tries - 1) throw e;
      await new Promise((res) => setTimeout(res, 400 * (i + 1)));
    }
  }
}

export const word = (addr) => addr.toLowerCase().replace(/^0x/, "").padStart(64, "0");

export async function call(net, to, data) {
  return rpc(net, "eth_call", [{ to, data }, "latest"]);
}

export const big = (hex) => (hex && hex !== "0x" ? BigInt(hex.slice(0, 66)) : 0n);
export const bool = (hex) => big(hex) !== 0n;
export const units = (wei, dp = 4) => Number(wei) / 1e18;

export async function loadJSON(path) {
  const r = await fetch(path, { cache: "no-cache" });
  if (!r.ok) throw new Error(`${path}: ${r.status}`);
  return r.json();
}

export function short(h, a = 6, b = 4) {
  return `${h.slice(0, a + 2)}…${h.slice(-b)}`;
}

// Is the whole system armed right now? Watcher funded and not in debt; both vaults armed.
export async function armedNow(deps) {
  const watcher = deps.lasna.watcher;
  const [res, debt, ...vaults] = await Promise.all([
    call("lasna", SYSTEM, SEL.reserves + word(watcher)),
    call("lasna", SYSTEM, SEL.debts + word(watcher)),
    call("base", deps.base.vault, SEL.armed),
    call("unichain", deps.unichain.vault, SEL.armed),
  ]);
  return { ok: big(res) > 0n && big(debt) === 0n && vaults.every(bool), reserve: big(res), debt: big(debt), vaults: vaults.map(bool) };
}

export async function deployments(base = "") {
  const [lasna, b, u] = await Promise.all([
    loadJSON(`${base}data/deployments/5318007.json`),
    loadJSON(`${base}data/deployments/84532.json`),
    loadJSON(`${base}data/deployments/1301.json`),
  ]);
  return { lasna, base: b, unichain: u };
}
