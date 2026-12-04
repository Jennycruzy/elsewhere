# Checking every number yourself

```bash
git clone https://github.com/Jennycruzy/elsewhere && cd elsewhere
python3 evidence/verify.py
```

Python 3 only: no keys, no wallet, no installs. It reads public RPCs and ends with `N checks passed, 0 failed`
(exit code 0), or prints each `FAIL` line and exits 1.

| Part | What it checks |
|---|---|
| `deployments` | every address in `deployments/*.json`, `deployments/copies/*.json`, `deployments/curve/*.json` and `deployments/mainnet/*.json` has code on its network (Lasna, Base Sepolia, Unichain Sepolia, Reactive mainnet, Base, Arbitrum) |
| `races` | for every live run in `site/data/races/*.json` (and, against each set's own watcher and vaults, `site/data/copies/races/*.json` and `site/data/curve/races/*.json`): the drain tx succeeded in the recorded block at the recorded time; the watcher's `Alarm` on Reactive Lasna names that drain tx and its chain; each vault's `Exited` names it too, with the recorded number of pools pulled; every "seconds" figure equals exit block time minus drain block time; where a run records a guard exit, the guard's `Exited` names the drain, and every recorded pull is a `Pulled` log paying that holder that amount, with the tokens transferred to that holder in the same tx |
| `incidents` | every real attack tx in `site/data/incidents/*.json` is on mainnet (Ethereum, Base, Arbitrum), sent by the attacker, in the recorded block and time, with the recorded log count; every gap between chains matches the block times |
| `copies` | copies of the Balancer V2 Vault run by other teams: every real drain in `site/data/incidents/copies-2025-11-03.json` is on Sonic or Berachain, from the recorded wallet, at the recorded time, with the recorded number of `Swap` logs on one pool (20 or more); every contract in `site/data/copies-live.json` carries the `Swap` log in its code today; and for every copies live run, the watcher that lists addresses raised no `Alarm` for that drain |
| `curve` | the four Curve drains of 30 Jul 2023 in `site/data/incidents/curve-2023-07-30.json`: each is on Ethereum, from the recorded wallet, in the recorded block, at the recorded time and gap; and the pool's value per share, read from its own `AddLiquidity` logs in that transaction (invariant / LP supply), falls by the recorded amount, past the 10% line for the three pools whose log carries it |
| `mainnet` | the mainnet deployment in `site/data/mainnet-live.json`: every subscription of the watcher is active in Reactive mainnet's own list (`rnk_getFilters`), no other contract reads the Balancer Vault's swaps, its `Alarm` logs and prepaid balance match, and each vault on Base and Arbitrum is armed as recorded and holds the recorded Balancer pool tokens |

Run one part with `--only races` (or `deployments`, `incidents`, `copies`, `curve`, `mainnet`). To use your own node, set `RPC_ETHEREUM`,
`RPC_BASE`, `RPC_ARBITRUM`, `RPC_BASE_SEPOLIA`, `RPC_UNICHAIN_SEPOLIA`, `RPC_LASNA`, `RPC_SONIC`, `RPC_BERACHAIN`,
`RPC_AVALANCHE`, `RPC_BSC` or `RPC_HYPEREVM`.

The contract tests (`forge test`) check the rules themselves on the real attack logs kept in `test/fixtures/`,
including every Vault `Swap` log the two copies emitted on 3 Nov 2025 (`forge test --match-contract WatcherCopies`)
and every Curve `AddLiquidity` log of 30 Jul 2023 plus every multi-deposit transaction of four ordinary months
(`forge test --match-contract WatcherCurve`).
