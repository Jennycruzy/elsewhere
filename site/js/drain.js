// Run a drain: a visitor fires the drain pattern from their own wallet, then watches the whole loop land from chain
// logs alone: the drain block, the watcher's Alarm on Reactive Lasna, and the vault's exit on both test networks.
// With no wallet, the same view follows the most recent drain anyone fired.
import { NETWORKS, TOPIC, SEL, rpc, call, word, big, bool, short, deployments } from "./chain.js";
import { connect, send, txLink } from "./wallet.js";

const $ = (s) => document.querySelector(s);
const deps = await deployments("../../");
const NETS = ["base", "unichain"];
const S = { drain: "0x9890220b", nextAt: "0x40d39441", cooldown: "0x787a08a6", runs: "0xb5b24fd4" };
const DRAINED = "0xf7b7fbaee3268dd381add14c9f41fae5b8388698d24a630d07d7632e6bb915f3";
const SPAN = { base: 100, unichain: 100, lasna: 1000 }; // the public RPCs refuse wider log reads (Base answers 413)
const RATE = { base: 5, unichain: 1, lasna: 1 }; // blocks per second, measured; only used to guess, then checked
const BLOCKSCOUT = { base: "https://base-sepolia.blockscout.com", unichain: "https://unichain-sepolia.blockscout.com" };

let net = "base";
let account = null;
let following = 0; // bumps to cancel an older follow when a new one starts
let relayBusy = false; // the relay button is sending or following its drain

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const head = async (n) => parseInt(await rpc(n, "eth_blockNumber"), 16);
// A block someone else just reported (the relay's drain) can be a moment ahead of the public RPC this page reads:
// ask again until it is there.
async function timeOf(n, b) {
  for (let i = 0; i < 30; i++) {
    const blk = await rpc(n, "eth_getBlockByNumber", ["0x" + b.toString(16), false]).catch(() => null);
    if (blk) return parseInt(blk.timestamp, 16);
    await sleep(500);
  }
  throw new Error(`Block ${b} on ${NETWORKS[n].name} did not appear on the public RPC within 15 s.`);
}
const drainOf = (n) => deps[n].publicDrain;

function log(html, bad = false) {
  const p = document.createElement("p");
  if (bad) p.className = "bad";
  p.innerHTML = html;
  $("#log").prepend(p);
  return p;
}

// The first block at or after unix time `ts` (blocks have whole-second times).
async function blockAt(n, ts) {
  const h = await head(n);
  const now = await timeOf(n, h);
  let hi = h;
  let lo = Math.max(0, h - Math.ceil((now - ts + 30) * RATE[n] * 1.5));
  while (lo > 0 && (await timeOf(n, lo)) > ts) lo = Math.max(0, lo - (hi - lo));
  while (lo < hi) {
    const mid = Math.floor((lo + hi) / 2);
    if ((await timeOf(n, mid)) < ts) lo = mid + 1;
    else hi = mid;
  }
  return lo;
}

// Reads a contract's logs forward from `from`, a window at a time, until one matches.
function finder(n, address, topic0, match, from) {
  let next = from;
  return async () => {
    const h = await head(n);
    while (next <= h) {
      const to = Math.min(next + SPAN[n] - 1, h);
      const logs = await rpc(n, "eth_getLogs", [{ address, topics: [topic0], fromBlock: "0x" + next.toString(16), toBlock: "0x" + to.toString(16) }]);
      const hit = logs.find(match);
      if (hit) return hit;
      next = to + 1;
    }
    return null;
  };
}

const dataWord = (log, i) => BigInt("0x" + log.data.slice(2 + 64 * i, 2 + 64 * (i + 1)));

// ---------------------------------------------------------------- the timeline

function rows(origin) {
  const other = NETS.find((n) => n !== origin);
  return [
    { id: "drain", what: `Drain on ${NETWORKS[origin].name}`, sub: "three watched pools, one transaction" },
    { id: "alarm", what: "Alarm on Reactive Lasna", sub: "the watcher matched the pattern" },
    { id: `exit-${origin}`, what: `Exit on ${NETWORKS[origin].name}`, sub: "the vault on the drained network" },
    { id: `exit-${other}`, what: `Exit on ${NETWORKS[other].name}`, sub: "the vault on the other network" },
  ];
}

function drawTimeline(origin) {
  $("#timeline").innerHTML = rows(origin)
    .map((r) => `<li class="tl" id="tl-${r.id}"><span class="tl-t mono">–</span><span class="tl-what"><strong>${r.what}</strong><span class="dim">${r.sub}</span></span><span class="tl-tx mono"></span></li>`)
    .join("");
}

// Base Sepolia makes exactly five blocks a second under whole-second timestamps, Unichain Sepolia one: a block's slot
// time is its timestamp plus one step for every earlier block with the same timestamp. Lasna's spacing varies.
const GRID_MS = { base: 200, unichain: 1000 };
async function blockMs(n, b) {
  const step = GRID_MS[n];
  const ts = await timeOf(n, b);
  let k = 0;
  while (k < 1000 / step - 1 && (await timeOf(n, b - k - 1)) === ts) k++;
  return ts * 1000 + k * step;
}
const fmtMs = (v) => `${v < 0 ? "−" : "+"}${Math.abs(v).toLocaleString("en-US")} ms`;

function mark(id, seconds, n, hash, extra = "", ms) {
  const li = $(`#tl-${id}`);
  if (!li) return;
  li.classList.add("hit");
  li.querySelector(".tl-t").textContent =
    id === "drain" ? "0 ms" : ms !== undefined ? fmtMs(ms) : seconds < 0 ? `−${-seconds} s` : `+${seconds} s`;
  // A block on another network can carry a time a second earlier: the networks' clocks are not in step.
  const skew = seconds < 0 ? ` <span class="dim">clocks a second apart</span>` : "";
  li.querySelector(".tl-tx").innerHTML = `${txLink(n === "lasna" ? "lasna" : n, hash)}${extra}${skew}`;
}

// Follow one drain to its end: alarm on Lasna and an exit on both networks, or five minutes.
async function follow(origin, tx, originBlock, starts) {
  const me = ++following;
  drawTimeline(origin);
  const t0 = await timeOf(origin, originBlock);
  const t0ms = await blockMs(origin, originBlock);
  mark("drain", 0, origin, tx, ` <span class="dim">${new Date(t0 * 1000).toISOString().slice(11, 19)} UTC</span>`);
  $("#verdict").textContent = "Watching the chains…";
  const txn = BigInt(tx);
  const finders = {
    alarm: finder("lasna", deps.lasna.watcher, TOPIC.alarm, (l) => dataWord(l, 0) === txn, starts.lasna),
  };
  for (const n of NETS) finders[`exit-${n}`] = finder(n, deps[n].vault, TOPIC.exited, (l) => dataWord(l, 1) === txn, starts[n]);
  const done = {};
  const clock = setInterval(() => {
    if (me !== following) return clearInterval(clock);
    const s = Math.max(0, Math.floor(Date.now() / 1000 - t0));
    document.querySelectorAll(".tl:not(.hit) .tl-t").forEach((e) => (e.textContent = `${s} s…`));
  }, 250);
  const deadline = Date.now() + 300000;
  while (me === following && Object.keys(done).length < 3 && Date.now() < deadline) {
    for (const [id, find] of Object.entries(finders)) {
      if (done[id]) continue;
      const l = await find().catch(() => null);
      if (!l) continue;
      const n = id === "alarm" ? "lasna" : id.slice(5);
      const secs = (await timeOf(n, parseInt(l.blockNumber, 16))) - t0;
      const ms = id === "alarm" ? undefined : (await blockMs(n, parseInt(l.blockNumber, 16))) - t0ms;
      done[id] = ms ?? secs * 1000;
      const pulled = id === "alarm" ? "" : ` <span class="dim">${Number(dataWord(l, 2))} pool${dataWord(l, 2) === 1n ? "" : "s"} pulled</span>`;
      mark(id, secs, n, l.transactionHash, pulled, ms);
    }
    await sleep(1000);
  }
  clearInterval(clock);
  if (me !== following) return;
  const exits = NETS.map((n) => done[`exit-${n}`]).filter((x) => x !== undefined);
  if (exits.length === 2) {
    $("#verdict").innerHTML = `Out on both networks <strong>${Math.max(...exits).toLocaleString("en-US")} ms</strong> after the drain block. Every line above is a transaction you can open.`;
  } else {
    $("#verdict").textContent = "Not every step landed within five minutes. The status page shows whether the watcher and vaults are armed.";
    document.querySelectorAll(".tl:not(.hit) .tl-t").forEach((e) => (e.textContent = "none"));
  }
  await refresh();
}

// ---------------------------------------------------------------- state

async function poolsOut(n) {
  const outs = await Promise.all(
    deps[n].pools.map(async (p) => {
      const hex = await call(n, deps[n].vault, SEL.pool + word(p));
      return big("0x" + hex.slice(66, 130)) !== 0n;
    }),
  );
  return outs.filter(Boolean).length;
}

async function refresh() {
  const d = drainOf(net);
  if (!d) {
    $("#fire").disabled = true;
    $("#fire-note").textContent = "The public drain is not deployed on this network yet.";
    return;
  }
  const [nextHex, runsHex, armed, outB, outU, h] = await Promise.all([
    call(net, d, S.nextAt),
    call(net, d, S.runs),
    call(net, deps[net].vault, SEL.armed),
    poolsOut("base"),
    poolsOut("unichain"),
    head(net),
  ]);
  const chainNow = await timeOf(net, h);
  const next = Number(big(nextHex));
  const wait = next ? Math.max(0, next - chainNow) : 0;
  $("[data-armed-lamp]").className = `lamp ${bool(armed) ? "on" : "off"}`;
  $("#state").innerHTML = `<div><dt>Drains fired here</dt><dd>${Number(big(runsHex))}</dd></div>
    <div><dt>Vault pools out now</dt><dd>Base ${outB} of ${deps.base.pools.length} · Unichain ${outU} of ${deps.unichain.pools.length}</dd></div>
    <div><dt>Next drain</dt><dd>${wait ? `in ${wait} s (one every ${Number(big(await call(net, d, S.cooldown)))} s, for everyone)` : "ready now"}</dd></div>`;
  $("#fire").disabled = !account || wait > 0;
  if (!relayBusy) {
    $("#relay-fire").disabled = wait > 0;
    if (wait > 0) $("#relay-note").textContent = `Someone fired one recently; ready in ${wait} s.`;
    else if ($("#relay-note").textContent.startsWith("Someone")) $("#relay-note").textContent = "";
  }
  $("#fire-note").textContent = !account ? "" : wait > 0 ? `Someone fired one recently; ready in ${wait} s.` : "";
}

// The most recent drain anyone fired on either network, from the explorers' indexes.
async function latest() {
  let best = null;
  for (const n of NETS) {
    if (!drainOf(n)) continue;
    const r = await fetch(`${BLOCKSCOUT[n]}/api/v2/addresses/${drainOf(n)}/logs`).then((x) => x.json()).catch(() => null);
    const l = r?.items?.find((i) => i.topics?.[0] === DRAINED);
    if (!l) continue;
    const t = await timeOf(n, l.block_number);
    if (!best || t > best.t) best = { n, tx: l.transaction_hash, block: l.block_number, t };
  }
  return best;
}

async function startsAt(ts) {
  const [b, u, l] = await Promise.all([blockAt("base", ts), blockAt("unichain", ts), blockAt("lasna", ts - 5)]);
  return { base: b, unichain: u, lasna: l };
}

// ---------------------------------------------------------------- controls

$("#connect").addEventListener("click", async () => {
  try {
    account = await connect(net);
    $("#who").textContent = `Connected ${short(account)} on ${NETWORKS[net].name}`;
    $("#connect").textContent = "Connected";
    await refresh();
  } catch (e) {
    log(e.message || String(e), true);
  }
});

$("#fire").addEventListener("click", async (e) => {
  const btn = e.currentTarget;
  btn.disabled = true;
  try {
    // Where to start reading on every chain: the heads just before the drain is sent.
    const [b, u, l] = await Promise.all([head("base"), head("unichain"), head("lasna")]);
    const r = await send(net, account, drainOf(net), S.drain, `Drain on ${NETWORKS[net].name}`, log);
    await follow(net, r.hash, r.block, { base: b, unichain: u, lasna: l });
  } catch (err) {
    log(err.message || String(err), true);
    await refresh().catch(() => {});
  }
});

// No wallet: the site's relay sends drain() and hands back the hash; everything after is read from the chains.
$("#relay-fire").addEventListener("click", async (e) => {
  const btn = e.currentTarget;
  btn.disabled = true;
  relayBusy = true;
  const note = $("#relay-note");
  note.textContent = `Sending the drain on ${NETWORKS[net].name}…`;
  try {
    const [b, u, l] = await Promise.all([head("base"), head("unichain"), head("lasna")]);
    const res = await fetch(`/api/drain?net=${net}`, { method: "POST" });
    const body = await res.json().catch(() => ({}));
    if (!res.ok) {
      note.textContent = body.wait ? `${body.error}: ready again in ${body.wait} s.` : body.error || `The relay answered ${res.status}.`;
      return;
    }
    note.innerHTML = `Sent by the relay: ${txLink(body.net, body.hash)}. Now reading the chains.`;
    await follow(body.net, body.hash, body.block, { base: b, unichain: u, lasna: l });
    note.textContent = "";
  } catch (err) {
    note.textContent = "";
    log(err.message || String(err), true);
  } finally {
    relayBusy = false;
    btn.disabled = false;
    await refresh().catch(() => {});
  }
});

$("#watch-latest").addEventListener("click", async (e) => {
  const btn = e.currentTarget; // currentTarget is null again once the event has been dispatched
  btn.disabled = true;
  try {
    const d = await latest();
    if (!d) return log("No drain has been fired yet.");
    await follow(d.n, d.tx, d.block, await startsAt(d.t));
  } catch (err) {
    log(err.message || String(err), true);
  } finally {
    btn.disabled = false;
  }
});

document.querySelectorAll(".net").forEach((b) =>
  b.addEventListener("click", async () => {
    net = b.dataset.net;
    document.querySelectorAll(".net").forEach((x) => {
      x.classList.toggle("on", x === b);
      x.setAttribute("aria-selected", x === b);
    });
    $("#relay-fire").textContent = `Fire it for me on ${NETWORKS[net].name}`;
    if (!following) drawTimeline(net);
    if (account) $("#who").textContent = `Connected ${short(account)} on ${NETWORKS[net].name}`;
    await refresh().catch((err) => log(err.message, true));
  }),
);

drawTimeline(net);
await refresh().catch((e) => log(e.message, true));
setInterval(() => refresh().catch(() => {}), 15000);
