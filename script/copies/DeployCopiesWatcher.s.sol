// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../../src/ElsewhereWatcher.sol";

/// @notice The watcher that watches the Balancer V2 Vault code, not one address, on Reactive Lasna, with its fees
/// prepaid. A separate deployment from deployments/5318007.json: vaults trust exactly one watcher, so this one gets
/// its own vaults (DeployCopiesVault). Env: PRIVATE_KEY, WATCHER_FUNDING (wei, default 8 lREACT).
/// Writes deployments/copies/5318007.json.
contract DeployCopiesWatcher is Script {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;

    function run() external {
        require(block.chainid == 5318007, "Lasna only");
        uint256 funding = vm.envOr("WATCHER_FUNDING", uint256(8 ether));
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        ElsewhereWatcher watcher = new ElsewhereWatcher();
        (bool ok,) = SYSTEM.call{ value: funding }(abi.encodeWithSignature("depositTo(address)", address(watcher)));
        require(ok, "depositTo failed");
        vm.stopBroadcast();
        string memory out = vm.serializeAddress("copies-lasna", "watcher", address(watcher));
        vm.writeJson(out, string.concat(vm.projectRoot(), "/deployments/copies/5318007.json"));
        console2.log("watcher", address(watcher));
    }
}
