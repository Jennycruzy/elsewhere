// Try it: a judge deposits test tokens from their own wallet into the watched pool, and can withdraw any time.
// Reads go to public endpoints; writes go through the visitor's wallet (window.ethereum), one click per transaction.
import { NETWORKS, SEL, call, word, big, bool, short, deployments } from "./chain.js";

const $ = (s) => document.querySelector(s);
const deps = await deployments("../../");
const CHAIN_HEX = { base: "0x14a34", unichain: "0x515" };
const ADD_CHAIN = {
  base: { chainId: "0x14a34", chainName: "Base Sepolia", nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: ["https://sepolia.base.org"], blockExplorerUrls: ["https://base-sepolia.blockscout.com"] },
  unichain: { chainId: "0x515", chainName: "Unichain Sepolia", nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, rpcUrls: ["https://sepolia.unichain.org"], blockExplorerUrls: ["https://unichain-sepolia.blockscout.com"] },
};
const S = {
  faucet: "0xde5f72fd",
  approve: "0x095ea7b3",
  allowance: "0xdd62ed3e",
  balanceOf: "0x70a08231",
  deposit: "0x68936809",
  withdraw: "0xf3fef3a3",
  shares: "0x7df44647",
  symbol: "0x95d89b41",
  lastDrip: "0x0935f004",
  cooldown: "0x787a08a6",
};
const ONE = 10n ** 18n;
const uint = (n) => BigInt(n).toString(16).padStart(64, "0");

let net = "base";
let account = null;
let pool = null; // { address, token0, token1, sym0, sym1, out }

function log(html, bad = false) {
  const p = document.createElement("p");
  if (bad) p.className = "bad";
  p.innerHTML = html;
  $("#log").prepend(p);
  return p;
}

const fmt = (wei) => (Number(wei / 10n ** 14n) / 1e4).toLocaleString("en-GB", { maximumFractionDigits: 2 });
const txLink = (h) => `<a href="${NETWORKS[net].tx}${h}" target="_blank" rel="noopener">${short(h)}</a>`;

function decodeString(hex) {
  const b = hex.slice(2);
  const len = parseInt(b.slice(64, 128), 16);
  const bytes = b.slice(128, 128 + len * 2).match(/../g) || [];
  return new TextDecoder().decode(new Uint8Array(bytes.map((x) => parseInt(x, 16))));
}

async function loadPool() {
  const address = deps[net].pools[0];
  const hex = await call(net, deps[net].vault, SEL.pool + word(address));
  const w = (i) => hex.slice(2 + 64 * i, 2 + 64 * (i + 1));
  const token0 = "0x" + w(3).slice(24);
  const token1 = "0x" + w(4).slice(24);
  const [s0, s1] = await Promise.all([call(net, token0, S.symbol), call(net, token1, S.symbol)]);
  pool = { address, token0, token1, sym0: decodeString(s0), sym1: decodeString(s1), out: big("0x" + w(1)) !== 0n, total: big("0x" + w(9)) };
  $("#pool-line").innerHTML = `The vault adds your ${pool.sym0} and ${pool.sym1} to its Uniswap v3 position in pool
    <a href="${NETWORKS[net].address}${address}" target="_blank" rel="noopener">${short(address)}</a>, one of the four pools the
    watcher guards on ${NETWORKS[net].name}, and gives you shares.`;
}

async function refresh() {
  await loadPool();
  const armed = bool(await call(net, deps[net].vault, SEL.armed));
  $("[data-armed-lamp]").className = `lamp ${armed ? "on" : "off"}`;
  if (!account) {
    $("#balances").innerHTML = "";
    $("#position").innerHTML = `<div><dt>Pool</dt><dd>${pool.out ? "out, held" : "in the pool"}</dd></div><div><dt>Vault</dt><dd>${armed ? "armed" : "not armed"}</dd></div>`;
    return;
  }
  const [b0, b1, sh] = await Promise.all([
    call(net, pool.token0, S.balanceOf + word(account)),
    call(net, pool.token1, S.balanceOf + word(account)),
    call(net, deps[net].vault, S.shares + word(pool.address) + word(account)),
  ]);
  $("#balances").innerHTML = `<div><dt>${pool.sym0}</dt><dd>${fmt(big(b0))}</dd></div><div><dt>${pool.sym1}</dt><dd>${fmt(big(b1))}</dd></div>`;
  const shares = big(sh);
  const pct = pool.total > 0n ? Number((shares * 1000000n) / pool.total) / 10000 : 0;
  $("#position").innerHTML = `<div><dt>Your share of the pool</dt><dd>${shares === 0n ? "none" : pct < 0.01 ? "under 0.01%" : pct.toFixed(2) + "%"}</dd></div>
    <div><dt>Pool</dt><dd>${pool.out ? "out, held in the vault" : "in the pool"}</dd></div>
    <div><dt>Vault</dt><dd>${armed ? "armed" : "not armed"}</dd></div>`;
  $("#faucet").disabled = false;
  $("#deposit").disabled = pool.out;
  $("#deposit-note").textContent = pool.out ? "This pool is out after a drain; deposits open again when it is put back." : "";
  $("#withdraw").disabled = shares === 0n;
  $("#withdraw").dataset.shares = shares.toString();
  document.querySelectorAll(".step").forEach((s) => s.classList.remove("muted"));
}

// ---------------------------------------------------------------- wallet

const eth = () => window.ethereum;

async function ensureChain() {
  const want = CHAIN_HEX[net];
  const have = await eth().request({ method: "eth_chainId" });
  if (have.toLowerCase() === want) return;
  try {
    await eth().request({ method: "wallet_switchEthereumChain", params: [{ chainId: want }] });
  } catch (e) {
    if (e.code === 4902 || /Unrecognized|not added/i.test(e.message || "")) {
      await eth().request({ method: "wallet_addEthereumChain", params: [ADD_CHAIN[net]] });
    } else throw e;
  }
}

async function send(to, data, label) {
  await ensureChain();
  const hash = await eth().request({ method: "eth_sendTransaction", params: [{ from: account, to, data }] });
  const line = log(`${label}: waiting for ${txLink(hash)}`);
  for (let i = 0; i < 90; i++) {
    const r = await eth().request({ method: "eth_getTransactionReceipt", params: [hash] }).catch(() => null);
    if (r) {
      if (r.status !== "0x1") {
        line.remove();
        throw new Error(`${label} reverted (${short(hash)})`);
      }
      line.innerHTML = `${label}: confirmed ${txLink(hash)}`;
      return hash;
    }
    await new Promise((res) => setTimeout(res, 1000));
  }
  throw new Error(`${label} not confirmed after 90 s`);
}

async function guard(btn, fn) {
  btn.disabled = true;
  try {
    await fn();
  } catch (e) {
    log(e.message || String(e), true);
  } finally {
    await refresh().catch(() => {});
  }
}

$("#connect").addEventListener("click", async () => {
  if (!eth()) return log("No browser wallet found. Install one (MetaMask, Rabby, Coinbase Wallet) and reload.", true);
  try {
    [account] = await eth().request({ method: "eth_requestAccounts" });
    await ensureChain();
    $("#who").innerHTML = `Connected ${short(account)} on ${NETWORKS[net].name}`;
    $("#connect").textContent = "Connected";
    $("#s-connect").classList.add("done");
    await refresh();
  } catch (e) {
    log(e.message || String(e), true);
  }
});

$("#faucet").addEventListener("click", (e) =>
  guard(e.currentTarget, async () => {
    for (const [t, sym] of [[pool.token0, pool.sym0], [pool.token1, pool.sym1]]) {
      const [last, cd] = await Promise.all([call(net, t, S.lastDrip + word(account)), call(net, t, S.cooldown)]);
      const next = Number(big(last) + big(cd));
      if (big(last) !== 0n && next > Date.now() / 1000) {
        log(`${sym}: next faucet in ${Math.ceil((next - Date.now() / 1000) / 60)} min`);
        continue;
      }
      await send(t, S.faucet, `Faucet ${sym}`);
    }
    $("#s-tokens").classList.add("done");
  }),
);

$("#deposit").addEventListener("click", (e) =>
  guard(e.currentTarget, async () => {
    const n = BigInt(Math.max(1, Math.floor(Number($("#amount").value) || 0))) * ONE;
    const vault = deps[net].vault;
    for (const [t, sym] of [[pool.token0, pool.sym0], [pool.token1, pool.sym1]]) {
      const bal = big(await call(net, t, S.balanceOf + word(account)));
      if (bal < n) throw new Error(`Not enough ${sym}: take test tokens first (step 02).`);
      const allowance = big(await call(net, t, S.allowance + word(account) + word(vault)));
      if (allowance < n) await send(t, S.approve + word(vault) + uint(n), `Approve ${sym}`);
    }
    await send(vault, S.deposit + word(pool.address) + uint(n) + uint(n) + uint(0) + uint(0), "Deposit");
    $("#s-deposit").classList.add("done");
  }),
);

$("#withdraw").addEventListener("click", (e) =>
  guard(e.currentTarget, async () => {
    const shares = BigInt(e.currentTarget.dataset.shares || "0");
    if (shares === 0n) return;
    await send(deps[net].vault, S.withdraw + word(pool.address) + uint(shares), "Withdraw");
  }),
);

document.querySelectorAll(".net").forEach((b) =>
  b.addEventListener("click", async () => {
    net = b.dataset.net;
    document.querySelectorAll(".net").forEach((x) => {
      x.classList.toggle("on", x === b);
      x.setAttribute("aria-selected", x === b);
    });
    if (account) await ensureChain().catch((e) => log(e.message, true));
    if (account) $("#who").innerHTML = `Connected ${short(account)} on ${NETWORKS[net].name}`;
    await refresh();
  }),
);

document.querySelectorAll("#s-tokens, #s-deposit, #s-position").forEach((s) => s.classList.add("muted"));
await refresh();
setInterval(() => refresh().catch(() => {}), 15000);
