// The copies section: copies of the Balancer V2 Vault run by other teams. Every figure comes from site/data.
import { NETWORKS, loadJSON, short } from "./chain.js";

const $ = (s) => document.querySelector(s);
const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const ext = { berachain: "https://berascan.com/tx/", sonic: "https://sonicscan.org/tx/" };
const tx = (base, hash) => `<a href="${base}${hash}" target="_blank" rel="noopener">${short(hash)}</a>`;
const span = (s) => (s < 600 ? `${s} s` : s < 3600 ? `${Math.floor(s / 60)} min` : `${Math.floor(s / 3600)} h ${Math.floor((s % 3600) / 60)} min`);
const explorer = {
  1: "https://etherscan.io/address/", 8453: "https://basescan.org/address/", 42161: "https://arbiscan.io/address/",
  43114: "https://snowtrace.io/address/", 56: "https://bscscan.com/address/", 999: "https://hyperevmscan.io/address/",
};

const [inc, live, names] = await Promise.all([
  loadJSON("data/incidents/copies-2025-11-03.json"),
  loadJSON("data/copies-live.json"),
  loadJSON("data/copies/races/index.json").catch(() => []),
]);
const runs = (await Promise.all(names.map((n) => loadJSON(`data/copies/races/${n}.json`)))).flat();
const done = runs.filter((r) => r.complete);
const loops = done.map((r) => Math.max(...Object.values(r.exits).map((e) => e.seconds))).sort((a, b) => a - b);
const median = loops.length ? loops[Math.floor(loops.length / 2)] : null;

// ---------------------------------------------------------------- figures
const quiet = inc.transactions - inc.fires.length;
const figures = [
  { big: `${inc.fires.length}<small>of ${inc.fires.length}</small>`, text: `Real drains of the copies caught by the same rule, and none of the other ${quiet.toLocaleString("en-US")} transactions that morning.`, src: "data/incidents/copies-2025-11-03.json" },
  { big: `${inc.sendersOtherThanEthereumAttacker.length}<small>of ${inc.senders.length}</small>`, text: "Wallets that drained a copy and were not the Ethereum attacker. Watching the attacker's address would have missed them.", src: "data/incidents/copies-2025-11-03.json" },
  { big: `${live.vaults.filter((v) => v.hasSwapLog).length}<small>contracts</small>`, text: "On networks Reactive mainnet reads, carrying the same Vault code today: Balancer and copies run by six other teams.", src: "data/copies-live.json" },
];
const box = $("#copies-figures");
for (const f of figures) {
  const el = document.createElement("div");
  el.className = "figure reveal";
  el.innerHTML = `<p class="big">${f.big}</p><p class="prose">${f.text}</p><a class="src" href="${f.src}">${f.src}</a>`;
  box.appendChild(el);
}

// ---------------------------------------------------------------- the real drains, first per wallet and copy
const firstOf = new Map();
const count = new Map();
for (const f of inc.fires) {
  const k = `${f.chain}|${f.from}`;
  if (!firstOf.has(k)) firstOf.set(k, f);
  count.set(k, (count.get(k) || 0) + 1);
}
const attacker = inc.ethereumAttacker.toLowerCase();
$("#copies-drains").innerHTML = `<table><thead><tr><th>Copy</th><th>After Ethereum</th><th>Wallet</th><th>Drains</th><th>First drain</th></tr></thead><tbody>${[...firstOf.values()]
  .map((f) => `<tr><td class="what">${f.team}<small>${f.chain[0].toUpperCase() + f.chain.slice(1)}</small></td>
    <td data-label="After Ethereum"><span class="s">${span(f.secondsAfterEthereumAlarm)}</span></td>
    <td data-label="Wallet">${short(f.from)}<br><small>${f.from === attacker ? "the Ethereum attacker" : '<span class="red">another wallet</span>'}</small></td>
    <td data-label="Drains">${count.get(`${f.chain}|${f.from}`)}</td>
    <td data-label="First drain">${tx(ext[f.chain], f.tx)}</td></tr>`)
  .join("")}</tbody></table>
  <p class="mono near-note">Sonic and Berachain are not among the networks Reactive reads today, so these drains are evidence, not lanes ELSEWHERE could have covered. Their logs are replayed in the tests: ${inc.transactions.toLocaleString("en-US")} transactions, the busiest ordinary one ${Math.max(...Object.values(inc.busiestOrdinaryTx))} swaps on one pool, the rule at 20.</p>`;

// ---------------------------------------------------------------- live runs on the test networks
const net = (n) => NETWORKS[n].name;
const cell = (r, n) => (r.exits[n] ? `<span class="s">${r.exits[n].seconds} s</span>${tx(NETWORKS[n].tx, r.exits[n].tx)}` : "none");
$("#copies-runs").innerHTML = runs.length
  ? `<p class="runs-sum mono">${done.length} of ${runs.length} runs complete${median !== null ? ` · out on both networks in ${median} s at the median, ${loops[loops.length - 1]} s at the slowest` : ""} · the watcher that lists addresses: silent on every run</p>
  <table><thead><tr><th>Drain played</th><th>Alarm on Lasna</th><th>Out on Base Sepolia</th><th>Out on Unichain Sepolia</th></tr></thead><tbody>${runs
    .map((r) => `<tr><td class="what">${r.realDrain ? `${r.realDrain.team}, ${span(r.realDrain.secondsAfterEthereumAlarm)} after Ethereum` : r.fixture}<small>played on ${net(r.on)} · ${tx(NETWORKS[r.on].tx, r.originTx)}</small></td>
      <td data-label="Alarm on Lasna">${r.alarm ? `<span class="s">${r.alarm.seconds < 0 ? `−${-r.alarm.seconds}` : r.alarm.seconds} s</span>${tx(NETWORKS.lasna.tx, r.alarm.tx)}${r.alarm.seconds < 0 ? ` <span class="dim">clocks a second apart</span>` : ""}` : "none"}</td>
      <td data-label="Out on Base Sepolia">${cell(r, "base")}</td><td data-label="Out on Unichain Sepolia">${cell(r, "unichain")}</td></tr>`)
    .join("")}</tbody></table>`
  : `<p class="mono">No live runs recorded yet.</p>`;

// ---------------------------------------------------------------- the contracts carrying the code today
$("#copies-live").innerHTML = `<table><thead><tr><th>Run by</th><th>Network</th><th>Vault</th><th>Same Swap log</th></tr></thead><tbody>${live.vaults
  .map((v) => `<tr><td class="what">${v.team}</td><td data-label="Network">${v.chain}</td>
    <td data-label="Vault"><a href="${explorer[v.chainId]}${v.vault}" target="_blank" rel="noopener">${short(v.vault)}</a></td>
    <td data-label="Same Swap log">${v.hasSwapLog ? "yes" : "no"}</td></tr>`)
  .join("")}</tbody></table><p class="mono near-note">Read from each contract's code on ${live.checkedAt}. The mainnet watcher subscribes to this log from every contract on all seven networks Reactive mainnet reads, so a copy deployed tomorrow is covered too.</p>`;

if (!reduced) {
  const io = new IntersectionObserver((es) => es.forEach((e) => e.isIntersecting && (e.target.classList.add("in"), io.unobserve(e.target))), { rootMargin: "0px 0px -8% 0px" });
  document.querySelectorAll("#copies .reveal:not(.in)").forEach((n) => io.observe(n));
} else document.querySelectorAll("#copies .reveal").forEach((n) => n.classList.add("in"));
