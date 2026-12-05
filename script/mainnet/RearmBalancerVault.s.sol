// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereBalancerVault } from "../../src/ElsewhereBalancerVault.sol";
import { IBalancerVault } from "../../src/interfaces/IBalancerV2.sol";

/// @notice After an exit, a vault's pool stays out for good. This moves the depositor's position into a fresh vault:
/// withdraws the exited tokens from OLD_VAULT, joins them back into the same Balancer pool, deploys a new
/// ElsewhereBalancerVault for the same watcher, lists the pool, prepays callbacks and deposits the pool tokens.
/// The new vault still has to be added to the watcher on Reactive (`addVault(1, chainId, vault)`).
/// Env: PRIVATE_KEY, OLD_VAULT, CALLBACK_FUNDING (wei), OUT (path under deployments/mainnet, e.g. rearm/8453.json).
contract RearmBalancerVault is Script {
    IBalancerVault constant BAL = IBalancerVault(0xBA12222222228d8Ba445958a75a0704d566BF2C8);
    uint256 constant FAMILY = 1;
    uint8 constant WEIGHTED_EXIT = 1;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk);
        ElsewhereBalancerVault old = ElsewhereBalancerVault(payable(vm.envAddress("OLD_VAULT")));
        bytes32 poolId = old.poolList(0);
        string memory dir = string.concat(vm.projectRoot(), "/deployments/mainnet");
        address watcher = vm.parseJsonAddress(vm.readFile(string.concat(dir, "/1597.json")), ".watcher");
        address proxy = vm.parseJsonAddress(
            vm.readFile(string.concat(dir, "/", vm.toString(block.chainid), ".json")), ".callbackProxy"
        );
        (address[] memory tokens,,) = BAL.getPoolTokens(poolId);
        (address pool,) = BAL.getPool(poolId);

        vm.startBroadcast(pk);
        uint256[] memory before = new uint256[](tokens.length);
        for (uint256 i; i < tokens.length; ++i) before[i] = IERC20(tokens[i]).balanceOf(me);
        old.withdraw(poolId, old.shares(poolId, me));
        uint256[] memory amounts = new uint256[](tokens.length);
        for (uint256 i; i < tokens.length; ++i) {
            amounts[i] = IERC20(tokens[i]).balanceOf(me) - before[i];
            IERC20(tokens[i]).approve(address(BAL), amounts[i]);
        }
        uint256 bptBefore = IERC20(pool).balanceOf(me);
        BAL.joinPool(
            poolId,
            me,
            me,
            IBalancerVault.JoinPoolRequest({
                assets: tokens,
                maxAmountsIn: amounts,
                userData: abi.encode(uint256(1), amounts, uint256(0)), // EXACT_TOKENS_IN_FOR_BPT_OUT
                fromInternalBalance: false
            })
        );
        uint256 bpt = IERC20(pool).balanceOf(me) - bptBefore;
        bpt -= bpt / 100; // the join lands at a slightly different price than simulated

        ElsewhereBalancerVault vault = new ElsewhereBalancerVault(proxy, watcher, address(BAL), 0);
        vault.listPool(poolId, FAMILY, WEIGHTED_EXIT);
        vault.fundCallbacks{ value: vm.envUint("CALLBACK_FUNDING") }();
        IERC20(pool).approve(address(vault), bpt);
        vault.deposit(poolId, bpt);
        vm.stopBroadcast();

        string memory k = "rearm";
        vm.serializeUint(k, "chainId", block.chainid);
        vm.serializeAddress(k, "watcher", watcher);
        vm.serializeAddress(k, "callbackProxy", proxy);
        vm.serializeAddress(k, "balancerVault", address(BAL));
        vm.serializeBytes32(k, "poolId", poolId);
        vm.serializeAddress(k, "bpt", pool);
        vm.serializeAddress(k, "previousVault", address(old));
        vm.serializeUint(k, "seedBpt", bpt);
        string memory out = vm.serializeAddress(k, "vault", address(vault));
        vm.writeJson(out, string.concat(dir, "/", vm.envString("OUT")));
        console2.log("vault", address(vault));
        console2.log("bpt", bpt);
    }
}
