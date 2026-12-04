// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { ElsewhereGuard } from "../src/ElsewhereGuard.sol";

/// @notice Deploys the guard for positions people hold themselves on this network, trusting the watcher on Lasna,
/// and lists every watched pool of families 1-4 in its family. Reads deployments/<chainid>.json.
///   PRIVATE_KEY=... forge script script/DeployGuard.s.sol --rpc-url <net> --broadcast --slow
/// Optional: CALLBACK_FUNDING (wei, default 0.01 ether), GUARD_MIN_LIQUIDITY (default 1e15).
contract DeployGuard is Script {
    function run() external {
        string memory json = vm.readFile(
            string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json")
        );
        string[4] memory keys = [".pools", ".kyberReplayPools", ".balancerReplayPools", ".crosscurveReplayPools"];
        uint256 funding = vm.envOr("CALLBACK_FUNDING", uint256(0.01 ether));
        uint128 minLiq = uint128(vm.envOr("GUARD_MIN_LIQUIDITY", uint256(1e15)));

        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        ElsewhereGuard guard = new ElsewhereGuard(
            vm.parseJsonAddress(json, ".callbackProxy"),
            vm.parseJsonAddress(json, ".watcher"),
            vm.parseJsonAddress(json, ".npm"),
            0.001 ether
        );
        for (uint256 f; f < 4; ++f) {
            address[] memory pools = vm.parseJsonAddressArray(json, keys[f]);
            for (uint256 i; i < pools.length; ++i) {
                guard.listPool(pools[i], f + 1, minLiq);
            }
        }
        guard.fundCallbacks{ value: funding }();
        vm.stopBroadcast();
        console.log("guard", address(guard));
    }
}
