// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { ElsewhereWatcher } from "../../src/ElsewhereWatcher.sol";

/// @notice Step 3 of 3 on mainnet, on Reactive mainnet. One family, the Balancer V2 rule: 20 Vault Swap events on one
/// poolId inside one transaction (the real attack made 85 to 121; ordinary days peak at 5). Watches the real Balancer
/// V2 Vault on Ethereum, Base and Arbitrum, and registers the Base and Arbitrum vaults. Idempotent.
/// Env: PRIVATE_KEY, DEPLOY_DIR (default deployments/mainnet).
contract ConfigureMainnetWatcher is Script {
    address constant BAL = 0xBA12222222228d8Ba445958a75a0704d566BF2C8;
    uint16 constant MIN_SWAPS = 20;
    uint32 constant COOLDOWN = 60;
    uint64 constant GAS = 1_000_000; // a one-pool exit measured 358k on Base and 525k on Arbitrum

    function run() external {
        require(block.chainid == 1597, "Reactive mainnet only");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        string memory dir = string.concat(vm.projectRoot(), "/", vm.envOr("DEPLOY_DIR", string("deployments/mainnet")));
        ElsewhereWatcher w =
            ElsewhereWatcher(payable(vm.parseJsonAddress(vm.readFile(string.concat(dir, "/1597.json")), ".watcher")));
        uint256[3] memory origins = [uint256(1), 8453, 42161];
        uint256[2] memory dests = [uint256(8453), 42161];

        vm.startBroadcast(pk);
        if (w.familyCount() == 0) w.addFamily(w.KIND_VAULT(), 0, 0, MIN_SWAPS, COOLDOWN, GAS);
        for (uint256 i; i < origins.length; ++i) {
            if (w.familyOfEmitter(keccak256(abi.encode(origins[i], BAL))) == 0) w.watch(1, origins[i], BAL);
        }
        for (uint256 i; i < dests.length; ++i) {
            address v = vm.parseJsonAddress(
                vm.readFile(string.concat(dir, "/", vm.toString(dests[i]), ".json")), ".vault"
            );
            if (!w.isVault(1, dests[i], v)) w.addVault(1, dests[i], v);
        }
        vm.stopBroadcast();
        console2.log("families", w.familyCount());
        console2.log("vaults in family 1", w.vaults(1).length);
    }
}
