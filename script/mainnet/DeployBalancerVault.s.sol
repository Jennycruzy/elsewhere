// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereBalancerVault } from "../../src/ElsewhereBalancerVault.sol";
import { IBalancerVault } from "../../src/interfaces/IBalancerV2.sol";

interface IWETH {
    function deposit() external payable;
}

/// @notice Step 2 of 3 on mainnet, once on Base and once on Arbitrum. Deploys an ElsewhereBalancerVault for the
/// watcher in DEPLOY_DIR/1597.json, lists the chain's real Balancer pool as family 1, prepays callback fees, and
/// seeds a real position: SEED_WETH of ETH wrapped, joined into the pool, and the pool tokens deposited.
/// Env: PRIVATE_KEY, CALLBACK_FUNDING, SEED_WETH (wei), DEPLOY_DIR (default deployments/mainnet).
contract DeployBalancerVault is Script {
    IBalancerVault constant BAL = IBalancerVault(0xBA12222222228d8Ba445958a75a0704d566BF2C8);
    uint256 constant FAMILY = 1;
    uint8 constant WEIGHTED_EXIT = 1; // EXACT_BPT_IN_FOR_TOKENS_OUT

    struct Target {
        string name;
        address proxy;
        address weth;
        bytes32 poolId;
    }

    function target() internal view returns (Target memory) {
        if (block.chainid == 8453) {
            return Target(
                "base",
                0xCc780DdE33f56f55dE778D42c930959374a4a068,
                0x4200000000000000000000000000000000000006,
                0x2da6e67c45af2aaa539294d9fa27ea50ce4e2c5f0002000000000000000001a3 // WETH/OLAS 50/50
            );
        }
        if (block.chainid == 42161) {
            return Target(
                "arbitrum",
                0xaee8d2deBaB5bE353bfec167C58a549923892e11,
                0x82aF49447D8a07e3bd95BD0d56f35241523fBab1,
                0x64541216bafffeec8ea535bb71fbc927831d0595000100000000000000000002 // WBTC/WETH/USDC
            );
        }
        revert("Base or Arbitrum mainnet only");
    }

    function run() external {
        Target memory c = target();
        uint256 pk = vm.envUint("PRIVATE_KEY");
        uint256 seed = vm.envUint("SEED_WETH");
        uint256 funding = vm.envUint("CALLBACK_FUNDING");
        string memory dir = string.concat(vm.projectRoot(), "/", vm.envOr("DEPLOY_DIR", string("deployments/mainnet")));
        address watcher = vm.parseJsonAddress(vm.readFile(string.concat(dir, "/1597.json")), ".watcher");

        vm.startBroadcast(pk);
        ElsewhereBalancerVault vault = new ElsewhereBalancerVault(c.proxy, watcher, address(BAL), 0);
        vault.listPool(c.poolId, FAMILY, WEIGHTED_EXIT);
        if (funding > 0) vault.fundCallbacks{ value: funding }();
        uint256 bpt = _seed(c, vault, seed);
        vm.stopBroadcast();

        (address pool,) = BAL.getPool(c.poolId);
        vm.serializeUint(c.name, "chainId", block.chainid);
        vm.serializeAddress(c.name, "watcher", watcher);
        vm.serializeAddress(c.name, "callbackProxy", c.proxy);
        vm.serializeAddress(c.name, "balancerVault", address(BAL));
        vm.serializeBytes32(c.name, "poolId", c.poolId);
        vm.serializeAddress(c.name, "bpt", pool);
        vm.serializeUint(c.name, "seedBpt", bpt);
        string memory out = vm.serializeAddress(c.name, "vault", address(vault));
        vm.writeJson(out, string.concat(dir, "/", vm.toString(block.chainid), ".json"));
        console2.log("vault", address(vault));
        console2.log("seed bpt", bpt);
    }

    function _seed(Target memory c, ElsewhereBalancerVault vault, uint256 seed) internal returns (uint256 bpt) {
        if (seed == 0) return 0;
        address me = vm.addr(vm.envUint("PRIVATE_KEY"));
        IWETH(c.weth).deposit{ value: seed }();
        (address[] memory tokens,,) = BAL.getPoolTokens(c.poolId);
        uint256[] memory amounts = new uint256[](tokens.length);
        for (uint256 i; i < tokens.length; ++i) {
            if (tokens[i] == c.weth) amounts[i] = seed;
        }
        IERC20(c.weth).approve(address(BAL), seed);
        (address pool,) = BAL.getPool(c.poolId);
        uint256 before = IERC20(pool).balanceOf(me);
        BAL.joinPool(
            c.poolId,
            me,
            me,
            IBalancerVault.JoinPoolRequest({
                assets: tokens,
                maxAmountsIn: amounts,
                userData: abi.encode(uint256(1), amounts, uint256(0)), // EXACT_TOKENS_IN_FOR_BPT_OUT
                fromInternalBalance: false
            })
        );
        bpt = IERC20(pool).balanceOf(me) - before;
        // The amount is fixed when the script is simulated; by the time the join lands the pool has moved and pays a
        // little less (on Base, 0.03% less). Deposit 99% of it so the deposit never asks for more than was paid.
        bpt -= bpt / 100;
        IERC20(pool).approve(address(vault), bpt);
        vault.deposit(c.poolId, bpt);
    }
}
