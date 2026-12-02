// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";

/// @notice Deploys the ElsewhereWatcher on Reactive Lasna and prepays its fees. Env: PRIVATE_KEY, WATCHER_FUNDING.
contract DeployWatcher is Script {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        uint256 funding = vm.envOr("WATCHER_FUNDING", uint256(5 ether));
        vm.startBroadcast(pk);
        ElsewhereWatcher watcher = new ElsewhereWatcher();
        (bool ok,) = SYSTEM.call{ value: funding }(abi.encodeWithSignature("depositTo(address)", address(watcher)));
        require(ok, "depositTo failed");
        vm.stopBroadcast();
        string memory out = vm.serializeAddress("lasna", "watcher", address(watcher));
        vm.writeJson(out, string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json"));
        console2.log("watcher", address(watcher));
    }
}
