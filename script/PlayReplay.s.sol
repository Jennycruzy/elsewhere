// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { Replayer } from "../src/testnet/Replayer.sol";

/// @notice Plays one real attack transaction again on this test network, byte for byte, in one transaction.
/// Env: PRIVATE_KEY, REPLAY (a test/fixtures/replay_*.json name without extension).
contract PlayReplay is Script {
    function run() external {
        string memory name = vm.envString("REPLAY");
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/", name, ".json"));
        string memory dep =
            vm.readFile(string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json"));
        Replayer replayer = Replayer(vm.parseJsonAddress(dep, ".replayer"));

        address[] memory origin = vm.parseJsonAddressArray(json, ".origin");
        uint256[] memory count = vm.parseJsonUintArray(json, ".topicCount");
        bytes32[][4] memory t;
        t[0] = vm.parseJsonBytes32Array(json, ".topic0");
        t[1] = vm.parseJsonBytes32Array(json, ".topic1");
        t[2] = vm.parseJsonBytes32Array(json, ".topic2");
        t[3] = vm.parseJsonBytes32Array(json, ".topic3");
        bytes[] memory data = vm.parseJsonBytesArray(json, ".data");
        Replayer.RawLog[] memory logs = new Replayer.RawLog[](origin.length);
        for (uint256 i; i < origin.length; ++i) {
            bytes32[] memory topics = new bytes32[](count[i]);
            for (uint256 j; j < count[i]; ++j) {
                topics[j] = t[j][i];
            }
            logs[i] = Replayer.RawLog(origin[i], topics, data[i]);
        }

        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        replayer.play(
            vm.parseJsonUint(json, ".originChainId"),
            vm.parseJsonBytes32(json, ".originTxHash"),
            vm.parseJsonUint(json, ".originTimestamp"),
            logs
        );
        vm.stopBroadcast();
        console2.log("replayed logs", logs.length);
    }
}
