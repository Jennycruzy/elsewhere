// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { PublicDrain } from "../src/testnet/PublicDrain.sol";

/// @notice Deploys the public drain on this network, aimed at the first three watched pools of family 1, the same
/// pools the pattern runs use. Reads them from deployments/<chainid>.json.
///   PRIVATE_KEY=... forge script script/DeployPublicDrain.s.sol --rpc-url <net> --broadcast --slow
/// Optional: DRAIN_COOLDOWN (seconds, default 120).
contract DeployPublicDrain is Script {
    function run() external {
        string memory json = vm.readFile(
            string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json")
        );
        address[] memory all = vm.parseJsonAddressArray(json, ".pools");
        address[] memory pools = new address[](3);
        for (uint256 i; i < 3; ++i) {
            pools[i] = all[i];
        }
        address npm = vm.parseJsonAddress(json, ".npm");
        address tokenA = vm.parseJsonAddress(json, ".tokenA");
        address tokenB = vm.parseJsonAddress(json, ".tokenB");
        uint256 cooldown = vm.envOr("DRAIN_COOLDOWN", uint256(120));

        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        PublicDrain drain = new PublicDrain(npm, pools, tokenA, tokenB, cooldown);
        vm.stopBroadcast();
        console.log("publicDrain", address(drain));
    }
}
