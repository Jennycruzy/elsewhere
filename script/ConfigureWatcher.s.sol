// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";

/// @notice Runs on Lasna after both test networks are deployed. Creates the four families in the order the vaults
/// list them, watches every emitter on both networks and registers both vaults in every family:
///   1  live drain pattern: Kyber shape (3 pools, 2 swaps each) on the four family-1 pools
///   2  Kyber replay: the same rule on the stand-ins for the Kyber attack contracts
///   3  Balancer replay: 20 Vault swaps on one poolId, on the stand-in for the Balancer Vault
///   4  CrossCurve replay: tripwire on ExpressExecuted, on the stand-in for the CrossCurve receiver
/// Idempotent: anything already set up is skipped. Reads deployments/84532.json and deployments/1301.json.
contract ConfigureWatcher is Script {
    uint256 constant EXPRESS_EXECUTED = 0x6e18757e81c44a367109cbaa499add16f2ae7168aab9715c3cdc36b0f7ccce92;
    uint32 constant COOLDOWN = 20;
    uint64 constant GAS = 4_000_000;

    ElsewhereWatcher watcher;

    function _families() internal {
        uint256 have = watcher.familyCount();
        if (have < 1) watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, COOLDOWN, GAS);
        if (have < 2) watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, COOLDOWN, GAS);
        if (have < 3) watcher.addFamily(watcher.KIND_VAULT(), 0, 0, 20, COOLDOWN, GAS);
        if (have < 4) watcher.addTripwireFamily(EXPRESS_EXECUTED, 1, COOLDOWN, GAS);
    }

    function _watch(uint256 fam, uint256 chainId, address[] memory emitters) internal {
        for (uint256 i; i < emitters.length; ++i) {
            if (watcher.familyOfEmitter(keccak256(abi.encode(chainId, emitters[i]))) == 0) {
                watcher.watch(fam, chainId, emitters[i]);
            }
        }
    }

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        string memory root = string.concat(vm.projectRoot(), "/deployments/");
        watcher = ElsewhereWatcher(
            payable(vm.parseJsonAddress(
                    vm.readFile(string.concat(root, vm.toString(block.chainid), ".json")), ".watcher"
                ))
        );
        uint256[2] memory chains = [uint256(84532), 1301];

        vm.startBroadcast(pk);
        _families();
        for (uint256 c; c < 2; ++c) {
            string memory j = vm.readFile(string.concat(root, vm.toString(chains[c]), ".json"));
            _watch(1, chains[c], vm.parseJsonAddressArray(j, ".pools"));
            _watch(2, chains[c], vm.parseJsonAddressArray(j, ".kyberReplayEmitters"));
            _watch(3, chains[c], vm.parseJsonAddressArray(j, ".balancerReplayEmitters"));
            _watch(4, chains[c], vm.parseJsonAddressArray(j, ".crosscurveReplayEmitters"));
            address vault = vm.parseJsonAddress(j, ".vault");
            for (uint256 fam = 1; fam <= 4; ++fam) {
                if (!watcher.isVault(fam, chains[c], vault)) watcher.addVault(fam, chains[c], vault);
            }
        }
        vm.stopBroadcast();
        console2.log("families", watcher.familyCount());
    }
}
