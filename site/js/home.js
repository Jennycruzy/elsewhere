import { Race, playWhenSeen, fmtSpan } from "./race.js";
import { NETWORKS, loadJSON, short, armedNow, deployments } from "./chain.js";

const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (s, r = document) => r.querySelector(s);
const h = (tag, attrs = {}, html = "") => {
  const n = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v);
  if (html) n.innerHTML = html;
  return n;
};
const link = (net, hash, kind = "tx") => `<a href="${NETWORKS[net][kind]}${hash}" target="_blank" rel="noopener">${short(hash)}</a>`;

// ---------------------------------------------------------------- reveal + header

const io = new IntersectionObserver(
  (es) => es.forEach((e) => e.isIntersecting && (e.target.classList.add("in"), io.unobserve(e.target))),
  { threshold: 0.01, rootMargin: "0px 0px -8% 0px" },
);
const watchReveals = (root = document) => root.querySelectorAll(".reveal:not(.in)").forEach((n) => io.observe(n));

const top = $(".top");
addEventListener("scroll", () => top.classList.toggle("scrolled", scrollY > 8), { passive: true });

// ---------------------------------------------------------------- data

const [kyber, balancer, crosscurve, normal, cost, lagLasna, lagMain, races] = await Promise.all([
  loadJSON("data/incidents/kyber-2023-11-22.json"),
  loadJSON("data/incidents/balancer-2025-11-03.json"),
  loadJSON("data/incidents/crosscurve-2026-02-01.json"),
  loadJSON("data/normal-days.json"),
  loadJSON("data/cost.json"),
  loadJSON("data/lag/lasna.json"),
  loadJSON("data/lag/mainnet.json"),
  loadJSON("data/races/index.json").then((names) => Promise.all(names.map((n) => loadJSON(`data/races/${n}.json`)))),
]);
const allRuns = races.flat().filter((r) => r.complete).sort((a, b) => a.originTime - b.originTime);
const exitSeconds = allRuns.flatMap((r) => Object.values(r.exits).map((e) => e.seconds));
const liveMax = Math.max(...exitSeconds);
const liveMin = Math.min(...exitSeconds);
// the same exits on the networks' block grid (Base: five blocks a second, Unichain: one), in ms
const exitMs = allRuns.flatMap((r) => Object.values(r.exits).map((e) => e.ms)).filter((v) => v !== undefined);
const msMin = Math.min(...exitMs);
const msMax = Math.max(...exitMs);
const fmtMs = (v) => `${v.toLocaleString("en-US")} ms`;
const lagOf = (data, name) => data.chains.find((c) => c.name === name);
const ethLag = lagOf(lagMain, "Ethereum").max;

// Exit time on the real chains: measured where the origin is a chain we tested live (Base reaches Reactive within
// a second on mainnet as on testnet); for an Ethereum origin, Ethereum's slowest measured arrival at Reactive plus
// the slowest live exit.
const kyberLive = allRuns.filter((r) => r.fixture === "replay_kyber_base");
const kyberExit = kyberLive.length ? Math.max(...kyberLive.flatMap((r) => Object.values(r.exits).map((e) => e.seconds))) : liveMax;
const ethExit = ethLag + liveMax;

// ---------------------------------------------------------------- proof row (every figure from data/proof.json)

(async function proofRow() {
  const p = await loadJSON("data/proof.json");
  const gaps = p.attackerGaps.map((g) => g.seconds).sort((a, b) => a - b);
  const span = (s) => (s < 120 ? `${s} s` : `${Math.round(s / 60)} min`);
  const cells = [
    [`${p.runs.complete}/${p.runs.total}`, p.runs.medianMs ? `live runs out on both networks, ${fmtMs(p.runs.medianMs)} median, ${fmtMs(p.runs.maxMs)} slowest` : `live runs out on both networks, ${p.runs.medianSeconds} s median, ${p.runs.maxSeconds} s slowest`, "#live"],
    p.nearMiss && [`${p.nearMiss.quiet}/${p.nearMiss.runs}`, "near misses quiet: the drain's shape on too few pools, no alarm, no exit", "#rules"],
    [`${span(gaps[0])}+`, `the real attackers needed to reach the next chain (up to ${span(gaps[gaps.length - 1])})`, "#attacks"],
    p.verify && [p.verify.passed.toLocaleString("en-US"), `on-chain checks passed, ${p.verify.failed} failed`, "#only"],
    [`${p.sourcify.verified}/${p.sourcify.total}`, "contracts verified on Sourcify", "app/"],
  ].filter(Boolean);
  $("#proof-row").innerHTML = cells
    .map(([n, l, href], i) => `<a class="proof-cell reveal" style="--i:${i}" href="${href}"><span class="display proof-n">${n}</span><span class="mono proof-l">${l}</span></a>`)
    .join("");
  const t = p.tests ? `${p.tests.passing} of ${p.tests.total} contract tests passing. ` : "";
  $("#proof-note").textContent = `${t}Last full on-chain check ${p.verify ? p.verify.checkedAt.replace("T", " ").slice(0, 16) + " UTC" : ""}. Every figure on this page is read from the data the scripts write.`;
  watchReveals($("#proof"));
  if (p.nearMiss)
    $("#near-note").innerHTML = `Live on the test networks too: ${p.nearMiss.runs} near misses, the drain's exact shape on one or two pools, where the rule needs three. <b>${p.nearMiss.quiet} of ${p.nearMiss.runs} stayed quiet</b>: no alarm on Lasna, no exit on either vault. <a href="https://github.com/Jennycruzy/elsewhere/blob/main/site/data/controls/near-miss.json" target="_blank" rel="noopener">Every transaction</a>.`;
})();

// ---------------------------------------------------------------- hero race

function spec(inc, exitAt) {
  const last = Math.max(...inc.arrivals.map((a) => a.secondsAfterAlarm));
  const max = niceMax(last * 1.1);
  return {
    max,
    lanes: [
      { name: inc.alarm.chain, origin: true, attackerAt: 0 },
      ...inc.arrivals.map((a) => ({
        name: a.chain,
        attackerAt: a.secondsAfterAlarm,
        exitAt,
        exitLabel: `out after ${exitAt <= 3 ? "" : "≤ "}${exitAt} s`,
      })),
    ],
  };
}

function niceMax(v) {
  const steps = [30, 60, 90, 120, 150, 180, 240, 300, 600, 900, 1200, 1800, 2400, 3600];
  return steps.find((s) => s >= v) || Math.ceil(v / 600) * 600;
}

const hero = new Race($("#hero-race"), spec(kyber, kyberExit), {
  loop: true,
  laneH: 66,
  fastSeconds: 3.6,
  ariaLabel: `KyberSwap Elastic, 22 November 2023: drained first on Base; ELSEWHERE out of Ethereum and Arbitrum after ${kyberExit} seconds; the attacker reached Ethereum after 62 seconds and Arbitrum after 145 seconds.`,
});
if (reduced) hero.finish();
else setTimeout(() => hero.play(), 900);

// ---------------------------------------------------------------- incidents

const incidents = [
  { inc: balancer, exitAt: ethExit, measured: false, rule: `${balancer.alarm.maxSwapsOnOnePool} swaps on one pool in one transaction` },
  { inc: kyber, exitAt: kyberExit, measured: true, rule: `mint, burn and swaps on ${kyber.alarm.poolsMatchingPattern} pools in one transaction` },
  { inc: crosscurve, exitAt: ethExit, measured: false, rule: "the receiver's ExpressExecuted, silent for the 30 days before" },
];

const fmtDate = (utc) => {
  const d = new Date(utc.replace(" ", "T") + "Z");
  return d.toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric", timeZone: "UTC" });
};
const chainNet = { Ethereum: "https://etherscan.io/tx/", Base: "https://basescan.org/tx/", Arbitrum: "https://arbiscan.io/tx/" };
const mainLink = (chain, tx) => `<a href="${chainNet[chain]}${tx}" target="_blank" rel="noopener">${short(tx)}</a>`;

const list = $("#incidents");
for (const { inc, exitAt, measured, rule } of incidents) {
  const first = inc.arrivals.reduce((a, b) => (a.secondsAfterAlarm < b.secondsAfterAlarm ? a : b));
  const row = h("article", { class: "incident grid" });
  row.innerHTML = `
    <div class="label-col incident-meta reveal">
      <p class="label when">${fmtDate(inc.alarm.utc)}</p>
      <h3 class="h3">${inc.protocol}</h3>
      <dl>
        <div><dt>Rule that fired</dt><dd>${rule}</dd></div>
        <div><dt>First drain</dt><dd>${inc.alarm.chain}, ${inc.alarm.utc.slice(11)} UTC<br>${mainLink(inc.alarm.chain, inc.alarm.tx)}</dd></div>
        ${inc.arrivals.map((a) => `<div><dt>Then ${a.chain}</dt><dd>+${fmtSpan(a.secondsAfterAlarm)}<br>${mainLink(a.chain, a.tx)}</dd></div>`).join("")}
      </dl>
    </div>
    <div class="body-col reveal" style="--i:1">
      <div class="gap-figure">
        <span class="big">${exitAt <= 3 ? "" : `<span class="pre">≤</span>`}${exitAt}<small>s</small></span>
        <span class="vs">to get out, against <span class="red">${fmtSpan(first.secondsAfterAlarm)}</span> for the attacker to reach ${first.chain}</span>
      </div>
      <div class="race"></div>
      <div class="incident-foot">
        <p class="mono">${
          measured
            ? `Exit measured when this attack was replayed live: ${kyberLive.length} run${kyberLive.length === 1 ? "" : "s"}, slowest ${kyberExit} s.`
            : `Exit bound from measurements: an Ethereum block reaches Reactive within ${ethLag} s, and every live exit has landed within ${liveMax} s of its drain.`
        }</p>
        <button class="replay" type="button">Replay ↺</button>
      </div>
    </div>`;
  list.appendChild(row);
  const race = new Race(row.querySelector(".race"), spec(inc, exitAt), {
    fastSeconds: 4.2,
    ariaLabel: `${inc.protocol}: drained first on ${inc.alarm.chain}; ELSEWHERE out within ${exitAt} seconds; the attacker reached ${inc.arrivals.map((a) => `${a.chain} after ${fmtSpan(a.secondsAfterAlarm)}`).join(" and ")}.`,
  });
  playWhenSeen(race);
  row.querySelector(".replay").addEventListener("click", () => race.restart());
}

// ---------------------------------------------------------------- rules

const rules = [
  { key: "balancer", title: "Balancer V2", unit: "swaps on one pool, one transaction" },
  { key: "kyber", title: "KyberSwap Elastic", unit: "pools with mint + burn + 2 swaps, one transaction" },
  { key: "crosscurve", title: "CrossCurve", unit: "ExpressExecuted events" },
];
const rulesList = $("#rules-list");
for (const r of rules) {
  const d = normal[r.key];
  const top = Math.max(d.attack.max, d.threshold) * 1.12;
  const pct = (v) => `${(v / top) * 100}%`;
  const el = h("div", { class: "rule grid" });
  el.innerHTML = `
    <div class="label-col reveal">
      <p class="label">${r.unit}</p>
      <h3 class="h3">${r.title}</h3>
    </div>
    <div class="body-col reveal" style="--i:1">
      <div class="scale">
        <div class="scale-area"><div class="threshold" style="left:${pct(d.threshold)}"><span>alarm at ${d.threshold}</span></div></div>
        <div class="scale-row normal">
          <span class="who">Busiest ordinary</span>
          <div class="scale-track"><div class="scale-fill ${d.normal.max === 0 ? "zero" : ""}" data-w="${pct(d.normal.max)}"></div></div>
          <span class="val">${d.normal.max}</span>
        </div>
        <div class="scale-row attack">
          <span class="who">Attacker's first tx</span>
          <div class="scale-track"><div class="scale-fill" data-w="${pct(d.attack.max)}"></div></div>
          <span class="val">${d.attack.min === d.attack.max ? d.attack.max : `${d.attack.min}–${d.attack.max}`}</span>
        </div>
      </div>
      <p class="mono" style="color:var(--ink-soft);margin-top:14px">Ordinary: ${d.normal.days}, ${d.normal.chains}${d.normal.note ? `, ${d.normal.note}` : ""}.</p>
    </div>`;
  rulesList.appendChild(el);
}
const fillIO = new IntersectionObserver(
  (es) =>
    es.forEach((e) => {
      if (!e.isIntersecting) return;
      e.target.querySelectorAll(".scale-fill").forEach((f, i) => setTimeout(() => (f.style.width = f.dataset.w), reduced ? 0 : i * 260));
      fillIO.unobserve(e.target);
    }),
  { threshold: 0.5 },
);
rulesList.querySelectorAll(".scale").forEach((s) => fillIO.observe(s));

// ---------------------------------------------------------------- live runs

const netOf = { base: "Base Sepolia", unichain: "Unichain Sepolia" };
const what = (r) =>
  r.kind === "pattern"
    ? `Live drain<small>KyberSwap shape on real Uniswap v3 pools</small>`
    : `Replay · ${{ replay_kyber_base: "KyberSwap", replay_balancer_eth: "Balancer", replay_crosscurve_eth: "CrossCurve" }[r.fixture] || r.fixture}<small>the attacker's own logs, re-emitted</small>`;
const exitCell = (r, net) => {
  const e = r.exits[net];
  if (!e) return "–";
  return `<span class="s">${e.ms !== undefined ? fmtMs(e.ms) : `${e.seconds} s`}</span>${link(net, e.tx)}`;
};
// newest first; the latest few open, the rest one click away
const FIRST = 10;
const newest = allRuns.slice().reverse();
const loops = allRuns.map((r) => r.fullLoopMs ?? 1000 * Math.max(...Object.values(r.exits).map((e) => e.seconds))).sort((a, b) => a - b);
const median = loops.length ? (loops.length % 2 ? loops[(loops.length - 1) / 2] : (loops[loops.length / 2 - 1] + loops[loops.length / 2]) / 2) : 0;
$("#runs").innerHTML = `<p class="runs-sum mono">${allRuns.length} runs · out on both networks in ${fmtMs(median)} at the median, ${fmtMs(loops[loops.length - 1])} at the slowest, on the block grid</p>
  <div class="runs-wrap"><table>
  <thead><tr><th>Run</th><th>Drain</th><th>Alarm · Lasna</th><th>Out · Base Sepolia</th><th>Out · Unichain Sepolia</th></tr></thead>
  <tbody>${newest
    .map(
      (r, i) => `<tr${i >= FIRST ? ' class="later" hidden' : ""}>
      <td class="what">${what(r)}</td>
      <td data-label="Drain">${netOf[r.on]}<br>${link(r.on, r.originTx)}</td>
      <td data-label="Alarm · Lasna">${link("lasna", r.alarm.tx)}</td>
      <td data-label="Out · Base Sepolia">${exitCell(r, "base")}</td>
      <td data-label="Out · Unichain Sepolia">${exitCell(r, "unichain")}</td>
    </tr>`,
    )
    .join("")}</tbody></table></div>${
    newest.length > FIRST ? `<button class="btn ghost runs-more" id="runs-more">Show all ${newest.length} runs</button>` : ""
  }`;
$("#runs-more")?.addEventListener("click", (e) => {
  const btn = e.currentTarget;
  const open = btn.dataset.open !== "1";
  document.querySelectorAll("#runs tr.later").forEach((tr) => (tr.hidden = !open));
  btn.dataset.open = open ? "1" : "0";
  btn.textContent = open ? `Show the latest ${FIRST}` : `Show all ${newest.length} runs`;
});

// exit chart: every exit so far, one bar per 200 ms slot of the block grid
(function dots() {
  const host = $("#dots");
  const vals = exitMs.length === exitSeconds.length ? exitMs : exitSeconds.map((v) => v * 1000);
  const maxS = Math.max(4, Math.ceil(Math.max(...vals) / 1000) + 1);
  const W = 260;
  const counts = vals.reduce((m, v) => ((m[v] = (m[v] || 0) + 1), m), {});
  const tallest = Math.max(...Object.values(counts));
  const H = 200;
  const pad = 18;
  const x = (ms) => pad + (ms / 1000 / maxS) * (W - pad * 2);
  const bw = Math.max(3, ((W - pad * 2) / (maxS * 5)) * 0.72);
  let svg = `<svg viewBox="0 0 ${W} ${H + 48}">`;
  svg += `<line class="tick" x1="${pad}" x2="${W - pad}" y1="${H}" y2="${H}"/>`;
  for (let s = 0; s <= maxS; s++) svg += `<line class="tick" x1="${x(s * 1000)}" x2="${x(s * 1000)}" y1="${H}" y2="${H + 5}"/><text class="lbl" x="${x(s * 1000)}" y="${H + 20}" text-anchor="middle">${s}</text>`;
  svg += `<text class="lbl" x="${W - pad}" y="${H + 40}" text-anchor="end">seconds, drain to exit</text>`;
  Object.entries(counts)
    .sort((a, b) => a[0] - b[0])
    .forEach(([ms, n], i) => {
      const h = ((H - 40) * n) / tallest;
      svg += `<rect x="${x(+ms) - bw / 2}" y="${H - h}" width="${bw}" height="${h}" style="opacity:0;transition:opacity .4s ${i * 60}ms"><title>${fmtMs(+ms)}: ${n} exit${n === 1 ? "" : "s"}</title></rect>`;
    });
  svg += `<text class="note" x="${pad}" y="14">${vals.length} exits · ${fmtMs(Math.min(...vals))} to ${fmtMs(Math.max(...vals))}</text></svg>`;
  host.innerHTML = svg;
  const dio = new IntersectionObserver((es) => {
    if (!es[0].isIntersecting) return;
    host.querySelectorAll("circle, rect").forEach((c) => (c.style.opacity = 1));
    dio.disconnect();
  }, { threshold: 0.4 });
  dio.observe(host);
})();

// ---------------------------------------------------------------- flow

(function flow() {
  const box = $("#flow");
  const svg = box.querySelector(".flow-lines");
  const steps = [...box.querySelectorAll(".flow-step")];
  let nodes = [];
  let pulse;
  function layout() {
    const b = box.getBoundingClientRect();
    const xs = steps.map((s) => s.getBoundingClientRect().left - b.left + 6);
    const y = 14;
    const end = b.width;
    svg.setAttribute("viewBox", `0 0 ${b.width} 30`);
    svg.innerHTML =
      `<line class="wire" x1="${xs[0]}" x2="${end}" y1="${y}" y2="${y}"/>` +
      xs.map((x, i) => `<circle class="node" data-n="${i}" cx="${x}" cy="${y}" r="6"/>`).join("") +
      `<circle class="pulse" cx="${xs[0]}" cy="${y}" r="4" opacity="0"/>`;
    nodes = [...svg.querySelectorAll(".node")];
    pulse = svg.querySelector(".pulse");
    return { xs, end };
  }
  let geo = layout();
  new ResizeObserver(() => (geo = layout())).observe(box);
  if (reduced) return nodes.forEach((n) => n.classList.add("lit"));
  let running = false;
  const run = () => {
    if (running) return;
    running = true;
    const t0 = performance.now();
    const dur = 2600;
    const frame = (now) => {
      const p = Math.min(1, (now - t0) / dur);
      const e = 1 - (1 - p) ** 3;
      const x = geo.xs[0] + (geo.end - geo.xs[0]) * e;
      pulse.setAttribute("cx", x);
      pulse.setAttribute("opacity", p < 0.92 ? 1 : (1 - p) / 0.08);
      nodes.forEach((n, i) => n.classList.toggle("lit", x >= geo.xs[i] - 1));
      if (p < 1) requestAnimationFrame(frame);
      else setTimeout(() => { nodes.forEach((n) => n.classList.remove("lit")); running = false; if (visible) run(); }, 1400);
    };
    requestAnimationFrame(frame);
  };
  let visible = false;
  new IntersectionObserver((es) => { visible = es[0].isIntersecting; if (visible) run(); }, { threshold: 0.4 }).observe(box);
})();

// ---------------------------------------------------------------- figures

const baseS = lagOf(lagLasna, "Base Sepolia");
const uniS = lagOf(lagLasna, "Unichain Sepolia");
const maxExitEth = Math.max(...Object.values(cost.exits).map((e) => e.ethMedian));
const figures = [
  { big: Math.max(baseS.max, uniS.max, 1), pre: "≤", unit: "s", text: `Base Sepolia and Unichain Sepolia blocks to Reactive Lasna, over ${baseS.blocks + uniS.blocks} blocks.`, src: "data/lag/lasna.json" },
  { big: ethLag, pre: "≤", unit: "s", text: `Ethereum mainnet blocks to Reactive mainnet (Base and Arbitrum: ≤ ${Math.max(lagOf(lagMain, "Base").max, lagOf(lagMain, "Arbitrum").max)} s).`, src: "data/lag/mainnet.json" },
  { big: msMax / 1000, dp: 1, pre: "", lead: `${(msMin / 1000).toFixed(1)}–`, unit: "s", text: `Drain block to exit block on the block grid, every live run, both networks (${exitMs.length} exits).`, src: "data/races/" },
  { big: cost.watcherReserve.spentPerDrainCycle, dp: 2, unit: "lREACT", text: "Per drain cycle from the watcher's reserve: the alarm, both exits, and putting every vault back.", src: "data/cost.json" },
  { big: maxExitEth * 1e6, dp: 1, unit: "µETH", text: "Per exit on either test network, median; one exit pulls every pool of the family.", src: "data/cost.json" },
  { big: normal.balancer.attack.max / normal.balancer.normal.max, dp: 0, pre: "", unit: "×", text: `The Balancer attack against the busiest ordinary transaction (${normal.balancer.attack.max} swaps to ${normal.balancer.normal.max}).`, src: "data/normal-days.json" },
];
const figBox = $("#figures");
for (const f of figures) {
  const el = h("div", { class: "figure reveal" });
  el.innerHTML = `<p class="big">${f.pre ? `<span class="pre">${f.pre}</span>` : ""}${f.lead || ""}<span class="count" data-to="${f.big}" data-dp="${f.dp || 0}">${reduced ? f.big.toFixed(f.dp || 0) : "0"}</span><small>${f.unit}</small></p>
    <p class="prose">${f.text}</p><a class="src" href="${f.src}">${f.src}</a>`;
  figBox.appendChild(el);
}
const countIO = new IntersectionObserver((es) =>
  es.forEach((e) => {
    if (!e.isIntersecting || reduced) return;
    const c = e.target.querySelector(".count");
    const to = +c.dataset.to;
    const dp = +c.dataset.dp;
    const t0 = performance.now();
    const step = (now) => {
      const p = Math.min(1, (now - t0) / 1300);
      c.textContent = (to * (1 - (1 - p) ** 4)).toFixed(dp);
      if (p < 1) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
    countIO.unobserve(e.target);
  }), { threshold: 0.6 });
figBox.querySelectorAll(".figure").forEach((f) => countIO.observe(f));

// ---------------------------------------------------------------- footer + armed lamp

const deps = await deployments();
$("#foot-addresses").innerHTML = [
  `Watcher ${link("lasna", deps.lasna.watcher, "address")} on Reactive Lasna`,
  `Vault ${link("base", deps.base.vault, "address")} on Base Sepolia and Unichain Sepolia`,
].join("<br>");

watchReveals();

armedNow(deps)
  .then((a) => {
    $("[data-armed-lamp]").classList.add(a.ok ? "on" : "off");
    $("[data-armed-text]").textContent = a.ok ? "Armed" : "Status";
  })
  .catch(() => {});
