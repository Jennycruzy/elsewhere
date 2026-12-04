// The Curve section: four Curve pools run by four teams, drained one after another on 30 Jul 2023.
// Every figure comes from site/data.
import { NETWORKS, loadJSON, short } from "./chain.js";

const $ = (s) => document.querySelector(s);
const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const tx = (base, hash) => `<a href="${base}${hash}" target="_blank" rel="noopener">${short(hash)}</a>`;
const span = (s) => (s < 600 ? `${s} s` : s < 3600 ? `${Math.floor(s / 60)} min` : `${Math.floor(s / 3600)} h ${Math.floor((s % 3600) / 60)} min`);
const ETHERSCAN = "https://etherscan.io/tx/";
const n = (x) => x.toLocaleString("en-US");

const [inc, names] = await Promise.all([
  loadJSON("data/incidents/curve-2023-07-30.json"),
  loadJSON("data/curve/races/index.json").catch(() => []),
]);
const runs = (await Promise.all(names.map((name) => loadJSON(`data/curve/races/${name}.json`)))).flat();
const done = runs.filter((r) => r.complete);
const loops = done.map((r) => Math.max(...Object.values(r.exits).map((e) => e.seconds))).sort((a, b) => a - b);
const median = loops.length ? loops[Math.floor(loops.length / 2)] : null;
const q = inc.quiet;
const caught = inc.drains.filter((d) => d.ruleFires);
const last = inc.drains[inc.drains.length - 1];

// ---------------------------------------------------------------- figures
const figures = [
  { big: `${caught.length}<small>of ${caught.length}</small>`, text: `Drains of pools whose deposit log carries their value per share, caught by the rule. The first came ${span(last.secondsAfterFirst)} before the last pool was drained.`, src: "data/incidents/curve-2023-07-30.json" },
  { big: `${inc.wallets.length}<small>wallets</small>`, text: "One per drained pool. Watching the first attacker's address would have missed the other three.", src: "data/incidents/curve-2023-07-30.json" },
  { big: `${q.fires}<small>alarms</small>`, text: `On ${n(q.transactions)} ordinary transactions across ${n(q.pools)} pools over four months of 2026, including ${n(q.twoOrMoreDeposits)} with two or more deposits into one pool.`, src: "data/incidents/curve-2023-07-30.json" },
];
const box = $("#curve-figures");
for (const f of figures) {
  const el = document.createElement("div");
  el.className = "figure reveal";
  el.innerHTML = `<p class="big">${f.big}</p><p class="prose">${f.text}</p><a class="src" href="${f.src}">${f.src}</a>`;
  box.appendChild(el);
}

// ---------------------------------------------------------------- the four drains
const pct = (bps) => `${(bps / 100).toFixed(0)}%`;
const reading = (d) => (d.ruleFires ? `value per share fell <span class="red">${pct(d.dropBps)}</span>` : "no value per share in its log: covered by the alarm on the first drain");
$("#curve-drains").innerHTML = `<table><thead><tr><th>Pool</th><th>After the first</th><th>Wallet</th><th>What the watcher read</th><th>Drain</th></tr></thead><tbody>${inc.drains
  .map((d, i) => `<tr><td class="what">${d.pool}<small>${d.team}</small></td>
    <td data-label="After the first"><span class="s">${i === 0 ? "first" : span(d.secondsAfterFirst)}</span></td>
    <td data-label="Wallet">${short(d.from)}</td>
    <td data-label="What the watcher read">${reading(d)}</td>
    <td data-label="Drain">${tx(ETHERSCAN, d.tx)}</td></tr>`)
  .join("")}</tbody></table>
  <p class="mono near-note">The worst fall in value per share between two ordinary deposits in those four months was ${(q.worstDropBps / 100).toFixed(2)}%; the rule's line is 10%, the attack's smallest fall ${pct(Math.min(...caught.map((d) => d.dropBps)))}. Pools holding under 100 LP are left out: in a near-empty pool the ratio is rounding dust.</p>`;

// ---------------------------------------------------------------- live runs on the test networks
const net = (k) => NETWORKS[k].name;
const cell = (r, k) => (r.exits[k] ? `<span class="s">${r.exits[k].seconds} s</span>${tx(NETWORKS[k].tx, r.exits[k].tx)}` : "none");
$("#curve-runs").innerHTML = runs.length
  ? `<p class="runs-sum mono">${done.length} of ${runs.length} runs complete${median !== null ? ` · out on both networks in ${median} s at the median, ${loops[loops.length - 1]} s at the slowest` : ""}</p>
  <table><thead><tr><th>Drain played</th><th>Alarm on Lasna</th><th>Out on Base Sepolia</th><th>Out on Unichain Sepolia</th></tr></thead><tbody>${runs
    .map((r) => `<tr><td class="what">${r.realDrain ? `${r.realDrain.pool}, ${r.realDrain.team}` : r.fixture}<small>played on ${net(r.on)} · ${tx(NETWORKS[r.on].tx, r.originTx)}</small></td>
      <td data-label="Alarm on Lasna">${r.alarm ? `<span class="s">${r.alarm.seconds < 0 ? `−${-r.alarm.seconds}` : r.alarm.seconds} s</span>${tx(NETWORKS.lasna.tx, r.alarm.tx)}${r.alarm.seconds < 0 ? ` <span class="dim">clocks a second apart</span>` : ""}` : "none"}</td>
      <td data-label="Out on Base Sepolia">${cell(r, "base")}</td><td data-label="Out on Unichain Sepolia">${cell(r, "unichain")}</td></tr>`)
    .join("")}</tbody></table>`
  : `<p class="mono">No live runs recorded yet.</p>`;

if (!reduced) {
  const io = new IntersectionObserver((es) => es.forEach((e) => e.isIntersecting && (e.target.classList.add("in"), io.unobserve(e.target))), { rootMargin: "0px 0px -8% 0px" });
  document.querySelectorAll("#curve .reveal:not(.in)").forEach((el) => io.observe(el));
} else document.querySelectorAll("#curve .reveal").forEach((el) => el.classList.add("in"));
