// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { Replayer } from "../src/testnet/Replayer.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";
import { MockSystem } from "./helpers/MockSystem.sol";

/// @notice The Replayer re-emits a real attack transaction byte for byte, one stand-in emitter per original contract,
/// inside one transaction, and the watcher reacts to the replay exactly as to the original.
contract ReplayTest is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 constant TESTNET = 84532;

    Replayer replayer;
    ElsewhereWatcher watcher;

    struct Replay {
        uint256 originChainId;
        bytes32 originTxHash;
        uint256 originTimestamp;
        address[] origin;
        uint256[] topicCount;
        bytes32[] t0;
        bytes32[] t1;
        bytes32[] t2;
        bytes32[] t3;
        bytes[] data;
    }

    function setUp() public {
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM, address(impl).code);
        replayer = new Replayer();
        watcher = new ElsewhereWatcher();
    }

    function _load(string memory name) internal view returns (Replay memory r) {
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/", name, ".json"));
        r.originChainId = vm.parseJsonUint(json, ".originChainId");
        r.originTxHash = vm.parseJsonBytes32(json, ".originTxHash");
        r.originTimestamp = vm.parseJsonUint(json, ".originTimestamp");
        r.origin = vm.parseJsonAddressArray(json, ".origin");
        r.topicCount = vm.parseJsonUintArray(json, ".topicCount");
        r.t0 = vm.parseJsonBytes32Array(json, ".topic0");
        r.t1 = vm.parseJsonBytes32Array(json, ".topic1");
        r.t2 = vm.parseJsonBytes32Array(json, ".topic2");
        r.t3 = vm.parseJsonBytes32Array(json, ".topic3");
        r.data = vm.parseJsonBytesArray(json, ".data");
    }

    function _raw(Replay memory r) internal pure returns (Replayer.RawLog[] memory logs) {
        logs = new Replayer.RawLog[](r.origin.length);
        for (uint256 i; i < logs.length; ++i) {
            bytes32[] memory topics = new bytes32[](r.topicCount[i]);
            bytes32[4] memory all = [r.t0[i], r.t1[i], r.t2[i], r.t3[i]];
            for (uint256 j; j < topics.length; ++j) {
                topics[j] = all[j];
            }
            logs[i] = Replayer.RawLog(r.origin[i], topics, r.data[i]);
        }
    }

    function _play(Replay memory r) internal returns (Vm.Log[] memory out) {
        replayer.prepare(r.originChainId, r.origin);
        vm.recordLogs();
        replayer.play(r.originChainId, r.originTxHash, r.originTimestamp, _raw(r));
        out = vm.getRecordedLogs();
    }

    function _assertByteIdentical(Replay memory r, Vm.Log[] memory out) internal view {
        // out[0] is the ReplaySource marker; the replayed logs follow in the original order.
        assertEq(out.length, r.origin.length + 1);
        assertEq(out[0].emitter, address(replayer));
        for (uint256 i; i < r.origin.length; ++i) {
            Vm.Log memory l = out[i + 1];
            assertEq(l.emitter, replayer.emitterFor(r.originChainId, r.origin[i]), "stand-in for the original");
            assertEq(l.topics.length, r.topicCount[i]);
            bytes32[4] memory all = [r.t0[i], r.t1[i], r.t2[i], r.t3[i]];
            for (uint256 j; j < l.topics.length; ++j) {
                assertEq(l.topics[j], all[j]);
            }
            assertEq(l.data, r.data[i]);
        }
    }

    /// @dev Delivers the replayed logs to the watcher as Reactive would, from the test network.
    function _deliver(Vm.Log[] memory out) internal returns (uint256 alarmsAtLog) {
        uint256 txHash = uint256(keccak256(abi.encode(out.length, block.timestamp)));
        for (uint256 i = 1; i < out.length; ++i) {
            IReactive.LogRecord memory rec;
            rec.chainId = TESTNET;
            rec.contractAddress = out[i].emitter;
            rec.topic0 = uint256(out[i].topics[0]);
            if (out[i].topics.length > 1) rec.topic1 = uint256(out[i].topics[1]);
            rec.txHash = txHash;
            rec.logIndex = i;
            uint256 before = watcher.incidentCount();
            vm.prank(SYSTEM);
            watcher.react(rec);
            if (watcher.incidentCount() > before) return i;
        }
    }

    function test_kyberBase_replaysByteForByte_andAlarms() public {
        Replay memory r = _load("replay_kyber_base");
        Vm.Log[] memory out = _play(r);
        _assertByteIdentical(r, out);

        uint256 fam = watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, 60, 4_000_000);
        for (uint256 i; i < replayer.emitterCount(); ++i) {
            watcher.watch(fam, TESTNET, replayer.emitters(i));
        }
        watcher.addVault(fam, 1301, address(0xB0B));
        assertGt(_deliver(out), 0, "the watcher alarms on the replayed Kyber attack");
    }

    function test_kyberEthAndArb_replayByteForByte() public {
        _assertByteIdentical(_load("replay_kyber_eth"), _play(_load("replay_kyber_eth")));
        _assertByteIdentical(_load("replay_kyber_arb"), _play(_load("replay_kyber_arb")));
    }

    function test_balancerEth_replaysByteForByte_andAlarmsAtTheTwentiethSwap() public {
        Replay memory r = _load("replay_balancer_eth");
        Vm.Log[] memory out = _play(r);
        _assertByteIdentical(r, out);

        uint256 fam = watcher.addFamily(watcher.KIND_VAULT(), 0, 0, 20, 60, 4_000_000);
        watcher.watch(fam, TESTNET, replayer.emitters(0));
        watcher.addVault(fam, 1301, address(0xB0B));
        assertEq(_deliver(out), 20);
    }

    function test_onlyOwnerReplays() public {
        Replay memory r = _load("replay_kyber_base");
        vm.startPrank(address(0xBAD));
        vm.expectRevert(Replayer.Unauthorized.selector);
        replayer.prepare(r.originChainId, r.origin);
        vm.expectRevert(Replayer.Unauthorized.selector);
        replayer.play(r.originChainId, r.originTxHash, r.originTimestamp, _raw(r));
        vm.stopPrank();
    }

    function test_unknownOriginReverts() public {
        Replay memory r = _load("replay_kyber_base");
        vm.expectRevert(abi.encodeWithSelector(Replayer.UnknownOrigin.selector, r.origin[0]));
        replayer.play(r.originChainId, r.originTxHash, r.originTimestamp, _raw(r));
    }
}
