// What was still taken after the first alarm would have fired: every drain transaction after it, measured from the
// victims' balances just before and just after, priced at that block's time (site/data/in-reach.json,
// evidence/in_reach.py).
import { loadJSON } from "./chain.js";

const $ = (s) => document.querySelector(s);
const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const usd = (x) => (x >= 1e6 ? `$${(x / 1e6).toFixed(1)}M` : `$${Math.round(x / 1e3)}k`);
const NAME = {
  "balancer-2025-11-03": "Balancer V2 and its copies, 3 Nov 2025",
  "kyber-2023-11-22": "KyberSwap Elastic, 22 Nov 2023",
  "curve-2023-07-30": "Curve pools, 30 Jul 2023",
  "crosscurve-2026-02-01": "CrossCurve, 1 Feb 2026",
};

const d = await loadJSON("data/in-reach.json").catch(() => null);
if (d) {
  const nets = [...new Set(d.rows.map((r) => r.chain))];
  const last = Math.max(...d.rows.map((r) => r.secondsAfterFirstAlarm));
  const late = d.rows.filter((r) => r.secondsAfterFirstAlarm > 60).reduce((a, r) => a + r.usd, 0);
  const figures = [
    {
      big: `${usd(d.usd)}<small class="under">taken after the first alarm</small>`,
      text: `In ${d.drains} drain transactions after the one ELSEWHERE's rule fires on, across ${nets.length} networks, up to ${(last / 3600).toFixed(1)} hours later. Measured block by block from the victims' own balances just before and just after, priced at that minute. A token with no price counts as nothing, so this is a floor.`,
    },
    {
      big: `${usd(late)}<small class="under">a minute or more after it</small>`,
      text: "Every live exit has landed within 3 seconds of its drain. All but a sliver of what was taken left the victims after the moment ELSEWHERE would already have been out.",
    },
    {
      big: `${usd(d.usdOnNetworksReactiveServes)}<small class="under">on networks Reactive mainnet reads</small>`,
      text: "The part taken on Ethereum, Base, Arbitrum, Avalanche, BSC, HyperEVM or Unichain: networks where the watcher on Reactive mainnet sees the first drain and the exit can land.",
    },
  ];
  const box = $("#reach-figures");
  for (const f of figures) {
    const el = document.createElement("div");
    el.className = "figure reveal";
    el.innerHTML = `<p class="big">${f.big}</p><p class="prose">${f.text}</p><a class="src" href="data/in-reach.json">data/in-reach.json</a>`;
    box.appendChild(el);
  }
  const rows = Object.entries(d.byIncident)
    .sort((a, b) => b[1] - a[1])
    .map(([k, v]) => {
      const rs = d.rows.filter((r) => r.incident === k);
      const ns = [...new Set(rs.map((r) => r.chain))].join(", ");
      const n = rs.reduce((a, r) => a + r.txs.length, 0);
      return `<tr><td class="what">${NAME[k] || k}</td><td data-label="Drains after the alarm">${n} on ${ns}</td><td data-label="Taken">${usd(v)}</td></tr>`;
    });
  $("#reach-table").innerHTML = `<table><thead><tr><th>Incident</th><th>Drains after the alarm</th><th>Taken</th></tr></thead><tbody>${rows.join("")}</tbody></table>
    <p class="mono near-note">Read from the chains at ${d.measuredAt.replace("T", " ").replace("Z", " UTC")} by <code>evidence/in_reach.py</code>.</p>`;
  const els = document.querySelectorAll("#reach-figures .reveal");
  if (!reduced) {
    const io = new IntersectionObserver((es) => es.forEach((e) => e.isIntersecting && (e.target.classList.add("in"), io.unobserve(e.target))), { rootMargin: "0px 0px -8% 0px" });
    els.forEach((el) => io.observe(el));
  } else els.forEach((el) => el.classList.add("in"));
}
