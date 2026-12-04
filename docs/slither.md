# Static analysis

CI runs [Slither](https://github.com/crytic/slither) 0.11.6 on every push over the four contracts in `src/`, and fails
on any high-impact finding:

```
slither . --filter-paths "lib/|test/|script/|src/testnet/" --exclude-dependencies --fail-high
```

High-impact findings: none. Every medium-impact finding was read; each is listed here with why it stands.

| Check | Where | Why it stands |
|---|---|---|
| `uninitialized-state` (suppressed inline) | `ElsewhereWatcher._vaults`, `ElsewhereGuard._family` | Mappings to arrays, written with `push` through a storage pointer in `addVault` and `guard`; the detector does not follow the pointer. |
| `incorrect-equality` | `ElsewhereVault` `deposit`, `exit`, `_liquidity` | `== 0` on liquidity, shares and token ids: exact zero is the case being tested (no position yet, no liquidity behind shares). No balance an outsider can move is compared for equality. |
| `reentrancy-no-eth` | `exit` and `pullAll` in both vaults; `ElsewhereVault.withdraw` | `exit` runs only from the Reactive callback proxy for the watcher (`onlyServiceProvider`, `onlyCallbackSender`); `pullAll` only from the vault itself. The calls are to the Uniswap v3 position manager and the Balancer V2 Vault, set at deploy. `withdraw`, `deposit` and `reenter` are `nonReentrant`. |
| `uninitialized-local` | `pulled` counters, `dropBps` | Counters that start at zero by design. |
| `unused-return` | `positions`, `getPoolTokens`, `getPool`, `decreaseLiquidity` | Tuple fields that are not needed. After `decreaseLiquidity` the amounts are read from `collect`, or from the balance change. |

The low and informational findings (event emission order, timestamps used for cooldowns, external calls in the exit
loops, which are bounded at 16 per family and isolated with `try`) follow the same pattern and are by design.

## Invariant tests

`test/invariant/` holds stateful fuzz tests. Each test drives a contract through random sequences of calls and checks it
after every call:

| Suite | Runs against | Holds after every call |
|---|---|---|
| `WatcherInvariant` | the watcher with a stand-in system contract, 128,000 calls a run | the rules fire exactly when a plain model of them says (three pools with mint, burn and two swaps; twenty Vault swaps on one pool), once per transaction; repeated deliveries change nothing; strangers cannot confirm; callbacks go only to the alarming family's unconfirmed vaults |
| `VaultInvariant` | real Uniswap v3 on a Base Sepolia fork, real callback proxy | shares add up; the vault's token balance equals what it owes, to the wei; a pool that is out holds no liquidity; exits never revert; at the end every holder withdraws and the vault is empty |
| `BalancerVaultInvariant` | the real Balancer V2 WETH/OLAS pool on a Base fork | shares add up; pool tokens held equal pool tokens booked; an exit leaves no pool tokens; at the end every holder withdraws and nothing is stranded |
| `GuardInvariant` | real Uniswap v3 on a Base Sepolia fork, positions sold, approvals revoked, unguarded | the guard never holds a token or a position; an exit empties every ready position into its holder's wallet and touches no other; no one but a ready holder gains a token; family lists stay consistent |

Planted faults are caught: a model that counts 21 swaps instead of 20, and a guard
that collects to itself instead of to the holder.

`VaultInvariant` found one real fault. Withdrawing a share worth less than one unit of either token reverted, because
the position manager refuses a `collect` of nothing. The vault now skips the collect in that case.
`test_withdraw_aShareWorthLessThanOneUnit_stillWorks` fails on the old code and passes on the new.

The mainnet vaults are `ElsewhereBalancerVault`, which has no `collect`. The `ElsewhereVault` contracts on Base Sepolia
and Unichain Sepolia were deployed from the source verified on Sourcify at that commit, before this change.

## Coverage

`forge coverage --ir-minimum --no-match-coverage "(test|script|lib|src/testnet)"`, over the whole suite:

| Contract | Lines | Statements | Branches | Functions |
|---|---|---|---|---|
| `ElsewhereWatcher` | 96.3% (207/215) | 97.0% (287/296) | 94.6% (70/74) | 90.6% (29/32) |
| `ElsewhereVault` | 85.9% (122/142) | 88.1% (163/185) | 66.7% (22/33) | 70.0% (14/20) |
| `ElsewhereBalancerVault` | 86.2% (94/109) | 85.6% (113/132) | 45.5% (10/22) | 62.5% (10/16) |
| `ElsewhereGuard` | 80.0% (72/90) | 82.7% (105/127) | 77.3% (17/22) | 56.3% (9/16) |
| Total | 89.0% (495/556) | 90.3% (668/740) | 78.8% (119/151) | 73.8% (62/84) |

What is not covered is mostly owner settings and read-only helpers. The live deployments exercise them, and
`evidence/verify.py` checks those deployments on chain. Under coverage instrumentation the copies replay
(`test_realCopies_fireOnEveryDrain_andNothingElse`) runs out of memory, so its lines count as uncovered here. It passes
in the normal `forge test` run.
