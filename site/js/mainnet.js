// The mainnet section: the watcher on Reactive mainnet and the two vaults holding real Balancer positions.
// Figures come from site/data/mainnet-live.json (evidence/mainnet_live.py, read from the chains).
import { loadJSON, short } from "./chain.js";

const $ = (s) => document.querySelector(s);
const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const n = (x) => x.toLocaleString("en-US");
const EXPLORER = {
  1597: "https://reactscan.net/address/",
  8453: "https://basescan.org/address/",
  42161: "https://arbiscan.io/address/",
};
const SOURCIFY = (chain, a) => `https://repo.sourcify.dev/${chain}/${a}`;
const NET = { 1: "Ethereum", 8453: "Base", 42161: "Arbitrum", 43114: "Avalanche", 56: "BSC", 999: "HyperEVM", 130: "Unichain" };

const m = await loadJSON("data/mainnet-live.json");
const w = m.watcher;
const hours = m.hoursWatching;
const since = hours < 48 ? `${hours.toFixed(1)} hours` : `${(hours / 24).toFixed(1)} days`;
const codeSubs = w.subscriptions.filter((s) => s.contract === "any");

// ---------------------------------------------------------------- figures
const figures = [
  { big: `${n(m.swapsRead)}<small>swaps read</small>`, text: `Real Balancer V2 Vault swaps sent to the watcher and judged in ${since} of watching, since ${m.watchingSince.replace("T", " ").replace("Z", " UTC")}. Each one is a react() call it paid for.`, src: "data/mainnet-live.json" },
  { big: `${w.alarms}<small>false alarms</small>`, text: `Not one of those ordinary swaps raised an alarm. The rule needs 20 swaps on one pool inside one transaction; the real attack made 85 to 121.`, src: "data/mainnet-live.json" },
  { big: `${codeSubs.length}<small>of ${w.codeWideSubscriptionsOnReactive}</small>`, text: `Code-wide subscriptions on all of Reactive mainnet that are this watcher's, one per network, in Reactive's own subscription list. ${w.contractsReadingBalancerSwaps.length === 1 ? "No other contract there reads the Balancer Vault's swaps." : ""}`, src: "data/mainnet-live.json" },
];
const box = $("#mainnet-figures");
for (const f of figures) {
  const el = document.createElement("div");
  el.className = "figure reveal";
  el.innerHTML = `<p class="big">${f.big}</p><p class="prose">${f.text}</p><a class="src" href="${f.src}">${f.src}</a>`;
  box.appendChild(el);
}

// ---------------------------------------------------------------- contracts
const link = (chain, a) => `<a href="${EXPLORER[chain]}${a}" target="_blank" rel="noopener">${short(a)}</a> <a class="dim" href="${SOURCIFY(chain, a)}" target="_blank" rel="noopener">source</a>`;
const pos = (v) => v.share.map((s) => `${s.amount < 0.01 ? s.amount.toPrecision(2) : s.amount.toFixed(2)} ${s.symbol}`).join(" + ");
const rows = [
  `<tr><td class="what">ElsewhereWatcher<small>Reactive mainnet</small></td><td data-label="Address">${link(1597, w.address)}</td>
    <td data-label="State">reads ${codeSubs.map((s) => NET[s.chainId]).join(", ")}; ${n(w.reserveREACT)} REACT prepaid, ${w.debtREACT ? `owes ${w.debtREACT}` : "no debt"}; spends ${w.reactPerDay} REACT a day (about $${(w.reactPerDay * m.reactUsd).toFixed(2)}), ${w.daysLeft} days left</td></tr>`,
  ...Object.entries(m.vaults).map(([name, v]) => `<tr><td class="what">ElsewhereBalancerVault<small>${name}</small></td>
    <td data-label="Address">${link(name === "Base" ? 8453 : 42161, v.address)}</td>
    <td data-label="State">${v.armed ? "armed" : "<span class=\"red\">not armed</span>"}; holds ${pos(v)} in Balancer; ${v.exits} exits so far</td></tr>`),
];
$("#mainnet-contracts").innerHTML = `<table><thead><tr><th>Contract</th><th>Address</th><th>Now</th></tr></thead><tbody>${rows.join("")}</tbody></table>
  <p class="mono near-note">Read from the chains at ${m.measuredAt.replace("T", " ").replace("Z", " UTC")} by <code>evidence/mainnet_live.py</code>. All three contracts verified on Sourcify.</p>`;

if (!reduced) {
  const io = new IntersectionObserver((es) => es.forEach((e) => e.isIntersecting && (e.target.classList.add("in"), io.unobserve(e.target))), { rootMargin: "0px 0px -8% 0px" });
  document.querySelectorAll("#mainnet .reveal:not(.in)").forEach((el) => io.observe(el));
} else document.querySelectorAll("#mainnet .reveal").forEach((el) => el.classList.add("in"));
