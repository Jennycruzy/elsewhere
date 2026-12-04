# ELSEWHERE

[![track](https://img.shields.io/badge/Reactive%20Omni%20Buildathon-Every%20Second%20Counts-e0321c)](#for-the-judges)
[![CI](https://github.com/Jennycruzy/elsewhere/actions/workflows/ci.yml/badge.svg)](https://github.com/Jennycruzy/elsewhere/actions/workflows/ci.yml)
[![Sourcify](https://img.shields.io/badge/Sourcify-21%2F21%20verified-1f7a4d)](#live-on-reactive-lasna-base-sepolia-and-unichain-sepolia)
[![tests](https://img.shields.io/badge/forge%20tests-111%20passing-1f7a4d)](#run-it-yourself)
[![live](https://img.shields.io/badge/live-Lasna%20%C2%B7%20Base%20Sepolia%20%C2%B7%20Unichain%20Sepolia-141413)](https://elsewhere.38-49-216-59.sslip.io/app/)

**When a DeFi protocol is hacked on one chain, ELSEWHERE pulls your liquidity out of that protocol on every other
chain in seconds, before the attacker gets there.**

The attacker of KyberSwap Elastic went from Base to Ethereum in 62 seconds. The attacker of Balancer V2 went from
Ethereum to Base in 88. Nobody pulls their liquidity out by hand that fast. ELSEWHERE watches every chain at once, and
the first drain is its signal to leave everywhere else.

**[Site](https://elsewhere.38-49-216-59.sslip.io/)** · **[Set off a drain](https://elsewhere.38-49-216-59.sslip.io/app/drain/)** · [Live status](https://elsewhere.38-49-216-59.sslip.io/app/) ·
[Try it with your wallet](https://elsewhere.38-49-216-59.sslip.io/app/vault/) · [Check every number](docs/verify.md)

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

### Measured

<!-- proof:start (written by evidence/proof.py from site/data; do not edit by hand) -->
| What | Measured |
|---|---|
| Live runs: a drain, the alarm on Lasna, both networks out | **70 of 70** complete; out on both networks in **2,000 ms** at the median, 2,800 ms at p90, **3,000 ms** at the slowest |
| Near misses: the drain's shape on too few pools | **50 of 50** quiet: no alarm, no exit |
| Real attacks replayed from the attacker's own logs | **3**; the attacker needed **62 s to 33 min** to reach the next chain |
| Copies of the same code run by other teams, 3 Nov 2025 | **25 of 25** real drains caught by the rule, **0** of the other 3,464 transactions; 4 of the 5 drain wallets were not the Ethereum attacker |
| Live runs on a copy no watcher lists | **6 of 6** complete; out on both networks in **3 s** at the median, **3 s** at the slowest |
| Curve pools run by four teams, 30 Jul 2023 | **3 of 3** drains whose log carries value per share caught (it fell 42% or more), the first 5 h 57 min before the last pool fell; 4 wallets |
| Curve rule on four ordinary months of 2026 | **0** alarms on 35,011 transactions across 101 pools, 651 of them with two or more deposits into one pool; worst ordinary fall 0.01% against a 10% line |
| Live runs of the first Curve drain, from a pool no watcher lists | **6 of 6** complete; out on both networks in **2 s** at the median, **2 s** at the slowest |
| On-chain checks by `evidence/verify.py`, no keys needed | **1,526 passed, 0 failed** (2026-12-04) |
| Contracts verified on Sourcify | **21 of 21** |
| Foundry tests | **111 of 111** passing |
<!-- proof:end -->

### Check it yourself in 90 seconds

1. Open **[Run a drain](https://elsewhere.38-49-216-59.sslip.io/app/drain/)** and press **Fire it for me**: no wallet needed. The page shows the
   drain, the watcher's alarm on Reactive Lasna and the exit on both networks, each with its hash and its second.
   (Or fire it from your own wallet, or follow the most recent drain anyone fired.)
2. Open any row of [Full loop, both directions](#full-loop-both-directions) in the explorers: three networks, one
   drain.
3. Run `python3 evidence/verify.py`: it re-reads every live run, near miss, deployed address and real attack
   transaction from public RPCs and prints what passed.

### For the judges

| Judged on | Where to see it |
|---|---|
| **Execution:** reactive transactions and the callbacks they trigger | Every live run lists the drain, the `react()` transaction on Lasna and both callbacks, with explorer links: the [site's live runs](https://elsewhere.38-49-216-59.sslip.io/#live), [`site/data/races/`](site/data/races), and the [Run a drain](https://elsewhere.38-49-216-59.sslip.io/app/drain/) page for a new one |
| **Integration:** does the reactive contract do real work | All detection happens inside the watcher's `react()` ([`src/ElsewhereWatcher.sol`](src/ElsewhereWatcher.sol)): it counts each log once, keeps per-transaction counters across separate deliveries, runs three rule types taken from real exploits, opens one incident per attack, sends one exit per vault on every chain and records each vault's confirmation. Nothing off-chain sits in that path |
| **Usefulness:** a problem real users have | [Why minutes matter](#why-minutes-matter): three real attacks, the attacker's next chain 62 s to 33 min later; ordinary mainnet days and 50 live near misses stay quiet; [mainnet cost](#what-it-costs-to-run) 8 to 15 cents a day |
| **Craft:** readable code, working demo, documentation | Tests and CI on every push, 15 contracts verified on Sourcify, [`docs/verify.md`](docs/verify.md), the [site](https://elsewhere.38-49-216-59.sslip.io/) and its [status page](https://elsewhere.38-49-216-59.sslip.io/app/) reading the contracts from your browser |
| **Every Second Counts:** latency across the full loop | Every run is timed from the drain's block to the last exit's block, both directions, on both networks: [Full loop, both directions](#full-loop-both-directions) |

### How it runs

Detection and the cross-chain exit both run on Reactive Network: a reactive contract on Reactive reads the drain
on the origin chain and sends the exit callback to the vault on every other chain. Nobody has to be awake, and no bot
has to be running for the exit. (On the test networks, a small keeper puts the pools back in 30 seconds after each
exit, so the next visitor's drain has liquidity to pull. It is an ordinary shareholder: any depositor can do the same.
A relay, [`ops/relay.py`](ops/relay.py), sends the public drain for visitors with no wallet; it can call nothing
else.)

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
**70 live runs, 70 complete: out on both networks in 2,000 ms at the median, 2,800 ms at p90, 3,000 ms at the slowest.**

| Drain | Fired on | Complete | Exit on the same network, median | Exit on the other network, median | Full loop, median | p90 | Slowest |
|---|---|---|---|---|---|---|---|
| Drain pattern (KyberSwap shape) | Base Sepolia | 26 of 26 | 1,400 ms | 1,900 ms | **1,900 ms** | 2,400 ms | 2,800 ms |
| Drain pattern (KyberSwap shape) | Unichain Sepolia | 15 of 15 | 2,000 ms | 1,600 ms | **2,000 ms** | 3,000 ms | 3,000 ms |
| KyberSwap Elastic replay | Base Sepolia | 5 of 5 | 800 ms | 1,800 ms | **1,800 ms** | 2,200 ms | 2,400 ms |
| KyberSwap Elastic replay | Unichain Sepolia | 4 of 4 | 2,000 ms | 1,500 ms | **2,000 ms** | 2,000 ms | 2,000 ms |
| Balancer V2 replay | Base Sepolia | 5 of 5 | 1,600 ms | 1,800 ms | **1,800 ms** | 2,600 ms | 3,000 ms |
| Balancer V2 replay | Unichain Sepolia | 5 of 5 | 2,000 ms | 1,600 ms | **2,000 ms** | 2,000 ms | 3,000 ms |
| CrossCurve replay | Base Sepolia | 6 of 6 | 1,400 ms | 2,100 ms | **2,100 ms** | 2,600 ms | 2,800 ms |
| CrossCurve replay | Unichain Sepolia | 4 of 4 | 2,000 ms | 1,300 ms | **2,000 ms** | 2,000 ms | 2,000 ms |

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
- On Reactive mainnet, watching every Balancer V2 pool on Ethereum, Base and Arbitrum would cost
  50 to 95 REACT a day, about $0.08 to $0.15: 4,485 Vault swaps in the 24 hours to
  2026-12-03 (1,136 / 899 / 2,450), each one delivery at the gas measured above, Reactive mainnet at
  100 gwei and REACT at $0.00162142 ([`site/data/mainnet-cost.json`](site/data/mainnet-cost.json), `evidence/mainnet_cost.py`).

## How it works

**ElsewhereWatcher** ([`src/ElsewhereWatcher.sol`](src/ElsewhereWatcher.sol)) is the reactive contract on Lasna. It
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
forge test                                      # 60 tests: rules on the real attack logs, gas on the real
                                                # Reactive system contract, the full loop on a Base Sepolia fork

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
| `test/` | Foundry tests; `test/fixtures/` holds the real attack and ordinary-day logs |
| `script/` | deploy, configure and replay scripts |
| `evidence/` | the scripts that produced every number in this README |
| `site/data/` | their output: incidents, races, latency, cost, health |
| `deployments/` | every deployed address, per chain |

## License

MIT
