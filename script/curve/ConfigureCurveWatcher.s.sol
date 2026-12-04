// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../../src/ElsewhereWatcher.sol";

/// @notice One family, the Curve rule (value per share falls more than 10% between two deposits into one pool in one
/// tx, on a pool holding at least 100 LP), watching the code on Base Sepolia and Unichain Sepolia: every contract
/// there that emits a Curve `AddLiquidity` log, none listed by address. Registers the two Curve-set vaults.
/// Idempotent. Env: PRIVATE_KEY.
contract ConfigureCurveWatcher is Script {
    function run() external {
        require(block.chainid == 5318007, "Lasna only");
        string memory root = vm.projectRoot();
        ElsewhereWatcher w = ElsewhereWatcher(
            payable(vm.parseJsonAddress(vm.readFile(string.concat(root, "/deployments/curve/5318007.json")), ".watcher"))
        );
        uint256[2] memory chains = [uint256(84532), 1301];
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        if (w.familyCount() == 0) w.addCurveFamily(1000, 100 ether, 60, 2_000_000);
        for (uint256 i; i < 2; ++i) {
            if (w.curveFamilyOn(chains[i]) == 0) w.watchCurveCode(1, chains[i]);
            address v = vm.parseJsonAddress(
                vm.readFile(string.concat(root, "/deployments/curve/", vm.toString(chains[i]), ".json")), ".vault"
            );
            if (!w.isVault(1, chains[i], v)) w.addVault(1, chains[i], v);
        }
        vm.stopBroadcast();
        console2.log("vaults", w.vaults(1).length);
    }
}
