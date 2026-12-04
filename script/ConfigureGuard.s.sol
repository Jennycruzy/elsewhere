// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";

/// @notice Runs on Lasna once the guards are deployed: registers the guard on both test networks in families 1-4, so
/// every alarm calls it next to the vault. Idempotent. Reads deployments/<chainid>.json (".guard").
contract ConfigureGuard is Script {
    function run() external {
        string memory root = string.concat(vm.projectRoot(), "/deployments/");
        ElsewhereWatcher watcher = ElsewhereWatcher(
            payable(vm.parseJsonAddress(vm.readFile(string.concat(root, vm.toString(block.chainid), ".json")), ".watcher"))
        );
        uint256[2] memory chains = [uint256(84532), 1301];
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        for (uint256 c; c < 2; ++c) {
            address guard =
                vm.parseJsonAddress(vm.readFile(string.concat(root, vm.toString(chains[c]), ".json")), ".guard");
            for (uint256 fam = 1; fam <= 4; ++fam) {
                if (!watcher.isVault(fam, chains[c], guard)) watcher.addVault(fam, chains[c], guard);
            }
        }
        vm.stopBroadcast();
        console2.log("family 1 destinations", watcher.vaults(1).length);
    }
}
