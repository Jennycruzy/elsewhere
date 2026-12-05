# ELSEWHERE

[![track](https://img.shields.io/badge/Reactive%20Omni%20Buildathon-Every%20Second%20Counts-e0321c)](#for-the-judges)
[![CI](https://github.com/Jennycruzy/elsewhere/actions/workflows/ci.yml/badge.svg)](https://github.com/Jennycruzy/elsewhere/actions/workflows/ci.yml)
[![Sourcify](https://img.shields.io/badge/Sourcify-26%2F26%20verified-1f7a4d)](#live-on-reactive-lasna-base-sepolia-and-unichain-sepolia)
[![tests](https://img.shields.io/badge/forge%20tests-133%20passing-1f7a4d)](#run-it-yourself)
[![coverage](https://img.shields.io/badge/line%20coverage-89%25-1f7a4d)](docs/slither.md#coverage)
[![Slither](https://img.shields.io/badge/Slither-0%20high-1f7a4d)](docs/slither.md)
[![mainnet](https://img.shields.io/badge/-LIVE%20ON%20MAINNET-e0321c)](#on-mainnet-now)
[![live](https://img.shields.io/badge/live-Lasna%20%C2%B7%20Base%20Sepolia%20%C2%B7%20Unichain%20Sepolia-141413)](https://elsewhere-site-ochre.vercel.app/app/)

**When a DeFi protocol is hacked on one chain, ELSEWHERE pulls your liquidity out of that protocol on every other
chain in seconds, before the attacker gets there.**

The attacker of KyberSwap Elastic went from Base to Ethereum in 62 seconds. The attacker of Balancer V2 went from
Ethereum to Base in 88. Nobody pulls their liquidity out by hand that fast. ELSEWHERE watches every chain at once, and
the first drain is its signal to leave everywhere else.

> **What it means for your money.** You provide liquidity to the same protocol on Base, Arbitrum and Ethereum. It is
> drained on Base. Within about two seconds ELSEWHERE has pulled your liquidity in that protocol out on Arbitrum and
> Ethereum, and whatever is still left on Base, before the attacker reaches the next chain. When they arrive, nothing
> of yours is there.

**Live on mainnet now.** [A real loop on mainnet](#a-real-loop-on-mainnet): one Base transaction, an alarm on Reactive mainnet, and real exits on Base and Arbitrum about a second later.

**Replayed on a Base mainnet fork from the attackers' own transactions: a depositor in ELSEWHERE's vault kept all
$12,076 of their Balancer positions through the real 3 Nov 2025 drain. The same positions held plainly were left
with half a cent.** [Two depositors, one real attack](#two-depositors-one-real-attack).

**[Demo video](https://youtu.be/RlKC_P6KBiw)** · **[Site](https://elsewhere-site-ochre.vercel.app/)** · **[Set off a drain](https://elsewhere-site-ochre.vercel.app/app/drain/)** · [Live status](https://elsewhere-site-ochre.vercel.app/app/) ·
[Try it with your wallet](https://elsewhere-site-ochre.vercel.app/app/vault/) · [Check every number](docs/verify.md)

### What only ELSEWHERE does

- **It watches the code, not a list of addresses.** One subscription per chain covers Balancer V2 and every copy of
  its Vault that other teams run, including copies nobody has listed. On 3 Nov 2025 two such copies were drained
  66 seconds to two hours after Ethereum, mostly by other wallets.
  [The same code, run by other teams](#the-same-code-run-by-other-teams). The same holds for Curve: every Curve
  pool's own deposit log tells the watcher whether its shares just lost value, and on 30 Jul 2023 four pools run by
  four teams were drained over six hours by four wallets. [Four Curve pools, four teams](#four-curve-pools-four-teams).
- **It protects you from other people's hacks.** The trigger is the attacker's own transaction inside a protocol you
  don't control, not anything in your wallet.
- **It pulls liquidity that is at work in pools, with no permission from the protocol.** No pause role, no
  governance vote, no integration on the protocol's side.
- **Its rules come from real exploits,** KyberSwap Elastic, Balancer V2 and CrossCurve, and each one is replayed live
  from the attacker's own logs and timed against the attacker's real next move.
- **Every number below is re-checked on chain** by one script, with no keys and nothing to install.

### What the evidence shows

Each finding links to its data and to the check that re-reads it.

1. **Attackers take 62 seconds to 33 minutes to reach the next chain.** Three real attacks were replayed from the
   attackers' own logs: KyberSwap Elastic (Base, then Ethereum 62 s later), Balancer V2 (Ethereum, then Base
   88 s later), CrossCurve (Ethereum, then Arbitrum 1,960 s later). [Why minutes matter](#why-minutes-matter)
2. **$126.2M was taken after the transaction ELSEWHERE's rule first fires on**, in 166 drain transactions measured
   block by block from the victims' balances. $92.8M of it was on networks Reactive mainnet reads today.
   [What was still in reach](#what-was-still-in-reach)
3. **The vault turns that into money kept.** Two identical depositors went through the real Balancer drain on Base,
   re-executed on a mainnet fork. The protected one kept $12,076.95 and the plain one was left with $0.0049. The
   replay leaves the pools exactly as drained on chain. [Two depositors, one real attack](#two-depositors-one-real-attack)
4. **Address lists miss the drains that come later.** On 3 Nov 2025, copies of the Balancer Vault run by other
   teams were drained 66 s to 2 h after Ethereum, and 4 of the 5 drain wallets were not the Ethereum attacker. Only
   a code-wide subscription sees them. [The same code, run by other teams](#the-same-code-run-by-other-teams)
5. **The rules stay quiet on ordinary days.** There were 0 alarms on ordinary mainnet days for each rule, 0 on
   35,011 ordinary Curve transactions, 50 of 50 live near misses stayed quiet, and Reactive mainnet has read
   thousands of real Balancer swaps with 0 alarms. [On mainnet now](#on-mainnet-now)
6. **Reactive is not the slow leg.** Base, Arbitrum and the two testnets reach Reactive within a second, and
   Ethereum within 6 s. Every one of 188 live loops exited on both networks within 3 s of the drain.
   [Each leg, measured](#each-leg-measured)
7. **Invariant fuzzing found a real bug, and it is fixed.** A dust withdrawal reverted because the position manager
   refuses to collect zero. It is fixed in `src/ElsewhereVault.sol` with a regression test.
   [docs/slither.md](docs/slither.md)

### Every Reactive Network feature it uses

| Reactive feature | What ELSEWHERE does with it | Where |
|---|---|---|
| Reactive **mainnet** and **Lasna** | The same watcher code runs on both. Mainnet watches real Balancer swaps on 7 networks and Lasna runs the live drains | [On mainnet now](#on-mainnet-now), [Live on Lasna](#live-on-reactive-lasna-base-sepolia-and-unichain-sepolia) |
| **Code-wide subscriptions** (`subscribe` with address 0) | One subscription per chain to the Balancer Vault `Swap` log and to Curve's `AddLiquidity` logs, from every contract that emits them. 7 of the 17 code-wide subscriptions on Reactive mainnet are ELSEWHERE's | `watchCode`, `watchCurveCode` in [`ElsewhereWatcher.sol`](src/ElsewhereWatcher.sol) |
| **Per-address subscriptions** | Uniswap v3 / KyberSwap-style pools (`Mint`, `Burn`, `Swap`) and tripwire events on a named contract | `watch` |
| **Stateful `react()`** | Counts each log once however often it is delivered, and keeps per-transaction, per-pool counters across separate deliveries. Three rule types come from real exploits: swap count, CL mint/burn/swap shape, and Curve value per share | `react`, `_onPoolLog`, `_onVaultSwap`, `_onCurveAdd` |
| **Cross-chain callbacks** (`requestCallbackV_1_0`) | One alarm sends an exit to every vault of the protocol family on every chain, the origin chain included | `_alarm` |
| **Callback authentication** | Vaults and guards accept `exit` only from the chain's Reactive callback proxy, carrying this watcher's ID | `onlyServiceProvider`, `onlyCallbackSender` in the vaults |
| **Closing the loop on Reactive** | The watcher subscribes to each vault's own `Exited` event, records `ExitConfirmed` per vault, and emits `Contained` when every vault of the family is out | `addVault`, `_onExited` |
| **Callback funding** | Vaults prepay their callbacks through the proxy's `depositTo`. `armed()` reports debt and reserve, and anyone can call `coverDebt()` | [`ElsewhereBalancerVault.sol`](src/ElsewhereBalancerVault.sol), [`ElsewhereVault.sol`](src/ElsewhereVault.sol) |
| **`rnk_getFilters`** | The mainnet check reads the watcher's subscriptions from Reactive's own list | `evidence/mainnet_live.py`, `verify.py --only mainnet` |

### Measured

<!-- proof:start (written by evidence/proof.py from site/data; do not edit by hand) -->
| What | Measured |
|---|---|
| **Two depositors through the real Balancer drain on Base**, replayed on a mainnet fork from the attackers' own 13 transactions | In ELSEWHERE's vault: **all of it**, $12,076.95 out of a position worth $12,076.59. Held plainly: **$0.0049 left** |
| Live runs: a drain, the alarm on Lasna, both networks out | **188 of 188** complete; out on both networks in **2,000 ms** at the median, 2,800 ms at p90, **3,000 ms** at the slowest |
| Near misses: the drain's shape on too few pools | **50 of 50** quiet: no alarm, no exit |
| Real attacks replayed from the attacker's own logs | **3**; the attacker needed **62 s to 33 min** to reach the next chain |
| Copies of the same code run by other teams, 3 Nov 2025 | **25 of 25** real drains caught by the rule, **0** of the other 3,464 transactions; 4 of the 5 drain wallets were not the Ethereum attacker |
| Live runs on a copy no watcher lists | **6 of 6** complete; out on both networks in **3 s** at the median, **3 s** at the slowest |
| Curve pools run by four teams, 30 Jul 2023 | **3 of 3** drains whose log carries value per share caught (it fell 42% or more), the first 5 h 57 min before the last pool fell; 4 wallets |
| Curve rule on four ordinary months of 2026 | **0** alarms on 35,011 transactions across 101 pools, 651 of them with two or more deposits into one pool; worst ordinary fall 0.01% against a 10% line |
| Live runs of the first Curve drain, from a pool no watcher lists | **6 of 6** complete; out on both networks in **2 s** at the median, **2 s** at the slowest |
| On-chain checks by `evidence/verify.py`, no keys needed | **4,711 passed, 0 failed** (2026-12-05) |
| Contracts verified on Sourcify | **26 of 26** |
| Foundry tests | **133 of 133** passing |
<!-- proof:end -->

### Check it yourself in 90 seconds

1. Open **[Run a drain](https://elsewhere-site-ochre.vercel.app/app/drain/)** and press **Fire it for me**: no wallet needed. The page shows the
   drain, the watcher's alarm on Reactive Lasna and the exit on both networks, each with its hash and its second.
   (Or fire it from your own wallet, or follow the most recent drain anyone fired.)
2. Open any row of [Full loop, both directions](#full-loop-both-directions) in the explorers: three networks, one
   drain.
3. Run `python3 evidence/verify.py`: it re-reads every live run, near miss, deployed address and real attack
   transaction from public RPCs and prints what passed.

### For the judges

| Judged on | Where to see it |
|---|---|
| **Execution:** reactive transactions and the callbacks they trigger | [A real loop on mainnet](#a-real-loop-on-mainnet): one Base transaction, an alarm on Reactive mainnet and real exits on Base and Arbitrum about a second later, all hashes listed. [Live on Reactive mainnet](#on-mainnet-now) reading every Balancer swap on seven networks. Every live run lists the drain, the `react()` transaction on Lasna and both callbacks, with explorer links: the [site's live runs](https://elsewhere-site-ochre.vercel.app/#live), [`site/data/races/`](site/data/races), and the [Run a drain](https://elsewhere-site-ochre.vercel.app/app/drain/) page for a new one |
| **Integration:** does the reactive contract do real work | All detection happens inside the watcher's `react()` ([`src/ElsewhereWatcher.sol`](src/ElsewhereWatcher.sol)): it counts each log once, keeps per-transaction counters across separate deliveries, runs three rule types taken from real exploits, opens one incident per attack, sends one exit per vault on every chain and records each vault's confirmation. Nothing off-chain sits in that path |
| **Usefulness:** a problem real users have | [Two depositors, one real attack](#two-depositors-one-real-attack): through the real Base drain, the vault kept $12,076.95 and plain holding kept $0.0049; [Why minutes matter](#why-minutes-matter): three real attacks, the attacker's next chain 62 s to 33 min later; 51 DeFi protocols drained on two or more chains since 2023, about one a month ([DefiLlama count](#why-minutes-matter)); ordinary mainnet days and 50 live near misses stay quiet; [live on mainnet](#on-mainnet-now): real Balancer swaps on seven networks read with no false alarm, for under a dollar a day; holders keep their own positions and are still pulled out ([guard](#your-own-position-guarded-where-it-sits)) |
| **Craft:** readable code, working demo, documentation | Tests, invariant fuzzing and Slither in CI on every push ([docs/slither.md](docs/slither.md)), all 26 contracts verified on Sourcify (mainnet included), [`docs/verify.md`](docs/verify.md), the [site](https://elsewhere-site-ochre.vercel.app/) and its [status page](https://elsewhere-site-ochre.vercel.app/app/) reading the contracts from your browser |
| **Every Second Counts:** latency across the full loop | Every run is timed from the drain's block to the last exit's block, both directions, on both networks: [Full loop, both directions](#full-loop-both-directions) |

### How it runs

Detection and the cross-chain exit both run on Reactive Network: a reactive contract on Reactive reads the drain
on the origin chain and sends the exit callback to the vault on every other chain. Nobody has to be awake, and no bot
has to be running for the exit. (On the test networks, a small keeper puts the pools back in 30 seconds after each
exit, so the next visitor's drain has liquidity to pull. It is an ordinary shareholder: any depositor can do the same.
A relay, [`ops/relay.py`](ops/relay.py), sends the public drain for visitors with no wallet; it can call nothing
else.)

## On mainnet now

The watcher runs on **Reactive mainnet** and reads the Balancer V2 Vault's `Swap` event from **every contract** that
carries the Vault's code on Ethereum, Base, Arbitrum, Avalanche, BSC, HyperEVM and Unichain: Balancer itself, every
copy run by other teams, and any copy deployed later. Two vaults, on **Base** and **Arbitrum**, each hold a real
Balancer position and trust only that watcher to pull it out. All three are verified on Sourcify.

### A real loop on mainnet

On 5 Dec 2026 at 19:36:02 UTC we sent one test transaction on Base mainnet
([`script/mainnet/MainnetTestAlarm.s.sol`](script/mainnet/MainnetTestAlarm.s.sol)): 22 tiny swaps back and forth on
one Balancer pool, the shape the rule looks for. Nothing was drained; it moved 0.00001 ETH. Everything after it ran by
itself, on real chains:

| Step | Network | Transaction | When |
|---|---|---|---|
| Test transaction, 22 swaps on one pool | Base | [`0xe83cf7…02da7`](https://basescan.org/tx/0xe83cf75bbfe3012d8998d5f8b1e5c6fa27586bea1482ad14f7b1a55422402da7) | block 66,544,933 |
| `react()`: alarm, exits sent to both vaults | Reactive mainnet | [`0x11b44a…dca`](https://reactscan.net/tx/0x11b44a7810fb3b3f70e6ae7d88ea08902427b349e24a27886c9503eb76ec6dca) | incident 1 |
| Exit: the Base vault leaves its Balancer pool | Base | [`0x764e12…7bcca6`](https://basescan.org/tx/0x764e124f32735aa00d58e892181dca71034943ce525867f11de5a7385e7bcca6) | 6 blocks later, about 1.2 s |
| Exit: the Arbitrum vault leaves its Balancer pool | Arbitrum | [`0x063204…9551d31e`](https://arbiscan.io/tx/0x0632041e49b6f60009fc2441dd73f39074dd48f91b80a83dfd211b0e9551d31e) | same second |
| Both exits confirmed, incident `Contained` | Reactive mainnet | [`0xd5f1ef…8515b`](https://reactscan.net/tx/0xd5f1ef163720da6fba1ec6fd1f3f0c8b66b8783561ed8c00eff49b183da8515b), [`0x5f75f5…9573`](https://reactscan.net/tx/0x5f75f50c65f5be4bbdb38f4429bf467394a564dce998fa3a925480505c4e9573) | 2 Reactive blocks after the alarm |

This is the one alarm the mainnet watcher has raised, and we raised it on purpose. A vault's pool stays out after an exit, so the Base position then moved into a fresh vault, [`0x2ccc4704…4d22`](https://basescan.org/address/0x2ccc4704372ac64204B4AAac77AB85DD27Fc4d22), now armed and added to the watcher ([`script/mainnet/RearmBalancerVault.s.sol`](script/mainnet/RearmBalancerVault.s.sol), [`deployments/mainnet/rearm/8453.json`](deployments/mainnet/rearm/8453.json)). The Arbitrum vault holds its exited tokens. Data:
[`site/data/mainnet-loop.json`](site/data/mainnet-loop.json).

<!-- mainnet:start (written by evidence/proof.py from site/data/mainnet-live.json; do not edit by hand) -->
Read from the chains at 2026-12-05 19:59:20 UTC, 22.7 hours after it started watching:

- **8,783 real Balancer swaps read, 0 false alarms.** Each swap is a `react()` delivery the watcher paid for and judged; none came near the rule (20 swaps on one pool in one transaction; the real attack made 85 to 121). Its one alarm is our own [test transaction](#a-real-loop-on-mainnet).
- **7 of the 17 code-wide subscriptions on all of Reactive mainnet are this watcher's**, one per network, in Reactive's own subscription list. No other contract there reads the Balancer Vault's swaps.
- **164.78 REACT a day** (about $0.27) to watch seven networks, measured from the watcher's own prepaid balance; 10.2 days prepaid.

| Contract | Network | Address | Now |
|---|---|---|---|
| ElsewhereWatcher | Reactive mainnet | [`0x168Cc99cFEEd09619843D8Ad7d100bB1A3556a8E`](https://reactscan.net/address/0x168Cc99cFEEd09619843D8Ad7d100bB1A3556a8E) | reads Ethereum, Base, Arbitrum, Avalanche, BSC, HyperEVM, Unichain; 1,684.4 REACT prepaid, no debt |
| ElsewhereBalancerVault | Base | [`0x2ccc4704372ac64204B4AAac77AB85DD27Fc4d22`](https://basescan.org/address/0x2ccc4704372ac64204B4AAac77AB85DD27Fc4d22) | armed; holds 0.0003 WETH + 14.44 OLAS in Balancer; 0 exits |
| ElsewhereBalancerVault | Arbitrum | [`0x168Cc99cFEEd09619843D8Ad7d100bB1A3556a8E`](https://arbiscan.io/address/0x168Cc99cFEEd09619843D8Ad7d100bB1A3556a8E) | left its pool in the [mainnet loop](#a-real-loop-on-mainnet); tokens held in the vault |
<!-- mainnet:end -->

`python3 evidence/mainnet_live.py` reads all of it again from the chains: the watcher's subscriptions from Reactive's
own list (`rnk_getFilters`), its prepaid balance and spend, its `Alarm` logs, every Balancer swap it has been sent, and
each vault's reserve, position and `Exited` logs.

## Why minutes matter

Real attacks replayed block by block from mainnet. "First alarm" is the first transaction where ELSEWHERE's rule fires;
the other columns are when the same attacker reached the next chain.

| Incident | Rule that fires | First alarm | Attacker reaches the next chain |
|---|---|---|---|
| Balancer V2, 3 Nov 2025 | 20+ swaps on one pool inside one transaction | Ethereum 07:46:47 UTC | Base +88 s, Arbitrum +208 s |
| KyberSwap Elastic, 22 Nov 2023 | mint + burn + 2 swaps on the same pool, on 3+ pools in one transaction | Base 22:54:09 UTC | Ethereum +62 s, Arbitrum +145 s |
| CrossCurve, 1 Feb 2026 | tripwire: the receiver's `ExpressExecuted` event, which had not fired in the 30 days before | Ethereum 18:14:23 UTC | Arbitrum +1,960 s |

On ordinary days the same rules stay silent: busy Balancer pools peak at 3 to 5 swaps per pool per transaction (the
attack hit 85 to 121), and the KyberSwap shape appears on at most one pool per transaction (the attack hit 3 or more).
The full data, with transaction hashes, is in [`site/data/incidents/`](site/data/incidents).

ELSEWHERE exits in seconds. The attacker needed between 62 seconds and 33 minutes to reach the next chain.

**It is not rare.** DefiLlama's public hacks list has **51 DeFi protocols drained on two or more chains** since the
start of 2023, about one a month, for **$434.8M** in all (14 in 2023, 12 in 2024, 10 in 2025, 15 in 2026 so far;
bridges left out). `python3 evidence/hack_frequency.py` counts them again into
[`site/data/hack-frequency.json`](site/data/hack-frequency.json).

### Won't a big withdrawal set it off?

No. The rules never look at how much money moves. They look for the shape of an attack.

- **A withdrawal isn't counted at all.** The Balancer rule counts swaps, and a withdrawal is a different event. One
  huge swap is still one swap.
- **Attacks make far more swaps than normal trading.** Busy Balancer pools peak at 3 to 5 swaps on one pool in a
  transaction. On other teams' copies of the Vault, the busiest ordinary transaction had 11. The real drain made 85
  to 121. The line sits at 20.
- **Curve pools are judged by value per share.** Ordinary deposits and withdrawals don't lower it. Over four months
  and 35,011 ordinary transactions it never fell by more than 0.01%. The smallest fall in the attack was 42%.
- **It has stayed quiet on real traffic.** It read thousands of real Balancer swaps on mainnet with no alarm
  ([On mainnet now](#on-mainnet-now)), 3,464 ordinary transactions on the copies, and 50 of 50 near misses.

### Two depositors, one real attack

Two people hold the same Balancer positions on Base on the morning of 3 Nov 2025. One holds them through ELSEWHERE,
the other holds them plainly. The attacker arrives on Base 88 seconds after draining Ethereum.

<!-- twin:start (written by evidence/proof.py from site/data/twin/base.json; do not edit by hand) -->
| Base pool the attacker drained | Each depositor's position before | In ELSEWHERE's vault, after | Held plainly, after |
|---|---|---|---|
| rETH/WETH | $11,848.96 | **$11,849.31** | **$0.0020** |
| weETH/WETH | $208.44 | **$208.44** | **$0.0003** |
| cbETH/WETH | $19.19 | **$19.19** | **$0.0026** |
| **All three** | **$12,076.59** | **$12,076.95** | **$0.0049** |

Base mainnet forked at the end of block 37,683,373, just before the attacker's first Base transaction ([`0x29135f91…`](https://basescan.org/tx/0x29135f912d67db38478d0be70b9f2a1fab3b121b74d776f835ac66d6df134ec5), block 37,683,374, 2025-11-03 07:48:15 UTC, 88 s after the rule first fires on Ethereum). Both depositors join the same three pools with the same WETH (1% of each pool's WETH) through Balancer's own `joinPool`. The vault's exit arrives through Base's real Reactive callback proxy. Then all 13 Balancer drains on Base from 07:48:15 to 07:48:21, the attacker's and three copycats', run again from their own transaction hashes (`vm.transact`). Priced at DefiLlama's rate for that second. (The vault's depositor joined first and got slightly more pool tokens for the same WETH, 0.003% in value: hence a few cents above the "before" column, which is the plain depositor's.)

The replay is the real attack: with no depositors added, it leaves all three pools with the balances Base itself recorded after the drain, to 0.01% of each pool ([`test_replay_matchesTheChain`](test/TwinBaseFork.t.sol)). `python3 evidence/verify.py --only twin` re-reads every drain hash, both timestamps and the pools' real balances from public RPCs.
<!-- twin:end -->

The vault exits at the fork point, a moment before the drain. On the day, the alarm came 88 s earlier and the live
loop exits in about 2 s, so the real exit would have landed about 85 s before the attacker reached Base. Ordinary
trading in those 85 s is not replayed. Run it: `forge test --match-contract TwinBaseForkTest -vv` (needs a Base
archive RPC; `base_archive` in `foundry.toml`), then `python3 evidence/twin.py --no-run` to price it.

### What was still in reach

The first drain is the signal. Everything below was taken after a watcher reading that drain could already have known.

<!-- reach:start (written by evidence/proof.py from site/data/in-reach.json; do not edit by hand) -->
**$126.2M was taken in 166 drain transactions after the one the rule fires on**, $92.8M of it on networks Reactive mainnet reads today. Measured block by block from the victims' own balances just before and just after, priced at that minute; a token with no price counts as nothing, so these are floors.

| Incident | Drains after the first alarm | When | Taken |
|---|---|---|---|
| Balancer V2 and its copies, 3 Nov 2025 | 147 on Ethereum, Berachain, Polygon, Base, Sonic, Arbitrum, Optimism | up to 4.8 h later | **$55.8M** |
| Curve pools of four teams, 30 Jul 2023 | 3 on Ethereum | up to 6.0 h later | **$38.8M** |
| KyberSwap Elastic, 22 Nov 2023 | 15 on Ethereum, Arbitrum, Optimism, Polygon | up to 36 min later | **$30.7M** |
| CrossCurve, 1 Feb 2026 | 1 on Arbitrum | up to 32 min later | **$799k** |
<!-- reach:end -->

`python3 evidence/in_reach.py` finds every later drain with the watcher's own rules, on every network the same code
ran on, and measures it; `python3 evidence/verify.py --only in_reach` reads each one again from its chain.

## The same code, run by other teams

The Balancer V2 attack of 3 Nov 2025 did not stop at Balancer. Teams that run copies of the same Vault code were
drained the same morning: BEX on Berachain 66 seconds after the first Ethereum drain, Beets on Sonic 157 seconds after,
and Beets again two hours later. Most of those drains came from wallets other than the Ethereum attacker, so watching
the attacker's address would have missed them. Every one of them had the same shape.

| Copy | First drain | After Ethereum | Wallet | Drains |
|---|---|---|---|---|
| BEX, Berachain | [`0x4ffc4d…8615`](https://berascan.com/tx/0x4ffc4dc12e8b7c469f999e92525c518543a5e58927620b93a024f8e49c0e8615) | 66 s | `0xd875…4112`, not the Ethereum attacker | 1 |
| BEX, Berachain | [`0x29970a…4602`](https://berascan.com/tx/0x29970a8aacba2fc2111d187f3efec76071b81cd86e2d33cdeb2ee94aaa9c4602) | 83 s | `0xf2b6…499c`, not the Ethereum attacker | 14 |
| BEX, Berachain | [`0x107607…9ce4`](https://berascan.com/tx/0x107607ca440d38fe5436592fd3fea73174b1a08c3799672d7bc4ed91ad119ce4) | 134 s | the Ethereum attacker | 2 |
| Beets, Sonic | [`0xd7996c…f8ad`](https://sonicscan.org/tx/0xd7996c8e187b9bd539a04a4f39de4d8c7c1670c601134329937738b4dfa6f8ad) | 157 s | the Ethereum attacker | 2 |
| Beets, Sonic | [`0x63dfb0…01a9`](https://sonicscan.org/tx/0x63dfb0ae5f44905727243b63396efb759d8f406d8a77388fec89299fa58101a9) | 1 h 58 min | `0xb8e1…5761`, not the Ethereum attacker | 2 |
| Beets, Sonic | [`0x920041…0130`](https://sonicscan.org/tx/0x920041a7381f958b3e9636510c6a0be290aae44d190bd006487ab51dc140c130) | 2 h 1 min | `0x458c…6728`, not the Ethereum attacker | 4 |

So the watcher does not list addresses for Balancer V2. `watchCode` subscribes, on each chain, to the Vault's `Swap`
log from **every contract** (Reactive's subscription takes address 0 for "any contract"). Each contract, poolId and
transaction is still counted on its own, so two busy copies never add up to an alarm.

- **Checked on the real logs.** `evidence/copies.py` reads every `Swap` log both copies emitted from 07:40 to
  12:40 UTC that day: 3,489 transactions. The rule fires on exactly the 25 drains above and on nothing else; the
  busiest ordinary transaction had 11 swaps on one pool. `forge test --match-contract WatcherCopies` replays them all,
  with a control at 9 swaps that does fire on ordinary trading.
- **The copies are live today.** 13 of 13 Vault contracts on the networks Reactive mainnet reads carry the same log in
  their code, checked on chain ([`site/data/copies-live.json`](site/data/copies-live.json)): Balancer on Ethereum,
  Base, Arbitrum and Avalanche, and copies run by Sobal (Base), Swaap (Ethereum, Arbitrum, Base, BSC), Aequinox
  (BSC), Embr (Avalanche), Ducata (Arbitrum) and Gaming DEX (HyperEVM). The mainnet configuration watches the code on
  all seven networks Reactive mainnet reads, so a copy deployed tomorrow is covered too.
- **Live on the test networks.** A second watcher ([`deployments/copies/`](deployments/copies)) watches the code on
  Base Sepolia and Unichain Sepolia. The replayer plays the real BEX and Beets drains from stand-ins that no watcher
  lists by address. The watcher that lists addresses stays silent; the one that watches the code gets both vaults out:

<!-- copies:start (written by evidence/proof.py from site/data/copies/races/*.json; do not edit by hand) -->
| Real drain played | Played on | Drain tx | Alarm on Lasna | Out on Base Sepolia | Out on Unichain Sepolia |
|---|---|---|---|---|---|
| Beets copycat drain (Sonic, 2 h after Ethereum) | Unichain Sepolia | [`0x47f9f1…`](https://unichain-sepolia.blockscout.com/tx/0x47f9f1669df9a2f8a707c450b6d5b6307bf2ae2bea9dc8f178298232b29db60e) | [0 s](https://lasna.reactscan.net/tx/0x00b077487d5d3a9ff64a24058820e6c8f29ebdcbfa24562801ce8984f84385c8) | [2 s](https://base-sepolia.blockscout.com/tx/0x6538b57842fbc22ed35678437a2b687d731242793d92e8b57ec203f8ee8ce079) | [3 s](https://unichain-sepolia.blockscout.com/tx/0x495e19bfb58d74b579ee74b5a13e4d610075e0b8d71757954c40a8dd3de7fdf7) |
| Beets copycat drain (Sonic, 2 h after Ethereum) | Base Sepolia | [`0xb51b0b…`](https://base-sepolia.blockscout.com/tx/0xb51b0bd6be27a01e44fbf2a9f965576b3abac2e4f59aa6a2a5d73e70e339b3f8) | [0 s](https://lasna.reactscan.net/tx/0x02d8abb8d771ae911d008fd756cca7702679c3a139947a9f395a0753e458cfb9) | [2 s](https://base-sepolia.blockscout.com/tx/0x094727c0b189665d4150b92ad84a3c81f0aeb4f606640fb0e9537debd2e58b7a) | [3 s](https://unichain-sepolia.blockscout.com/tx/0xc7e88c3c9b5f69ddf60b990c4a733444fad3497f1663d9fc603c74f71841a349) |
| Beets copycat drain (Sonic, 2 h after Ethereum) | Base Sepolia | [`0xfa1a8f…`](https://base-sepolia.blockscout.com/tx/0xfa1a8fee42d7e3d6c14543af1a3d2dce9a6736d3e7e37cad8789fc2004b7163e) | [-1 s](https://lasna.reactscan.net/tx/0xf00930de91eae07c79a13187c7baa5a3a23caa27015b18c0baced8211072b854) | [1 s](https://base-sepolia.blockscout.com/tx/0x58ff947e540fbdc43083b6ad33f0f79021dbc733e5e97a7821f46ca900415a11) | [2 s](https://unichain-sepolia.blockscout.com/tx/0x5a61e7984732c46331cee6521933ab7ced151cc3f82dc2ece6980f52a3346714) |
| BEX drain (Berachain, 66 s after Ethereum) | Base Sepolia | [`0x577358…`](https://base-sepolia.blockscout.com/tx/0x5773586edb76e484193d1c6c2f9b08b65345b8b54b902745d0f6a736e22c794c) | [0 s](https://lasna.reactscan.net/tx/0x2da0938111a65fc8860986674c6d5b4159729d8713f3d9e0ea2e9be255173c7c) | [2 s](https://base-sepolia.blockscout.com/tx/0xa55f77047f659bf10904ab295ad55e6bcb8f481ea0b8ee4c5e6c9eee11345cbb) | [3 s](https://unichain-sepolia.blockscout.com/tx/0xfe27aef27c0a3c8d30bc9528d377cf41e862370c510ee1f0729cd4d969de0f11) |
| BEX drain (Berachain, 66 s after Ethereum) | Unichain Sepolia | [`0xb38a4c…`](https://unichain-sepolia.blockscout.com/tx/0xb38a4ca6b3aa7de1a02f364d497f2b2f265fa3fe37a66eadd4181f5785c19acb) | [-1 s](https://lasna.reactscan.net/tx/0x905cd32b242525a2e620ba328262eab800f3a32eca006052112dd0f2600b2f00) | [1 s](https://base-sepolia.blockscout.com/tx/0x008485fd6a5bfbf6dc89d9dc32318ac7e5bdbb426455048d6d6fa2a252742fbe) | [2 s](https://unichain-sepolia.blockscout.com/tx/0xa85ac17f46fd006ce46796a4b064917e513fb8bba69030bcdb119f8acf1fb7a1) |
| BEX drain (Berachain, 66 s after Ethereum) | Base Sepolia | [`0x9d3ae6…`](https://base-sepolia.blockscout.com/tx/0x9d3ae6f57f26e2064636d51e09d7923dd51a573239283c4f47f79a1f04446962) | [0 s](https://lasna.reactscan.net/tx/0x94ce540d0a61ca9783cde9f555a08047ac241334c18077479822909764e401de) | [2 s](https://base-sepolia.blockscout.com/tx/0x757017d3be272342c7bb317a6c228dea27b8ef5bd37d41d87cac3cfcf0065fd6) | [3 s](https://unichain-sepolia.blockscout.com/tx/0xb1a03939a6febd2db0a96da96a46b2ff833f45b2d7efc0e4dbaee229a8911579) |

Times are block time minus the drain's block time. An alarm at -1 s is a Lasna block stamped a second earlier than the drain's block on another network: the networks' clocks are not in step. The alarm names the drain tx, so it could only come after it.
<!-- copies:end -->

## Four Curve pools, four teams

On 30 Jul 2023 a compiler bug let attackers re-enter Curve pools. Four pools that run the same Curve code, each run
by a different team, were drained one after another, each by a different wallet:

| Pool | Run by | Drain | After the first | What the watcher reads in that pool's own log |
|---|---|---|---|---|
| pETH/ETH | JPEG'd | [`0xa84aa0…1620c`](https://etherscan.io/tx/0xa84aa065ce61dbb1eb50ab6ae67fc31a9da50dd2c74eefd561661bfce2f1620c) | first, 13:10 UTC | value per share fell **62%** inside the drain |
| msETH/ETH | Metronome | [`0xc93eb2…00964`](https://etherscan.io/tx/0xc93eb238ff42632525e990119d3edc7775299a70b56e54d83ec4f53736400964) | 1 h 39 min | fell **56%** |
| alETH/ETH | Alchemix | [`0xb676d7…c9801`](https://etherscan.io/tx/0xb676d789bb8b66a08105c844a49c2bcffb400e5c1cfabd4bc30cca4bff3c9801) | 2 h 24 min | fell **42%** |
| CRV/ETH | Curve | [`0x2e7dc8…e477c`](https://etherscan.io/tx/0x2e7dc8b2fb7e25fd00ed9565dcc0ad4546363171d5e00f196d48103983ae477c) | 5 h 57 min | a crypto pool, whose deposit log carries no invariant: covered by the alarm on the first drain |

The msETH drain was sent by a bot that copied the attack transaction and later returned the funds; the pool was
emptied all the same.

**The rule.** Every 2-, 3- and 4-coin Curve pool logs `AddLiquidity` with its invariant and its LP supply after the
deposit. Their ratio is the value of one share, and in a healthy pool it does not fall: fees only add to it. The
re-entrant deposit of the attack mints shares after the pool's coins have already left, so inside the drain
transaction the value per share falls between the first deposit and the second. The watcher fires when it falls by
more than 10% between two deposits into one pool in one transaction, on a pool holding at least 100 LP (in a
near-empty pool the ratio is rounding dust). Logs reach the watcher one by one and not always in order, so the drop is
judged by log index, not by arrival.

`watchCurveCode` subscribes to those three logs from **every contract** on a chain, like `watchCode` for Balancer.

- **Checked on the real logs.** `evidence/curve.py` reads every Curve `AddLiquidity` log on Ethereum on the attack
  day (240 transactions) and over four ordinary months of 2026 (35,011 transactions across 101 pools, 651 of them
  with two or more deposits into one pool). The rule fires on the three drains and on nothing else. In those four
  months no ordinary deposit lost more than 0.01% of value per share; the attack's smallest fall was 42%.
  `forge test --match-contract WatcherCurve` replays them all, with two controls: at a 0.05% line it still fires only
  on the drains, and without the near-empty floor it fires on dust pools.
- **Two simpler rules failed first, and were dropped.** "Two deposits into one pool in one transaction" fired on 28
  ordinary transactions in one week. "Two deposits, then two withdrawals" fired on 4 ordinary transactions in one
  month: in their logs the attack and an ordinary batch look the same. Value per share tells them apart.
- **Live on the test networks.** A third watcher ([`deployments/curve/`](deployments/curve)) watches the Curve code on
  Base Sepolia and Unichain Sepolia. The replayer plays the real pETH drain, log for log, from a stand-in that no
  watcher lists by address:

<!-- curve:start (written by evidence/proof.py from site/data/curve/races/*.json; do not edit by hand) -->
| Real drain played | Played on | Drain tx | Alarm on Lasna | Out on Base Sepolia | Out on Unichain Sepolia |
|---|---|---|---|---|---|
| pETH/ETH drain (JPEG'd, the first of four) | Base Sepolia | [`0x1af144…`](https://base-sepolia.blockscout.com/tx/0x1af1442d272c0dcc6e530d73abc5353f0e2c742213cf184ff61d36c284ff90dd) | [-1 s](https://lasna.reactscan.net/tx/0x7d17bb659413a2cad0ff413dcb402357355ed8dc9eb440a3785c6c59c8e18421) | [1 s](https://base-sepolia.blockscout.com/tx/0x262d76b142c2aab0e5b0c6dae35954636cce0d72f56943d4147f4d1da79a3744) | [2 s](https://unichain-sepolia.blockscout.com/tx/0xbe60dded321def51905789957f351cfce0b721c4582d7aa9f3ce41f1ca72d194) |
| pETH/ETH drain (JPEG'd, the first of four) | Base Sepolia | [`0xde8ae9…`](https://base-sepolia.blockscout.com/tx/0xde8ae9bb4c894db250966492e9fccc4e866267ed70f52f27ff469e201a705da8) | [-1 s](https://lasna.reactscan.net/tx/0xfd56f04fa9f2cf3da7f9798fdbd025cefdf8d702553f94cb81f621036dce9b48) | [1 s](https://base-sepolia.blockscout.com/tx/0x37f3400e6237a09b8eef2d851f88803f7d61ec1b5b24ffdbc3daba3a5e3bb26e) | [2 s](https://unichain-sepolia.blockscout.com/tx/0x95885db7e419eb89e547ed3b3eb4e02cfd3d17a3d6e47709913aadc5286a6307) |
| pETH/ETH drain (JPEG'd, the first of four) | Base Sepolia | [`0x9a91eb…`](https://base-sepolia.blockscout.com/tx/0x9a91ebe6e03770b6ca4bfefab78e6bcf2f15b17be285c60175635efd14952434) | [-1 s](https://lasna.reactscan.net/tx/0x9482a97ca779583d08e5a38e5cd6b43eeeb23fcf56e3cc6180034a2efa230e1f) | [1 s](https://base-sepolia.blockscout.com/tx/0x02e5a5627571ba98f77083b1c441856b19071ca7b9cb35efd6903679a312aac7) | [2 s](https://unichain-sepolia.blockscout.com/tx/0x03f72159c823885fa93885e95a8658221173bc12e7cd845bf64975c419bfc6b5) |
| pETH/ETH drain (JPEG'd, the first of four) | Unichain Sepolia | [`0xe40129…`](https://unichain-sepolia.blockscout.com/tx/0xe401290c767e24fb9b13f78046ee887d4b3a33f463f6c70052c97d3ab0a81c45) | [0 s](https://lasna.reactscan.net/tx/0xa74550670e7d69071472aa1922791749d63e106fbc237a01085da806715a1e8a) | [1 s](https://base-sepolia.blockscout.com/tx/0xcddd47153795bfca97a28cd9c6c84cd45304fe66f89a5c7b705e9608e19e883a) | [2 s](https://unichain-sepolia.blockscout.com/tx/0x3438099ac529b0306221a190f6d8841b355a844d9d1f904ce03fe838c968f051) |
| pETH/ETH drain (JPEG'd, the first of four) | Unichain Sepolia | [`0xadd23a…`](https://unichain-sepolia.blockscout.com/tx/0xadd23a83ed8b342e35f3a50a260a532e88bcbcf44e2cf7d0cfc636167fcf7ea2) | [-1 s](https://lasna.reactscan.net/tx/0xda1fbef8e56f16f2b9eedc727ec428724528ecb3e1b50e13d379385e3beee5fb) | [1 s](https://base-sepolia.blockscout.com/tx/0xa52badb6de373c8a7cf7862f96435ec748794ffca7c86d91860926c82cf53d65) | [2 s](https://unichain-sepolia.blockscout.com/tx/0x017ee622a01fbd97db19d01720bc8aaea18f6fd57d7e3e7118b4893348302325) |
| pETH/ETH drain (JPEG'd, the first of four) | Unichain Sepolia | [`0xe3e4c3…`](https://unichain-sepolia.blockscout.com/tx/0xe3e4c3083d142a5de1a0ab5e32a9dd590bb68e3001a0b9da0b2ad8ac3fd077eb) | [-1 s](https://lasna.reactscan.net/tx/0xddb566f30086dc76e110df2a38ddb90e9ad3688f54d902c5b9749f3ea7b9c3f5) | [1 s](https://base-sepolia.blockscout.com/tx/0x9f327c7706debacf07e12453d9d99196d8624141fd440b76dbb0b3af294a9833) | [2 s](https://unichain-sepolia.blockscout.com/tx/0x9cbae3f1765a923507b3527390a44bfb9e076707f14d8b7da0a20e67d7f00e3a) |

An alarm at -1 s is a Lasna block stamped a second earlier than the drain's block: the networks' clocks are not in step, and the alarm names the drain tx.
<!-- curve:end -->

## Your own position, guarded where it sits

No deposit into a vault is needed. A liquidity provider keeps their Uniswap v3 position in their own wallet, approves
the guard ([`src/ElsewhereGuard.sol`](src/ElsewhereGuard.sol)) on the position manager once and registers the
position. When the watcher fires, the guard removes all of that position's liquidity and sends the tokens, fees
included, straight to the holder's wallet. The guard never holds a token, and the position NFT never moves: once the
holder adds liquidity again, it is guarded again with no new step.

- **Only the holder's own wallet is paid.** A pull goes to the wallet that registered the position, and only while it
  still owns it. A position that is sold, or whose approval is revoked, is skipped and the rest of the family is still
  pulled; the guard still confirms, so the watcher's record is complete.
- **Bounded.** Each family takes up to 16 positions, each above a minimum size; 16 pulls measured 2.31M gas on a Base
  Sepolia fork, inside the watcher's 4M callback gas.
- **Tested against the real contracts.** `forge test --match-contract GuardFork` (15 tests) runs on a Base Sepolia
  fork with the real Uniswap v3 position manager and the real Reactive callback proxy.
- **Live on both test networks**, next to the vaults, in every family: guard
  [`0x0b5fD511…4Bc4`](https://base-sepolia.blockscout.com/address/0x0b5fD5115bd5d39760aDa27918afe64F284D4Bc4) on Base
  Sepolia and [`0x5315f21a…0d34`](https://unichain-sepolia.blockscout.com/address/0x5315f21a8Cd05CA0e8c02cd1c9ee133a6Cb40d34)
  on Unichain Sepolia. A holder wallet that is neither the deployer nor the keeper,
  [`0x3d4a4B65…5C47`](https://base-sepolia.blockscout.com/address/0x3d4a4B654B74AF0156DcD3fe2c5868a751885C47), holds
  two positions on each network ([`script/GuardHolder.s.sol`](script/GuardHolder.s.sol) is everything it did). Every
  live drain run since then records where they went:

<!-- held:start (written by evidence/proof.py from site/data/races/*.json; do not edit by hand) -->
9 of 9 runs out to the holder on both networks, 3 s at the median and 3 s at the slowest. The latest ten:

| Drain | To the holder on Base Sepolia | To the holder on Unichain Sepolia |
|---|---|---|
| Base Sepolia [`0x087b27…`](https://base-sepolia.blockscout.com/tx/0x087b2774b848b954d718fed3d411cced95562ef7a262b898fb867e35542bd43b) | [1 s](https://base-sepolia.blockscout.com/tx/0x4bf0318fd51b5763404183d42476556d78e50ed959d0cd08015b75a075d6c24a), 2 positions, 200.00 + 200.00 tokens | [3 s](https://unichain-sepolia.blockscout.com/tx/0x2b3c4730959e85143f4e59f7f6e4101810323e6d738ae86478a823d62656360a), 2 positions, 200.00 + 200.00 tokens |
| Base Sepolia [`0x3a87f5…`](https://base-sepolia.blockscout.com/tx/0x3a87f519fc63fc204624decdc7a084ab1f4365019aa2baffec514490a48b9615) | [1 s](https://base-sepolia.blockscout.com/tx/0x71a19272dd2c3c9851e27516df63649c0f7774a7bf479b00cfca19ba85c05c4f), 2 positions, 200.00 + 200.00 tokens | [3 s](https://unichain-sepolia.blockscout.com/tx/0xecc37075b3d8fa62edfa5e9162a5f39cd850c8fd1e1b210ee71169b912891f7b), 2 positions, 200.00 + 200.00 tokens |
| Base Sepolia [`0x7d845c…`](https://base-sepolia.blockscout.com/tx/0x7d845cb0cd122c973d618f553c416f39cdeb682d61d0db6865977f5b7f4a3a97) | [1 s](https://base-sepolia.blockscout.com/tx/0x0f83d5164efe12564da78b6349bf34606a5f0ea16654064a3914fd1a99c406fc), 2 positions, 200.00 + 200.00 tokens | [2 s](https://unichain-sepolia.blockscout.com/tx/0xe083173f1b19bf7e40521bb7589243d240b4352ccf313b4e597f80907424ae3e), 2 positions, 200.00 + 200.00 tokens |
| Base Sepolia [`0xe493d5…`](https://base-sepolia.blockscout.com/tx/0xe493d554a408a5973b5c4530706808fbede1548501e81990aaac1fa538c82595) | [1 s](https://base-sepolia.blockscout.com/tx/0x944b4450774b566359df4f81e445747a20a2990ae159563d85c2d2d7dfdf6e30), 2 positions, 200.00 + 200.00 tokens | [3 s](https://unichain-sepolia.blockscout.com/tx/0x9603b692dfeb339f0b318d48d52f55d9b8dd0713e46dd941cf4fe9440d827834), 2 positions, 200.00 + 200.00 tokens |
| Unichain Sepolia [`0x23f3ca…`](https://unichain-sepolia.blockscout.com/tx/0x23f3ca9b9a906401fe787dd088442399afca2f2be6a6f88692c7ce5dbd4dfcba) | [1 s](https://base-sepolia.blockscout.com/tx/0xcd82fe263f083f8094234fb52015c726b2c298aa2dcaeee75e6a1e4054b29328), 2 positions, 200.00 + 200.00 tokens | [2 s](https://unichain-sepolia.blockscout.com/tx/0xf0303c2c730bbeba7de299e4098918e9ec0834ca31f3c34c1c0e5c0895d7b2ee), 2 positions, 200.00 + 200.00 tokens |
| Unichain Sepolia [`0xdfc678…`](https://unichain-sepolia.blockscout.com/tx/0xdfc6786120e4bdda463f8f833f735adde508e36b54f3b3f91266c438237e3694) | [2 s](https://base-sepolia.blockscout.com/tx/0xade0c2cae082311a5712b43834222e72440b5f467715df639c93702af4ca032d), 2 positions, 200.00 + 200.00 tokens | [3 s](https://unichain-sepolia.blockscout.com/tx/0x75ef0c884fe1567e1f8a6f652753765c4e9f891ac0ab4629b87b6835fe9036eb), 2 positions, 200.00 + 200.00 tokens |
| Unichain Sepolia [`0x598323…`](https://unichain-sepolia.blockscout.com/tx/0x598323181ecdccdf91c57c42513ee8d64448d63c83085db3965417deeb8be5f5) | [2 s](https://base-sepolia.blockscout.com/tx/0xfc441c80652e1876d4b1dcf2a3c8d0fccfeecb7c0c66a76951da5d3c01cb9f52), 2 positions, 200.00 + 200.00 tokens | [3 s](https://unichain-sepolia.blockscout.com/tx/0x772690e7d89ff100365fab2b584187f87fea3a2772768480a05a740eb046f1c6), 2 positions, 200.00 + 200.00 tokens |
| Unichain Sepolia [`0xba2676…`](https://unichain-sepolia.blockscout.com/tx/0xba2676779f6f99a32af75471d7e6fb3dd5130f6d866b060bbf51f335d48ed8bb) | [2 s](https://base-sepolia.blockscout.com/tx/0x4d150c1a0c11b898f3edd9a5c9c91d5c660439d59e8e25fdb3bec4f68ab76f81), 2 positions, 200.00 + 200.00 tokens | [3 s](https://unichain-sepolia.blockscout.com/tx/0x95e8ac84c020801b8ba48bb1922407a5721335c71d0ee6c642784fc1fa42d9fd), 2 positions, 200.00 + 200.00 tokens |
| Base Sepolia [`0xf2e7f0…`](https://base-sepolia.blockscout.com/tx/0xf2e7f091f915bb7efc3bcb3bbe07f1333a7891bca5b52f5d345644d67297ca5c) | [2 s](https://base-sepolia.blockscout.com/tx/0x7f7ec0fc828ccff02a188c3ed887e12c9bc1f4e86c096de2702c375b4b28585c), 2 positions, 200.00 + 200.00 tokens | [3 s](https://unichain-sepolia.blockscout.com/tx/0x7531927b7a244371c3223bf6580ae93ec2801e753657fbe97fcb5fbff6264392), 2 positions, 200.00 + 200.00 tokens |
<!-- held:end -->

## Live on Reactive Lasna, Base Sepolia and Unichain Sepolia

| Contract | Network | Address |
|---|---|---|
| ElsewhereWatcher (reactive contract) | Reactive Lasna | [`0x168Cc99cFEEd09619843D8Ad7d100bB1A3556a8E`](https://lasna.reactscan.net/address/0x168Cc99cFEEd09619843D8Ad7d100bB1A3556a8E) |
| ElsewhereVault | Base Sepolia | [`0x2589cD065Ff855EA88ceFB516Ff36e174fBdd43f`](https://base-sepolia.blockscout.com/address/0x2589cD065Ff855EA88ceFB516Ff36e174fBdd43f) |
| ElsewhereVault | Unichain Sepolia | [`0x2589cD065Ff855EA88ceFB516Ff36e174fBdd43f`](https://unichain-sepolia.blockscout.com/address/0x2589cD065Ff855EA88ceFB516Ff36e174fBdd43f) |
| PublicDrain (anyone can fire it) | Base Sepolia | [`0x576EFeC5bBF7499DEC3439DB6E7eFB08A9DA9232`](https://base-sepolia.blockscout.com/address/0x576EFeC5bBF7499DEC3439DB6E7eFB08A9DA9232) |
| PublicDrain (anyone can fire it) | Unichain Sepolia | [`0x630B7Db3054f811277A3B8Efe409Aa44090aaB99`](https://unichain-sepolia.blockscout.com/address/0x630B7Db3054f811277A3B8Efe409Aa44090aaB99) |

Every other address (pools, tokens, the test attacker, the replayers) is in [`deployments/`](deployments). All 15
contracts we deployed are verified on Sourcify, so the source behind each address can be read and rebuilt:
[watcher](https://repo.sourcify.dev/5318007/0x168Cc99cFEEd09619843D8Ad7d100bB1A3556a8E),
[vault on Base Sepolia](https://repo.sourcify.dev/84532/0x2589cD065Ff855EA88ceFB516Ff36e174fBdd43f),
[vault on Unichain Sepolia](https://repo.sourcify.dev/1301/0x2589cD065Ff855EA88ceFB516Ff36e174fBdd43f), plus the test
tokens, test attacker, replayer and public drain on both networks.

### Full loop, both directions

Each run: a drain on one network → the watcher's alarm on Lasna → both vaults exit every pool of that protocol.
<!-- loops:start (written by evidence/proof.py from site/data/summary.json; do not edit by hand) -->
**188 live runs, 188 complete: out on both networks in 2,000 ms at the median, 2,800 ms at p90, 3,000 ms at the slowest.**

| Drain | Fired on | Complete | Exit on the same network, median | Exit on the other network, median | Full loop, median | p90 | Slowest |
|---|---|---|---|---|---|---|---|
| Drain pattern (KyberSwap shape) | Base Sepolia | 63 of 63 | 1,200 ms | 1,800 ms | **1,800 ms** | 2,400 ms | 2,800 ms |
| Drain pattern (KyberSwap shape) | Unichain Sepolia | 42 of 42 | 2,000 ms | 1,500 ms | **2,000 ms** | 3,000 ms | 3,000 ms |
| KyberSwap Elastic replay | Base Sepolia | 15 of 15 | 1,000 ms | 1,800 ms | **1,800 ms** | 2,200 ms | 2,400 ms |
| KyberSwap Elastic replay | Unichain Sepolia | 10 of 10 | 2,000 ms | 1,600 ms | **2,000 ms** | 3,000 ms | 3,000 ms |
| Balancer V2 replay | Base Sepolia | 15 of 15 | 1,600 ms | 2,400 ms | **2,400 ms** | 2,600 ms | 3,000 ms |
| Balancer V2 replay | Unichain Sepolia | 15 of 15 | 2,000 ms | 1,600 ms | **2,000 ms** | 3,000 ms | 3,000 ms |
| CrossCurve replay | Base Sepolia | 16 of 16 | 1,000 ms | 1,700 ms | **1,700 ms** | 2,600 ms | 2,800 ms |
| CrossCurve replay | Unichain Sepolia | 12 of 12 | 2,000 ms | 1,400 ms | **2,000 ms** | 2,000 ms | 3,000 ms |

Times are block slot times: Base Sepolia makes exactly five blocks a second and Unichain Sepolia one, so a block's time is its timestamp plus 200 ms for each earlier block in the same second ([`evidence/add_ms.py`](evidence/add_ms.py); `--grid` shows the grid holding). The full loop is the later of the two exits, so it covers every leg: the drain, Reactive Lasna, the watcher's rule, both callbacks and both vaults.
<!-- loops:end -->

From [`site/data/summary.json`](site/data/summary.json) (`evidence/summary.py`). Two of the runs:

| Drain on | Drain tx | Alarm on Lasna | Exit on Base Sepolia | Exit on Unichain Sepolia |
|---|---|---|---|---|
| Base Sepolia | [`0xdc840b…7a49`](https://base-sepolia.blockscout.com/tx/0xdc840baba843ce243ebda4b67971e9894f9f6e383143250fdce5046640b97a49) | [`0x7e1b97…e70c`](https://lasna.reactscan.net/tx/0x7e1b970c13ef4b61a6d63beb7c9c64e97016ffc5e59f530257cb0740dc26e70c) | [`0x50da73…7374`](https://base-sepolia.blockscout.com/tx/0x50da73f117eef6ac4d08d6e9db00b92f9d9930df62fd06d5299cfc396c987374) **2 s** | [`0xb00aaa…d80c`](https://unichain-sepolia.blockscout.com/tx/0xb00aaa69f6658b97473494182c30d182f4a555ce7f2127b0ae1231f6d37ad80c) **3 s** |
| Unichain Sepolia | [`0xe00455…1868`](https://unichain-sepolia.blockscout.com/tx/0xe004555ecc548bf1ea1f75b3b1da5fc6e47499763b25b4142591bc1744401868) | [`0xe5e468…065eb`](https://lasna.reactscan.net/tx/0xe5e468fffad1185dc19f24b5c20317a4d9ac2bbdfa4f3f1614d4078c5f6065eb) | [`0x409459…c369`](https://base-sepolia.blockscout.com/tx/0x4094595c1675540898c6313238f8607754ceb00d23e6006dba833bcfe48fc369) **1 s** | [`0xa3b000…1543`](https://unichain-sepolia.blockscout.com/tx/0xa3b00017503f7fbd7211bef4bbe11d886ff809ed5b7bb68a03146420eabf1543) **2 s** |

Every run is appended to [`site/data/races/`](site/data/races) by `evidence/race.py`.

### Real attacks, replayed live

The replayer re-emits the attacker's own transaction, log for log, from a stand-in for the attacked contract on a test
network. The watcher sees the same events, in the same order, that it would have seen on mainnet that day.

| Attack replayed | Replayed on | Replay tx | Alarm on Lasna | Exit on Base Sepolia | Exit on Unichain Sepolia | Attacker's next chain, that day |
|---|---|---|---|---|---|---|
| CrossCurve (1 event) | Base Sepolia | [`0x1c5dbe…8e23`](https://base-sepolia.blockscout.com/tx/0x1c5dbeca0f07e60e2a66667f3c8786f8f82949611e7386f6d90a3a9c88de8e23) | [`0x628b34…219c`](https://lasna.reactscan.net/tx/0x628b342e4b2e48a94d0900ee455d83c65442b4b44fc7e1013bac97bf7943219c) | [`0xeececa…5193`](https://base-sepolia.blockscout.com/tx/0xeececa193926443ba35b1c67112fbde41920b7dabb6aeae0148ad9a7bf2a5193) **1 s** | [`0x0a86e4…c759`](https://unichain-sepolia.blockscout.com/tx/0x0a86e412e297ea5f9bbb7d39c36954de1613fa0db4a16c21e8ecf7e9a355c759) **3 s** | Arbitrum, 1,960 s later |
| KyberSwap Elastic (15 events) | Unichain Sepolia | [`0x02665c…ae25`](https://unichain-sepolia.blockscout.com/tx/0x02665cd112c512b40e75954a4d576af88f84a0bb9d17fa8cfdfc225a6b10ae25) | [`0xa60fea…eede`](https://lasna.reactscan.net/tx/0xa60fead3639e979c971b48ef681df824e6926758589580cd5b7da1a11e93eede) | [`0x2f4e01…bd96`](https://base-sepolia.blockscout.com/tx/0x2f4e018dc7c2028062961e2182ea707af57890ca04e40e36b470518fa0e2bd96) **1 s** | [`0x68fbf5…a0ff`](https://unichain-sepolia.blockscout.com/tx/0x68fbf5cbdb8e6974932221f143c0b70f0ace9109dfde1a79c2f60c79eaf3a0ff) **2 s** | Ethereum, 62 s later |
| Balancer V2 (226 events) | Base Sepolia | [`0xe79124…bb55`](https://base-sepolia.blockscout.com/tx/0xe791244e81cd40eaca44035f2526c44593f47c1955cd795a33dda6756815bb55) | [`0xcb2fcf…5071`](https://lasna.reactscan.net/tx/0xcb2fcff4e333d5d5a4ebc02d2897fac7faca6150922ea686cfe78b4711665071) | [`0xfa7e8f…18b9`](https://base-sepolia.blockscout.com/tx/0xfa7e8f811514899358beaf4101f37964906c6ad4d2e7d744d415f89bc3d518b9) **1 s** | [`0x53e335…af18`](https://unichain-sepolia.blockscout.com/tx/0x53e335a59b6dcff55aac248dc673b80448b949c7271c0ae9c24b5ebea7faaf18) **2 s** | Base, 88 s later |

### Each leg, measured

- **Origin block → Reactive.** Base Sepolia and Unichain Sepolia blocks reach Lasna within a second; on mainnet,
  Base and Arbitrum within 1 s and Ethereum within 6 s (600 Reactive blocks each,
  [`site/data/lag/`](site/data/lag), `evidence/reactive_lag.py`).
- **Drain → exit.** Every exit of every live run landed within 3,000 ms of the drain block, the fastest in 800 ms
  ([full table](#full-loop-both-directions)).

### What it costs to run

Read from the chains, not estimated ([`site/data/cost.json`](site/data/cost.json), `evidence/cost.py`):

- An ordinary pool event costs the watcher about 111k gas; an alarm with its cross-chain fan-out about 210k to 245k.
- A whole drain cycle (the drain, the alarm, both exits, and putting every vault back in its pools) averaged
  0.33 lREACT from the watcher's reserve over the five live cycles above.
- An exit costs the vault 0.7M to 1.1M gas depending on how many pools it pulls (2 to 4): under 0.00001 ETH on
  either network.
- On Reactive mainnet, watching the Balancer V2 Vault code on all seven networks was priced at 56 to 107 REACT a day before deploying: 5,045 Vault swaps in the 24 hours to 2026-12-04 (Ethereum 1,685, Base 1,028, Arbitrum 2,086, Avalanche 68, BSC 148, HyperEVM 30), each one delivery at the gas measured above ([`site/data/mainnet-cost.json`](site/data/mainnet-cost.json), `evidence/mainnet_cost.py`). The live watcher's own balance now gives the real figure: see [On mainnet now](#on-mainnet-now).

## How it works

**ElsewhereWatcher** ([`src/ElsewhereWatcher.sol`](src/ElsewhereWatcher.sol)) is the reactive contract, on Reactive mainnet and on Lasna. It
groups the pools of one protocol into a *family* across chains, subscribes to their events, and counts them per
transaction. Four rule kinds cover the incidents above:

- **CL**: on concentrated-liquidity pools, the same transaction mints, burns and swaps at least twice on each of at
  least N pools (KyberSwap).
- **Vault**: at least N swaps on one pool inside one transaction (Balancer).
- **Tripwire**: an event that should never fire in normal use fires (CrossCurve).
- **Curve**: a pool's value per share, read from its own deposit log, falls by more than 10% between two deposits in
  one transaction (the Curve pools of 30 Jul 2023).

When a rule fires, the watcher opens an incident and sends one exit callback to every vault registered in that
family, on every chain, in the same `react()`. A cooldown folds a burst of attack transactions into one incident, and
the watcher listens for each vault's `Exited` event to confirm the exit landed.

**ElsewhereVault** ([`src/ElsewhereVault.sol`](src/ElsewhereVault.sol)) holds depositors' Uniswap v3 liquidity on each
chain. Its `exit` callback, callable only by Reactive's callback proxy on behalf of the watcher, removes every
position in the family and holds the tokens in the vault. Depositors can withdraw at any time, in or out. After a
delay the owner (or any depositor of that pool) can put the liquidity back with `reenter`. `armed()` is true only
when the vault's callback reserve covers an exit and it owes Reactive nothing.

**Health check** ([`evidence/health.py`](evidence/health.py)) confirms before every run that the watcher is funded
with no debt, every vault is registered and armed, and every emitter is watched. `race.py` refuses to fire otherwise.

## Run it yourself

```bash
# Foundry 1.5+
forge test                                      # rules on the real attack logs, gas on the real Reactive system
                                                # contract, the full loop and invariant fuzzing on real forks

python3 evidence/verify.py                      # every deployed address, live run and attack tx in site/data, checked on chain
                                                # (Python only, no keys; see docs/verify.md)
python3 evidence/health.py                      # is everything armed right now?
python3 evidence/race.py pattern --on base      # fire a drain on Base Sepolia, time the full loop (needs PRIVATE_KEY)
python3 evidence/near_miss.py --on base        # the drain's shape on too few pools: must stay quiet (needs PRIVATE_KEY)
python3 evidence/summary.py                     # medians and slowest full loop over every live run
python3 evidence/proof.py --tests              # the "Measured" table above, rebuilt from the data, Sourcify and forge
python3 evidence/mainnet_cost.py                # a day of Balancer V2 swaps priced on Reactive mainnet
python3 evidence/reactive_lag.py --network lasna  # how fast each origin chain reaches Reactive
python3 evidence/cost.py                        # what the deployment has cost so far
```

Deploying your own copy: `script/DeployWatcher.s.sol` on Lasna, then `script/DeployChain.s.sol` on each network
(with `WATCHER` set), then `script/ConfigureWatcher.s.sol` on Lasna. Always pass `--slow`.
`script/DeployPublicDrain.s.sol` adds the drain anyone can fire; `ops/keeper.py setup` then `ops/keeper.py run`
(or `ops/elsewhere-keeper.service`) puts the pools back in after every exit; `ops/relay.py` (or
`ops/elsewhere-relay.service`) fires the public drain for visitors with no wallet.

## Repository

| Path | What is there |
|---|---|
| `src/` | the watcher, the vault, and test-network helpers (test token, pattern attacker, replayer) |
| `test/` | Foundry tests; `test/invariant/` the stateful fuzz suites ([what they hold](docs/slither.md)); `test/fixtures/` the real attack and ordinary-day logs |
| `script/` | deploy, configure and replay scripts |
| `evidence/` | the scripts that produced every number in this README |
| `site/data/` | their output: incidents, races, latency, cost, health |
| `deployments/` | every deployed address, per chain |

## License

MIT
