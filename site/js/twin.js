// Two depositors through the real Balancer drain on Base, replayed on a Base mainnet fork from the attackers' own
// transactions (site/data/twin/base.json, test/TwinBaseFork.t.sol, evidence/twin.py).
import { loadJSON } from "./chain.js";

const $ = (s) => document.querySelector(s);
const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const usd = (x) => (x >= 0.01 ? `$${x.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` : `$${x.toFixed(4)}`);

const d = await loadJSON("data/twin/base.json").catch(() => null);
if (d) {
  const tx = `https://basescan.org/tx/${d.firstDrainTx}`;
  const figures = [
    {
      big: `${usd(d.before.usd)}<small class="under">each depositor, just before</small>`,
      text: `The same WETH into the same three Base pools (rETH/WETH, weETH/WETH, cbETH/WETH) through Balancer's own joinPool, at the end of block ${d.forkBlock.toLocaleString("en-US")}, just before <a href="${tx}">the attacker's first Base transaction</a>.`,
    },
    {
      big: `${usd(d.protected.usd)}<small class="under">kept, in ELSEWHERE's vault</small>`,
      text: "The vault's exit arrives through Base's real Reactive callback proxy, exactly as the watcher sends it, and pulls every pool out. After the drain the depositor withdraws every token.",
    },
    {
      big: `${usd(d.plain.usd)}<small class="under">left, held plainly</small>`,
      text: `Then all ${d.drainTxs} Balancer drains on Base from 07:48:15 to 07:48:21, the attacker's and three copycats', run again from their own transaction hashes. The plain depositor exits what is left.`,
    },
  ];
  const box = $("#twin-figures");
  for (const f of figures) {
    const el = document.createElement("div");
    el.className = "figure reveal";
    el.innerHTML = `<p class="big">${f.big}</p><p class="prose">${f.text}</p><a class="src" href="data/twin/base.json">data/twin/base.json</a>`;
    box.appendChild(el);
  }
  const rows = d.before.pools.map((b, i) => {
    const pr = d.protected.pools[i];
    const pl = d.plain.pools[i];
    return `<tr><td class="what">${b.pool}</td><td data-label="Before">${usd(b.usd)}</td><td data-label="In the vault, after">${usd(pr.usd)}</td><td data-label="Held plainly, after">${usd(pl.usd)}</td></tr>`;
  });
  $("#twin-table").innerHTML = `<table><thead><tr><th>Base pool</th><th>Before</th><th>In the vault, after</th><th>Held plainly, after</th></tr></thead><tbody>${rows.join("")}</tbody></table>
    <p class="mono near-note">The replay is the real attack: with no depositors added it leaves all three pools with the balances Base recorded after the drain. Prices: DefiLlama, ${d.firstDrainUtc} UTC. The vault exits at the fork point; on the day the alarm came ${d.secondsAlarmToDrain} s earlier and the live loop exits in about 2 s. Run it: <code>forge test --match-contract TwinBaseForkTest</code>; check it: <code>python3 evidence/verify.py --only twin</code>.</p>`;
  const els = document.querySelectorAll("#twin-figures .reveal");
  if (!reduced) {
    const io = new IntersectionObserver((es) => es.forEach((e) => e.isIntersecting && (e.target.classList.add("in"), io.unobserve(e.target))), { rootMargin: "0px 0px -8% 0px" });
    els.forEach((el) => io.observe(el));
  } else els.forEach((el) => el.classList.add("in"));
}
