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
| `in_reach` | every drain in `site/data/in-reach.json` (166 transactions after the first alarm, four incidents, eight networks): each tx succeeded in the recorded block at the recorded time, and the victims' balances just before and just after that block, read again, give the recorded amount of every token taken; the total is the sum of the rows |
| `twin` | the two-depositor replay in `site/data/twin/base.json`: every one of the 13 drain transactions that `test/TwinBaseFork.t.sol` re-executes succeeded on Base, in chain order, in blocks 37,683,374 to 37,683,377, the first three sent by the attacker; the fork is at the end of the block before the first of them; the Base drain came the recorded 88 s after the Ethereum alarm block; each of the three pools held what it held before and ended with exactly the balances the test asserts, under 0.01% of what it had; and each side's total is the sum of its pools |
| `mainnet` | the mainnet deployment in `site/data/mainnet-live.json`: every subscription of the watcher is active in Reactive mainnet's own list (`rnk_getFilters`), no other contract reads the Balancer Vault's swaps, its `Alarm` logs and prepaid balance match, and each vault on Base and Arbitrum is armed as recorded and holds the recorded Balancer pool tokens |

Run one part with `--only races` (or `deployments`, `controls`, `incidents`, `copies`, `curve`, `mainnet`, `in_reach`, `twin`). To use your own node, set `RPC_ETHEREUM`,
`RPC_BASE`, `RPC_ARBITRUM`, `RPC_BASE_SEPOLIA`, `RPC_UNICHAIN_SEPOLIA`, `RPC_LASNA`, `RPC_SONIC`, `RPC_BERACHAIN`,
`RPC_AVALANCHE`, `RPC_BSC` or `RPC_HYPEREVM`.

The contract tests (`forge test`) check the rules themselves on the real attack logs kept in `test/fixtures/`,
including every Vault `Swap` log the two copies emitted on 3 Nov 2025 (`forge test --match-contract WatcherCopies`)
and every Curve `AddLiquidity` log of 30 Jul 2023 plus every multi-deposit transaction of four ordinary months
(`forge test --match-contract WatcherCurve`).

The two-depositor replay is a fork test against Base mainnet as it was at 07:48:15 UTC on 3 Nov 2025
(`forge test --match-contract TwinBaseForkTest -vv`; it needs an archive RPC, `base_archive` in `foundry.toml`).
`test_replay_matchesTheChain` re-executes the 13 drain transactions by hash with nothing added and checks that the
three pools end where Base recorded them. `test_twin_realBaseDrain` adds the two depositors, sends the vault's exit
through Base's real Reactive callback proxy, re-executes the same 13 transactions, and writes what each depositor
took out to `site/data/twin/base-raw.json`. `python3 evidence/twin.py --no-run` prices that at DefiLlama's rate for
the drain's second.
