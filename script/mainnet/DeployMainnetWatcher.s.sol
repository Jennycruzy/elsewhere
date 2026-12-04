// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../../src/ElsewhereWatcher.sol";

/// @notice Step 1 of 3 on mainnet. Deploys the ElsewhereWatcher on Reactive mainnet and prepays its delivery fees.
/// Env: PRIVATE_KEY, WATCHER_FUNDING (REACT, in wei), DEPLOY_DIR (default deployments/mainnet).
contract DeployMainnetWatcher is Script {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;

    function run() external {
        require(block.chainid == 1597, "Reactive mainnet only");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        uint256 funding = vm.envUint("WATCHER_FUNDING");
        vm.startBroadcast(pk);
        ElsewhereWatcher watcher = new ElsewhereWatcher();
        (bool ok,) = SYSTEM.call{ value: funding }(abi.encodeWithSignature("depositTo(address)", address(watcher)));
        require(ok, "depositTo failed");
        vm.stopBroadcast();
        string memory dir = string.concat(vm.projectRoot(), "/", vm.envOr("DEPLOY_DIR", string("deployments/mainnet")));
        vm.createDir(dir, true);
        vm.serializeUint("w", "chainId", block.chainid);
        string memory out = vm.serializeAddress("w", "watcher", address(watcher));
        vm.writeJson(out, string.concat(dir, "/1597.json"));
        console2.log("watcher", address(watcher));
    }
}
