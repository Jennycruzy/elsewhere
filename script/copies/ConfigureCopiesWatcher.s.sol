// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../../src/ElsewhereWatcher.sol";

/// @notice One family, the Balancer V2 rule (20 Vault Swap events on one poolId in one tx), watching the code on Base
/// Sepolia and Unichain Sepolia: every contract there that emits the Balancer V2 Vault `Swap` log, none listed by
/// address. Registers the two copies-set vaults. Idempotent. Env: PRIVATE_KEY.
contract ConfigureCopiesWatcher is Script {
    function run() external {
        require(block.chainid == 5318007, "Lasna only");
        string memory root = vm.projectRoot();
        ElsewhereWatcher w = ElsewhereWatcher(
            payable(vm.parseJsonAddress(vm.readFile(string.concat(root, "/deployments/copies/5318007.json")), ".watcher"))
        );
        uint256[2] memory chains = [uint256(84532), 1301];
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        if (w.familyCount() == 0) w.addFamily(w.KIND_VAULT(), 0, 0, 20, 60, 2_000_000);
        for (uint256 i; i < 2; ++i) {
            if (w.codeFamilyOn(chains[i]) == 0) w.watchCode(1, chains[i]);
            address v = vm.parseJsonAddress(
                vm.readFile(string.concat(root, "/deployments/copies/", vm.toString(chains[i]), ".json")), ".vault"
            );
            if (!w.isVault(1, chains[i], v)) w.addVault(1, chains[i], v);
        }
        vm.stopBroadcast();
        console2.log("vaults", w.vaults(1).length);
    }
}
