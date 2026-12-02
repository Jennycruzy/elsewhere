// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";

/// @notice Runs on Lasna after both test networks are deployed: creates the live family (Kyber drain shape: three
/// pools, two swaps each, 20 s cooldown, 4,000,000 callback gas), watches every pool on both networks and registers
/// both vaults. Reads deployments/84532.json and deployments/1301.json. Env: PRIVATE_KEY.
contract ConfigureWatcher is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        string memory lasna =
            vm.readFile(string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json"));
        ElsewhereWatcher watcher = ElsewhereWatcher(payable(vm.parseJsonAddress(lasna, ".watcher")));
        uint256[2] memory chains = [uint256(84532), 1301];

        vm.startBroadcast(pk);
        uint256 fam = watcher.familyCount() == 0 ? watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, 20, 4_000_000) : 1;
        for (uint256 c; c < 2; ++c) {
            string memory j =
                vm.readFile(string.concat(vm.projectRoot(), "/deployments/", vm.toString(chains[c]), ".json"));
            require(vm.parseJsonUint(j, ".familyId") == fam, "family mismatch");
            address[] memory pools = vm.parseJsonAddressArray(j, ".pools");
            for (uint256 i; i < pools.length; ++i) {
                if (watcher.familyOfEmitter(keccak256(abi.encode(chains[c], pools[i]))) == 0) {
                    watcher.watch(fam, chains[c], pools[i]);
                }
            }
            address vault = vm.parseJsonAddress(j, ".vault");
            if (watcher.familyOfVault(keccak256(abi.encode(chains[c], vault))) == 0) {
                watcher.addVault(fam, chains[c], vault);
            }
        }
        vm.stopBroadcast();
        console2.log("family", fam);
    }
}
