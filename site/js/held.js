// The held-position section: positions that stay in their holders' wallets, pulled to those wallets on an alarm.
// Every figure comes from site/data: the live runs that recorded a guard exit.
import { NETWORKS, loadJSON, short } from "./chain.js";

const $ = (s) => document.querySelector(s);
const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const tx = (base, hash) => `<a href="${base}${hash}" target="_blank" rel="noopener">${short(hash)}</a>`;
const addr = (k, a) => `<a href="${NETWORKS[k].address}${a}" target="_blank" rel="noopener">${short(a)}</a>`;
const tokens = (p) => (Number(BigInt(p.amount0) + BigInt(p.amount1)) / 1e18).toFixed(2);

const names = await loadJSON("data/races/index.json").catch(() => ["pattern"]);
const runs = (await Promise.all(names.map((name) => loadJSON(`data/races/${name}.json`)))).flat()
  // runs of a family the holder has positions in: the guard's exit in other families pulls nothing, by design
  .filter((r) => r.guard && Object.values(r.guard).some((g) => g.pulls.length));
runs.sort((a, b) => a.originTime - b.originTime);
const nets = ["base", "unichain"];
const done = runs.filter((r) => nets.every((k) => r.guard[k]));
const loops = done.map((r) => Math.max(...nets.map((k) => r.guard[k].seconds))).sort((a, b) => a - b);
const median = loops.length ? loops[Math.floor(loops.length / 2)] : null;
const pulls = done.flatMap((r) => nets.flatMap((k) => r.guard[k].pulls));
const holders = [...new Set(pulls.map((p) => p.holder.toLowerCase()))];
const toHolder = pulls.length; // every Pulled event names the wallet it paid, and that wallet is the holder of record

// ---------------------------------------------------------------- figures
const figures = [
  { big: median !== null ? `${median}<small>s</small>` : "–", text: `From the drain on one network to the holder's positions emptied into their wallet on both, at the median of ${done.length} live runs${loops.length ? `; ${loops[loops.length - 1]} s at the slowest` : ""}.`, src: "data/races/pattern.json" },
  { big: `${toHolder}<small>pulls</small>`, text: `Each one paid straight to the wallet that holds the position (${holders.map((h) => short(h)).join(", ") || "none yet"}). The guard's own balance stays at zero.`, src: "data/races/pattern.json" },
  { big: "1<small>approval</small>", text: "The holder's whole setup: approve the guard on the position manager and register the position. A position that is sold or whose approval is revoked is skipped, and the rest still go.", src: "src/ElsewhereGuard.sol" },
];
const box = $("#held-figures");
for (const f of figures) {
  const el = document.createElement("div");
  el.className = "figure reveal";
  el.innerHTML = `<p class="big">${f.big}</p><p class="prose">${f.text}</p><a class="src" href="${f.src.startsWith("src/") ? `https://github.com/Jennycruzy/elsewhere/blob/main/${f.src}` : f.src}">${f.src}</a>`;
  box.appendChild(el);
}

// ---------------------------------------------------------------- live runs
const cell = (r, k) => {
  const g = r.guard[k];
  if (!g) return "none";
  const amount = g.pulls.map(tokens).join(" + ");
  return `<span class="s">${g.seconds} s</span>${tx(NETWORKS[k].tx, g.tx)}<br><small>${g.pulls.length} positions, ${amount} tokens to ${g.pulls[0] ? addr(k, g.pulls[0].holder) : "–"}</small>`;
};
$("#held-runs").innerHTML = runs.length
  ? `<p class="runs-sum mono">${done.length} of ${runs.length} runs out on both networks</p>
  <table><thead><tr><th>Drain</th><th>To the holder on Base Sepolia</th><th>To the holder on Unichain Sepolia</th></tr></thead><tbody>${runs
    .slice(-10)
    .reverse()
    .map((r) => `<tr><td class="what">${NETWORKS[r.on].name}<small>${tx(NETWORKS[r.on].tx, r.originTx)}</small></td>
      <td data-label="To the holder on Base Sepolia">${cell(r, "base")}</td>
      <td data-label="To the holder on Unichain Sepolia">${cell(r, "unichain")}</td></tr>`)
    .join("")}</tbody></table>`
  : `<p class="mono">No live runs recorded yet.</p>`;

if (!reduced) {
  const io = new IntersectionObserver((es) => es.forEach((e) => e.isIntersecting && (e.target.classList.add("in"), io.unobserve(e.target))), { rootMargin: "0px 0px -8% 0px" });
  document.querySelectorAll("#held .reveal:not(.in)").forEach((el) => io.observe(el));
} else document.querySelectorAll("#held .reveal").forEach((el) => el.classList.add("in"));
