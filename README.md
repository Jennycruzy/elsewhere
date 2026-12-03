# ELSEWHERE

[![CI](https://github.com/Jennycruzy/elsewhere/actions/workflows/ci.yml/badge.svg)](https://github.com/Jennycruzy/elsewhere/actions/workflows/ci.yml)
[![Sourcify](https://img.shields.io/badge/Sourcify-15%2F15%20verified-1f7a4d)](#live-on-reactive-lasna-base-sepolia-and-unichain-sepolia)
[![live](https://img.shields.io/badge/live-Lasna%20%C2%B7%20Base%20Sepolia%20%C2%B7%20Unichain%20Sepolia-141413)](https://elsewhere.38-49-216-59.sslip.io/app/)
[![tests](https://img.shields.io/badge/forge%20tests-60%20passing-1f7a4d)](#run-it-yourself)

When a DeFi protocol is drained on one chain, the attacker usually goes on to drain the same protocol on the other
chains, one after another. ELSEWHERE watches every chain at once, and the moment the first drain lands it pulls your
liquidity out of that protocol on all your other chains, before the attacker gets there.

**Site: [elsewhere.38-49-216-59.sslip.io](https://elsewhere.38-49-216-59.sslip.io/)** · the three attacks replayed against
their own clocks, every live run, a [live status page](https://elsewhere.38-49-216-59.sslip.io/app/) that reads the
contracts from your browser, **[set off a drain yourself](https://elsewhere.38-49-216-59.sslip.io/app/drain/)** from your own wallet and watch both
networks get out, and **[try it with your own wallet](https://elsewhere.38-49-216-59.sslip.io/app/vault/)**: take free test tokens, deposit into a
watched pool, and withdraw.

Detection and the cross-chain exit both run on Reactive Network: a reactive contract on Reactive reads the drain
on the origin chain and sends the exit callback to the vault on every other chain. Nobody has to be awake, and no bot
has to be running for the exit. (On the test networks, a small keeper puts the pools back in 30 seconds after each
exit, so the next visitor's drain has liquidity to pull. It is an ordinary shareholder: any depositor can do the same.)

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
Seconds are measured from the drain's block time to each exit's block time; "full loop" is the later of the two
exits, so it covers every leg.

**70 live runs, 70 complete: out on both networks in 2 s at the median, 3 s at the slowest.**

| Drain | Fired on | Complete | Full loop, median | Full loop, slowest |
|---|---|---|---|---|
| Drain pattern (KyberSwap shape) | Base Sepolia | 26 of 26 | 2 s | 3 s |
| Drain pattern (KyberSwap shape) | Unichain Sepolia | 15 of 15 | 2 s | 3 s |
| KyberSwap Elastic replay | Base Sepolia | 5 of 5 | 2 s | 3 s |
| KyberSwap Elastic replay | Unichain Sepolia | 4 of 4 | 2 s | 2 s |
| Balancer V2 replay | Base Sepolia | 5 of 5 | 2 s | 3 s |
| Balancer V2 replay | Unichain Sepolia | 5 of 5 | 2 s | 3 s |
| CrossCurve replay | Base Sepolia | 6 of 6 | 2.5 s | 3 s |
| CrossCurve replay | Unichain Sepolia | 4 of 4 | 2 s | 2 s |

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
- **Alarm → exit.** The callback lands on both destination networks 1 to 3 seconds after the drain block, in all
  70 live runs.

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
transaction. Three rule kinds cover the three incidents above:

- **CL**: on concentrated-liquidity pools, the same transaction mints, burns and swaps at least twice on each of at
  least N pools (KyberSwap).
- **Vault**: at least N swaps on one pool inside one transaction (Balancer).
- **Tripwire**: an event that should never fire in normal use fires (CrossCurve).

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
python3 evidence/mainnet_cost.py                # a day of Balancer V2 swaps priced on Reactive mainnet
python3 evidence/reactive_lag.py --network lasna  # how fast each origin chain reaches Reactive
python3 evidence/cost.py                        # what the deployment has cost so far
```

Deploying your own copy: `script/DeployWatcher.s.sol` on Lasna, then `script/DeployChain.s.sol` on each network
(with `WATCHER` set), then `script/ConfigureWatcher.s.sol` on Lasna. Always pass `--slow`.
`script/DeployPublicDrain.s.sol` adds the drain anyone can fire; `ops/keeper.py setup` then `ops/keeper.py run`
(or `ops/elsewhere-keeper.service`) puts the pools back in after every exit.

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
