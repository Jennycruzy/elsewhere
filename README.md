# ELSEWHERE

When a DeFi protocol is drained on one chain, the attacker usually goes on to drain the same protocol on the other
chains, one after another. ELSEWHERE watches every chain at once, and the moment the first drain lands it pulls your
liquidity out of that protocol on all your other chains, before the attacker gets there.

Detection and the cross-chain exit both run on Reactive Network: a reactive contract on Reactive reads the drain
on the origin chain and sends the exit callback to the vault on every other chain. Nobody has to be awake, and no bot
or keeper has to be running.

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

Every other address (pools, tokens, the test attacker, the replayers) is in [`deployments/`](deployments).

### Full loop, both directions

Each run: a drain on one network → the watcher's alarm on Lasna → both vaults exit every pool of that protocol.
Seconds are measured from the drain's block time to each exit's block time.

| Drain on | Drain tx | Alarm on Lasna | Exit on Base Sepolia | Exit on Unichain Sepolia |
|---|---|---|---|---|
| Base Sepolia | [`0xdc840b…7a49`](https://base-sepolia.blockscout.com/tx/0xdc840baba843ce243ebda4b67971e9894f9f6e383143250fdce5046640b97a49) | [`0x7e1b97…e70c`](https://lasna.reactscan.net/tx/0x7e1b970c13ef4b61a6d63beb7c9c64e97016ffc5e59f530257cb0740dc26e70c) | [`0x50da73…7374`](https://base-sepolia.blockscout.com/tx/0x50da73f117eef6ac4d08d6e9db00b92f9d9930df62fd06d5299cfc396c987374) **2 s** | [`0xb00aaa…d80c`](https://unichain-sepolia.blockscout.com/tx/0xb00aaa69f6658b97473494182c30d182f4a555ce7f2127b0ae1231f6d37ad80c) **3 s** |
| Unichain Sepolia | [`0xe00455…1868`](https://unichain-sepolia.blockscout.com/tx/0xe004555ecc548bf1ea1f75b3b1da5fc6e47499763b25b4142591bc1744401868) | [`0xe5e468…065eb`](https://lasna.reactscan.net/tx/0xe5e468fffad1185dc19f24b5c20317a4d9ac2bbdfa4f3f1614d4078c5f6065eb) | [`0x409459…c369`](https://base-sepolia.blockscout.com/tx/0x4094595c1675540898c6313238f8607754ceb00d23e6006dba833bcfe48fc369) **1 s** | [`0xa3b000…1543`](https://unichain-sepolia.blockscout.com/tx/0xa3b00017503f7fbd7211bef4bbe11d886ff809ed5b7bb68a03146420eabf1543) **2 s** |

Every run is appended to [`site/data/races/`](site/data/races) by `evidence/race.py`.

### Each leg, measured

- **Origin block → Reactive.** Base Sepolia and Unichain Sepolia blocks reach Lasna within a second; on mainnet,
  Base and Arbitrum within 1 s and Ethereum within 6 s (600 Reactive blocks each,
  [`site/data/lag/`](site/data/lag), `evidence/reactive_lag.py`).
- **Alarm → exit.** The callback lands on both destination networks 1 to 3 seconds after the drain block.

### What it costs to run

Read from the chains, not estimated ([`site/data/cost.json`](site/data/cost.json), `evidence/cost.py`):

- An ordinary pool event costs the watcher about 111k gas; an alarm with its cross-chain fan-out about 211k.
- A whole drain cycle (the drain, the alarm, both exits, and putting every vault back in its pools) took
  0.44 lREACT from the watcher's reserve.
- One exit that pulls 4 pools costs the vault about 1.09M gas: 0.0000065 ETH on Base Sepolia and 0.0000016 ETH on
  Unichain Sepolia.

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
forge test                                      # 56 tests: rules on the real attack logs, gas on the real
                                                # Reactive system contract, the full loop on a Base Sepolia fork

python3 evidence/health.py                      # is everything armed right now?
python3 evidence/race.py pattern --on base      # fire a drain on Base Sepolia, time the full loop (needs PRIVATE_KEY)
python3 evidence/reactive_lag.py --network lasna  # how fast each origin chain reaches Reactive
python3 evidence/cost.py                        # what the deployment has cost so far
```

Deploying your own copy: `script/DeployWatcher.s.sol` on Lasna, then `script/DeployChain.s.sol` on each network
(with `WATCHER` set), then `script/ConfigureWatcher.s.sol` on Lasna. Always pass `--slow`.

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
