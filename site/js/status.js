import { NETWORKS, SYSTEM, SEL, TOPIC, rpc, call, word, big, bool, short, deployments, loadJSON } from "./chain.js";

const $ = (s) => document.querySelector(s);
const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const EVERY = 15000;
const EXIT_CONFIRMED = "0xc0b27b27945a441ea52fe0a2c43d186b85088f250107f68d780cfbfcc31d30bc";
const FAMILY = { 1: "Live drain pattern", 2: "KyberSwap replay", 3: "Balancer replay", 4: "CrossCurve replay" };
const POOL_KEYS = { 1: "pools", 2: "kyberReplayPools", 3: "balancerReplayPools", 4: "crosscurveReplayPools" };
const CHAIN_NET = { 84532: "base", 1301: "unichain" };
const BLOCKSCOUT = { base: "https://base-sepolia.blockscout.com", unichain: "https://unichain-sepolia.blockscout.com" };

const deps = await deployments("../");
const cost = await loadJSON("../data/cost.json").catch(() => null);
const perCycle = cost?.watcherReserve?.spentPerDrainCycle;
const a = (net, h, kind = "tx") => `<a href="${NETWORKS[net][kind]}${h}" target="_blank" rel="noopener">${short(h)}</a>`;
const eth = (wei, dp = 4) => (Number(wei) / 1e18).toFixed(dp);

// ---------------------------------------------------------------- panels

const last = {};
function kv(id, rows) {
  return `<dl class="kv">${rows
    .map(([k, v, key]) => {
      const changed = key && last[key] !== undefined && last[key] !== v;
      if (key) last[key] = v;
      return `<div><dt>${k}</dt><dd class="${changed ? "flash" : ""}">${v}</dd></div>`;
    })
    .join("")}</dl>`;
}

async function readVault(net) {
  const d = deps[net];
  const proxy = d.callbackProxy;
  const [armed, res, debt, minRes] = await Promise.all([
    call(net, d.vault, SEL.armed),
    call(net, proxy, SEL.reserves + word(d.vault)),
    call(net, proxy, SEL.debt + word(d.vault)),
    call(net, d.vault, SEL.minReserve),
  ]);
  const pools = [];
  for (const [fam, key] of Object.entries(POOL_KEYS)) {
    for (const p of d[key] || []) pools.push({ fam: +fam, pool: p });
  }
  const states = await Promise.all(pools.map((p) => call(net, d.vault, SEL.pool + word(p.pool))));
  states.forEach((hex, i) => (pools[i].out = big("0x" + hex.slice(2 + 64, 2 + 128)) !== 0n));
  return { armed: bool(armed), res: big(res), debt: big(debt), minRes: big(minRes), pools };
}

async function readWatcher() {
  const w = deps.lasna.watcher;
  const [res, debt, paused, fams, incidents] = await Promise.all([
    call("lasna", SYSTEM, SEL.reserves + word(w)),
    call("lasna", SYSTEM, SEL.debts + word(w)),
    call("lasna", w, SEL.paused),
    call("lasna", w, SEL.familyCount),
    call("lasna", w, SEL.incidentCount),
  ]);
  return { res: big(res), debt: big(debt), paused: bool(paused), fams: Number(big(fams)), incidents: Number(big(incidents)) };
}

function render(wt, vaults) {
  const watcherOk = wt.res > 0n && wt.debt === 0n && !wt.paused;
  const allOk = watcherOk && Object.values(vaults).every((v) => v.armed);
  const word = $("#state-word");
  word.textContent = allOk ? "Armed" : "Not armed";
  word.className = `display state-word ${allOk ? "armed" : "alert"}`;
  $("[data-armed-lamp]").className = `lamp ${allOk ? "on" : "off"}`;
  const cycles = perCycle ? Math.floor(Number(wt.res) / 1e18 / perCycle) : null;
  $("#state-line").textContent = allOk
    ? `The watcher is funded with no debt and both vaults can pay for an exit. A drain on either network would take every vault out now.`
    : !watcherOk
      ? wt.debt > 0n
        ? `The watcher owes Reactive ${eth(wt.debt)} lREACT, and a watcher in debt does not react.`
        : wt.paused ? "The watcher is paused by its owner." : "The watcher has no lREACT left to pay for reactions."
      : `A vault cannot pay for its exit callback right now.`;

  const verdict = (ok, yes, no) => `<p class="verdict"><span class="lamp ${ok ? "on" : "off"}"></span>${ok ? yes : no}</p>`;
  const panels = [
    `<div class="panel">
      <p class="label">Reactive Lasna</p>
      <h2 class="h3">Watcher</h2>
      <p class="addr">${a("lasna", deps.lasna.watcher, "address")}</p>
      ${verdict(watcherOk, "Reacting", "Not reacting")}
      ${kv("w", [
        ["Reserve", `${eth(wt.res)} lREACT`, "w.res"],
        ["Debt", `${eth(wt.debt)} lREACT`, "w.debt"],
        ["Drain cycles left", cycles == null ? "–" : `about ${cycles}`, "w.cyc"],
        ["Families watched", `${wt.fams}`, "w.f"],
        ["Incidents so far", `${wt.incidents}`, "w.i"],
      ])}
    </div>`,
    ...Object.entries(vaults).map(
      ([net, v]) => `<div class="panel">
      <p class="label">${NETWORKS[net].name}</p>
      <h2 class="h3">Vault</h2>
      <p class="addr">${a(net, deps[net].vault, "address")}</p>
      ${verdict(v.armed, "Armed", "Not armed")}
      ${kv(net, [
        ["Callback reserve", `${eth(v.res, 6)} ETH`, `${net}.res`],
        ["Debt", `${eth(v.debt, 6)} ETH`, `${net}.debt`],
        ["Pools in / out", `${v.pools.filter((p) => !p.out).length} / ${v.pools.filter((p) => p.out).length}`, `${net}.io`],
      ])}
      <div class="pools">
        <p class="label">Pools</p>
        ${v.pools
          .map(
            (p) => `<div class="pool"><span><span class="fam">${FAMILY[p.fam]}</span> ${a(net, p.pool, "address")}</span>
            <span class="where ${p.out ? "out" : ""}">${p.out ? "out, held" : "in the pool"}</span></div>`,
          )
          .join("")}
        ${v.pools.some((p) => p.out) ? `<p class="mono dim pools-note">A pool stays out after a drain until it is put back; the race script puts every pool back before its next run.</p>` : ""}
      </div>
    </div>`,
    ),
  ];
  $("#panels").innerHTML = panels.join("");
}

// ---------------------------------------------------------------- incidents

async function lasnaLogs(topic0) {
  const head = Number(big(await rpc("lasna", "eth_blockNumber")));
  const from = deps.lasna.fromBlock || head - 20000;
  const spans = [];
  for (let b = from; b <= head; b += 20000) spans.push([b, Math.min(head, b + 19999)]);
  const parts = await Promise.all(
    spans.map(([f, t]) => rpc("lasna", "eth_getLogs", [{ address: deps.lasna.watcher, topics: [topic0], fromBlock: "0x" + f.toString(16), toBlock: "0x" + t.toString(16) }])),
  );
  return parts.flat();
}

async function vaultExits(net) {
  // Blockscout serves a vault's recent logs; Exited carries the incident, the origin chain and tx
  const r = await fetch(`${BLOCKSCOUT[net]}/api/v2/addresses/${deps[net].vault}/logs`);
  const j = await r.json();
  return (j.items || [])
    .filter((l) => l.topics?.[0] === TOPIC.exited)
    .map((l) => ({ incident: Number(BigInt(l.topics[1])), tx: l.transaction_hash, time: Date.parse(l.block_timestamp) / 1000 }));
}

// Drain times: every recorded run already carries its block time, so only drains fired by visitors are read from
// the chain, a few at a time, because the public endpoints refuse a burst of requests (429).
const SHOWN = 30;
const originTime = {};
const recordedExits = {}; // originTx -> { base: { tx, s }, unichain: { tx, s } }
const recorded = (async () => {
  const names = await loadJSON("../data/races/index.json").catch(() => []);
  const files = await Promise.all(names.map((n) => loadJSON(`../data/races/${n}.json`).catch(() => [])));
  for (const r of files.flat()) {
    const key = r.originTx.toLowerCase();
    originTime[key] = r.originTime;
    recordedExits[key] = Object.fromEntries(Object.entries(r.exits).map(([n, e]) => [n, { tx: e.tx, s: e.seconds }]));
  }
})();
let active = 0;
const waiting = [];
async function limited(fn) {
  if (active >= 4) await new Promise((res) => waiting.push(res));
  active++;
  try {
    return await fn();
  } finally {
    active--;
    waiting.shift()?.();
  }
}
async function timeOfTx(net, hash) {
  await recorded;
  const key = hash.toLowerCase();
  if (originTime[key]) return originTime[key];
  return limited(async () => {
    const tx = await rpc(net, "eth_getTransactionByHash", [hash]);
    if (!tx?.blockNumber) return null;
    const b = await rpc(net, "eth_getBlockByNumber", [tx.blockNumber, false]);
    return (originTime[key] = Number(big(b.timestamp)));
  });
}

async function incidents() {
  const [alarms, confirms, exitsBase, exitsUni] = await Promise.all([
    lasnaLogs(TOPIC.alarm),
    lasnaLogs(EXIT_CONFIRMED),
    vaultExits("base").catch(() => []),
    vaultExits("unichain").catch(() => []),
  ]);
  const exits = { base: exitsBase, unichain: exitsUni };
  const latest = alarms.sort((x, y) => Number(big(y.topics[1]) - big(x.topics[1]))).slice(0, SHOWN);
  const rows = await Promise.all(
    latest.map(async (l) => {
      const incident = Number(big(l.topics[1]));
      const fam = Number(big(l.topics[2]));
      const chainId = Number(big(l.topics[3]));
      const net = CHAIN_NET[chainId];
      const originTx = "0x" + l.data.slice(2, 66);
      const t0 = net ? await timeOfTx(net, originTx).catch(() => null) : null;
      const conf = confirms.filter((c) => Number(big(c.topics[1])) === incident).length;
      const out = {};
      const known = recordedExits[originTx.toLowerCase()] || {};
      for (const n of ["base", "unichain"]) {
        const e = exits[n].find((x) => x.incident === incident);
        if (known[n]) out[n] = known[n];
        else if (e) out[n] = { ...e, s: t0 ? e.time - t0 : null };
      }
      return { incident, fam, net, originTx, alarmTx: l.transactionHash, conf, out };
    }),
  );
  rows.sort((x, y) => y.incident - x.incident);
  const cell = (r, n) => (r.out[n] ? `${r.out[n].s != null ? `<span class="s">${r.out[n].s} s</span>` : ""}${a(n, r.out[n].tx)}` : `<span class="dim">older than the explorer's page</span>`);
  const more = alarms.length > rows.length
    ? `<p class="mono dim">${alarms.length} alarms in all; the latest ${rows.length} are shown. Every recorded run is in the repository's site/data/races.</p>`
    : "";
  $("#incidents").innerHTML = rows.length
    ? more + `<table><thead><tr><th>#</th><th>Family</th><th>Drain</th><th>Alarm · Lasna</th><th>Out · Base Sepolia</th><th>Out · Unichain Sepolia</th><th>Confirmed</th></tr></thead><tbody>${rows
        .map(
          (r, i) => `<tr style="--i:${i}">
        <td class="n">${r.incident}</td>
        <td data-label="Family">${FAMILY[r.fam] || r.fam}</td>
        <td data-label="Drain">${r.net ? `${NETWORKS[r.net].name}<br>${a(r.net, r.originTx)}` : short(r.originTx)}</td>
        <td data-label="Alarm · Lasna">${a("lasna", r.alarmTx)}</td>
        <td data-label="Out · Base Sep.">${cell(r, "base")}</td>
        <td data-label="Out · Unichain Sep.">${cell(r, "unichain")}</td>
        <td data-label="Confirmed">${r.conf} of 2</td>
      </tr>`,
        )
        .join("")}</tbody></table>`
    : `<p class="mono dim">No alarms yet.</p>`;
}

// ---------------------------------------------------------------- loop

let checkedAt = 0;
let busy = false;
async function check() {
  if (busy) return;
  busy = true;
  try {
    const [wt, base, unichain] = await Promise.all([readWatcher(), readVault("base"), readVault("unichain")]);
    render(wt, { base, unichain });
    checkedAt = Date.now();
  } catch (e) {
    $("#state-word").textContent = "Unreachable";
    $("#state-word").className = "display state-word alert";
    $("#state-line").textContent = `A public endpoint did not answer (${e.message}). It will be tried again.`;
  } finally {
    busy = false;
  }
}

function tick() {
  if (checkedAt) {
    const age = Math.round((Date.now() - checkedAt) / 1000);
    $("#checked").textContent = `checked ${age} s ago`;
    if (!reduced) $("#sweep").style.width = `${Math.min(100, ((Date.now() - checkedAt) / EVERY) * 100)}%`;
  }
  requestAnimationFrame(tick);
}

$("#refresh").addEventListener("click", () => check());
await check();
requestAnimationFrame(tick);
setInterval(() => document.visibilityState === "visible" && check(), EVERY);
incidents().catch((e) => ($("#incidents").innerHTML = `<p class="mono dim">Could not read events: ${e.message}</p>`));
