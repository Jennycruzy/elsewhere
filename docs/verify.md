# Checking every number yourself

```bash
git clone https://github.com/Jennycruzy/elsewhere && cd elsewhere
python3 evidence/verify.py
```

Python 3 only: no keys, no wallet, no installs. It reads public RPCs and ends with `N checks passed, 0 failed`
(exit code 0), or prints each `FAIL` line and exits 1.

| Part | What it checks |
|---|---|
| `deployments` | every address in `deployments/*.json` has code on its network (Lasna, Base Sepolia, Unichain Sepolia) |
| `races` | for every live run in `site/data/races/*.json`: the drain tx succeeded in the recorded block at the recorded time; the watcher's `Alarm` on Reactive Lasna names that drain tx and its chain; each vault's `Exited` names it too, with the recorded number of pools pulled; every "seconds" figure equals exit block time minus drain block time |
| `incidents` | every real attack tx in `site/data/incidents/*.json` is on mainnet (Ethereum, Base, Arbitrum), sent by the attacker, in the recorded block and time, with the recorded log count; every gap between chains matches the block times |

Run one part with `--only races` (or `deployments`, `incidents`). To use your own node, set `RPC_ETHEREUM`,
`RPC_BASE`, `RPC_ARBITRUM`, `RPC_BASE_SEPOLIA`, `RPC_UNICHAIN_SEPOLIA` or `RPC_LASNA`.

The contract tests (`forge test`) check the rules themselves on the real attack logs kept in `test/fixtures/`.
