// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";
import { MockSystem } from "./helpers/MockSystem.sol";

/// @notice Feeds the watcher the real mainnet logs of the KyberSwap Elastic, Balancer V2 and CrossCurve attacks, and the closest
/// normal traffic found on ordinary days, exactly as Reactive delivers them: one log per `react()` call.
/// Fixtures come from evidence/build_fixtures.py.
contract WatcherRealAttacksTest is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 constant BASE = 8453;
    uint256 constant ETH = 1;
    uint256 constant ARB = 42161;

    ElsewhereWatcher watcher;
    MockSystem sys;

    struct Fixture {
        uint256[] chainId;
        address[] emitter;
        bytes32[] topic0;
        bytes32[] topic1;
        bytes32[] txHash;
        uint256[] logIndex;
        uint256 txCount;
    }

    function setUp() public {
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM, address(impl).code);
        sys = MockSystem(payable(SYSTEM));
        watcher = new ElsewhereWatcher();
    }

    // ------------------------------------------------------------------ helpers

    function _load(string memory name) internal view returns (Fixture memory f) {
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/", name, ".json"));
        f.chainId = vm.parseJsonUintArray(json, ".chainId");
        f.emitter = vm.parseJsonAddressArray(json, ".emitter");
        f.topic0 = vm.parseJsonBytes32Array(json, ".topic0");
        f.topic1 = vm.parseJsonBytes32Array(json, ".topic1");
        f.txHash = vm.parseJsonBytes32Array(json, ".txHash");
        f.logIndex = vm.parseJsonUintArray(json, ".logIndex");
        f.txCount = vm.parseJsonUint(json, ".txCount");
    }

    function _log(Fixture memory f, uint256 i) internal pure returns (IReactive.LogRecord memory r) {
        r.chainId = f.chainId[i];
        r.contractAddress = f.emitter[i];
        r.topic0 = uint256(f.topic0[i]);
        r.topic1 = uint256(f.topic1[i]);
        r.txHash = uint256(f.txHash[i]);
        r.logIndex = f.logIndex[i];
    }

    function _watchAll(uint256 familyId, Fixture memory f) internal {
        for (uint256 i; i < f.emitter.length; ++i) {
            bytes32 k = keccak256(abi.encode(f.chainId[i], f.emitter[i]));
            if (watcher.familyOfEmitter(k) == 0) watcher.watch(familyId, f.chainId[i], f.emitter[i]);
        }
    }

    function _addVaults(uint256 familyId) internal {
        watcher.addVault(familyId, BASE, address(0xB1));
        watcher.addVault(familyId, ETH, address(0xE1));
        watcher.addVault(familyId, ARB, address(0xA1));
    }

    /// @dev Delivers every log in order; returns the index of each log that raised an alarm.
    function _deliver(Fixture memory f) internal returns (uint256[] memory alarmAt, uint256 alarms) {
        alarmAt = new uint256[](f.topic0.length);
        bytes32 alarmSig = ElsewhereWatcher.Alarm.selector;
        for (uint256 i; i < f.topic0.length; ++i) {
            vm.recordLogs();
            vm.prank(SYSTEM);
            watcher.react(_log(f, i));
            Vm.Log[] memory logs = vm.getRecordedLogs();
            for (uint256 j; j < logs.length; ++j) {
                if (logs[j].topics[0] == alarmSig) alarmAt[alarms++] = i;
            }
        }
    }

    function _clFamily() internal returns (uint256) {
        return watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, 60, 2_000_000);
    }

    function _vaultFamily() internal returns (uint256) {
        return watcher.addFamily(watcher.KIND_VAULT(), 0, 0, 20, 60, 2_000_000);
    }

    // ------------------------------------------------------------------ Kyber

    function test_kyber_firesOnTheFirstAttackTxOfEveryChain() public {
        Fixture memory f = _load("kyber_attack");
        uint256 fam = _clFamily();
        _watchAll(fam, f);
        _addVaults(fam);

        (uint256[] memory at, uint256 alarms) = _deliver(f);
        assertEq(alarms, 3, "one alarm per attack tx (Base, Ethereum, Arbitrum)");
        assertEq(f.chainId[at[0]], BASE);
        assertEq(f.chainId[at[1]], ETH);
        assertEq(f.chainId[at[2]], ARB);
        // The first alarm opens one incident and asks every vault to exit; later alarms inside the cooldown join it.
        assertEq(watcher.incidentCount(), 1);
        assertEq(sys.callbackCount(), 9, "3 alarms x 3 vaults while no vault has confirmed yet");
    }

    function test_kyber_alarmCountsAtLeastThreePoolsInTheTx() public {
        Fixture memory f = _load("kyber_attack");
        uint256 fam = _clFamily();
        _watchAll(fam, f);
        _deliver(f);
        for (uint256 i; i < f.topic0.length; ++i) {
            if (i > 0 && f.txHash[i] == f.txHash[i - 1]) continue;
            assertGe(watcher.poolsHit(f.chainId[i], uint256(f.txHash[i]), fam), 3);
        }
    }

    function test_kyber_normalDays_neverFire() public {
        Fixture memory f = _load("cl_normal");
        uint256 fam = _clFamily();
        _watchAll(fam, f);
        _addVaults(fam);
        (, uint256 alarms) = _deliver(f);
        assertEq(alarms, 0);
        assertEq(sys.callbackCount(), 0);
    }

    /// @notice The margin: on normal days the drain shape never appeared on more than one pool per tx, so even a
    /// threshold of two pools would have stayed silent. The live setting is three.
    function test_kyber_normalDays_neverReachTwoPools() public {
        Fixture memory f = _load("cl_normal");
        uint256 fam = watcher.addFamily(watcher.KIND_CL(), 2, 2, 0, 60, 2_000_000);
        _watchAll(fam, f);
        (, uint256 alarms) = _deliver(f);
        assertEq(alarms, 0);
    }

    /// @notice Control: the normal-day fixture really holds near-misses. At one pool it fires on every one of them.
    function test_control_kyberNormalDays_fireAtOnePool() public {
        Fixture memory f = _load("cl_normal");
        uint256 fam = watcher.addFamily(watcher.KIND_CL(), 1, 2, 0, 60, 2_000_000);
        _watchAll(fam, f);
        (, uint256 alarms) = _deliver(f);
        assertEq(alarms, f.txCount, "each normal tx had exactly the one-pool near-miss");
    }

    // ------------------------------------------------------------------ Balancer

    function test_balancer_firesOnTheFirstAttackTxOfEveryChain() public {
        Fixture memory f = _load("balancer_attack");
        uint256 fam = _vaultFamily();
        _watchAll(fam, f);
        _addVaults(fam);
        (uint256[] memory at, uint256 alarms) = _deliver(f);
        assertEq(alarms, 3);
        assertEq(f.chainId[at[0]], ETH);
        assertEq(f.chainId[at[1]], BASE);
        assertEq(f.chainId[at[2]], ARB);
        // It fires on the 20th swap of the first pool, long before the attack tx's last log.
        assertEq(at[0], 19);
    }

    function test_balancer_normalDays_neverFire() public {
        Fixture memory f = _load("balancer_normal");
        uint256 fam = _vaultFamily();
        _watchAll(fam, f);
        _addVaults(fam);
        (, uint256 alarms) = _deliver(f);
        assertEq(alarms, 0);
    }

    /// @notice Control: normal days peak at 3 to 5 swaps on one pool in one tx, so a threshold of 3 does fire.
    function test_control_balancerNormalDays_fireAtThreeSwaps() public {
        Fixture memory f = _load("balancer_normal");
        uint256 fam = watcher.addFamily(watcher.KIND_VAULT(), 0, 0, 3, 60, 2_000_000);
        _watchAll(fam, f);
        (, uint256 alarms) = _deliver(f);
        assertGt(alarms, 0);
        assertLe(alarms, f.txCount);
    }

    // ------------------------------------------------------------------ CrossCurve, 1 Feb 2026 (tripwire)

    bytes32 constant EXPRESS_EXECUTED = 0x6e18757e81c44a367109cbaa499add16f2ae7168aab9715c3cdc36b0f7ccce92;

    function _tripFamily() internal returns (uint256 fam) {
        fam = watcher.addTripwireFamily(uint256(EXPRESS_EXECUTED), 1, 3600, 4_000_000);
    }

    /// @notice The receiver's unauthenticated express entry point fired on Ethereum, then on Arbitrum 32 min later.
    function test_crosscurve_firesOnTheFirstExpressCallOfEveryChain() public {
        Fixture memory f = _load("crosscurve_attack");
        uint256 fam = _tripFamily();
        _watchAll(fam, f);
        _addVaults(fam);
        (uint256[] memory at, uint256 alarms) = _deliver(f);
        assertEq(alarms, 2, "one alarm per chain");
        assertEq(f.chainId[at[0]], ETH);
        assertEq(f.chainId[at[1]], ARB);
        assertEq(watcher.incidentCount(), 1, "both chains join one incident");
    }

    /// @notice Every log the receiver wrote on Ethereum before the attack: none is an express call.
    function test_crosscurve_normalTraffic_neverFires() public {
        Fixture memory f = _load("crosscurve_normal");
        uint256 fam = _tripFamily();
        _watchAll(fam, f);
        _addVaults(fam);
        (, uint256 alarms) = _deliver(f);
        assertEq(alarms, 0);
        assertEq(sys.callbackCount(), 0);
    }

    /// @notice Control: the same normal traffic does fire a tripwire set on the receiver's ordinary event.
    function test_control_crosscurveNormalTraffic_firesOnItsOrdinaryEvent() public {
        Fixture memory f = _load("crosscurve_normal");
        uint256 fam = watcher.addTripwireFamily(uint256(f.topic0[0]), 1, 3600, 4_000_000);
        _watchAll(fam, f);
        (, uint256 alarms) = _deliver(f);
        assertGt(alarms, 0);
    }

    function test_tripwire_rejectsBadParams() public {
        uint256 exited = watcher.VAULT_EXITED();
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addTripwireFamily(0, 1, 60, 4_000_000);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addTripwireFamily(exited, 1, 60, 4_000_000);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addTripwireFamily(uint256(EXPRESS_EXECUTED), 0, 60, 4_000_000);
        vm.prank(address(0xBAD));
        vm.expectRevert(ElsewhereWatcher.Unauthorized.selector);
        watcher.addTripwireFamily(uint256(EXPRESS_EXECUTED), 1, 60, 4_000_000);
    }

    function test_tripwire_subscribesToItsTopicOnly() public {
        uint256 fam = _tripFamily();
        uint256 before = sys.subCount();
        watcher.watch(fam, ETH, address(0xC0));
        assertEq(sys.subCount(), before + 1);
        (uint256 chainId, address emitter, uint256 topic0) = sys.subs(before);
        assertEq(chainId, ETH);
        assertEq(emitter, address(0xC0));
        assertEq(topic0, uint256(EXPRESS_EXECUTED));
    }

    // ------------------------------------------------------------------ delivery quirks

    /// @notice The network may deliver a log more than once; a repeated log must not count twice.
    function test_duplicateDeliveries_doNotInflateCounts() public {
        Fixture memory f = _load("cl_normal");
        uint256 fam = _clFamily();
        _watchAll(fam, f);
        _addVaults(fam);
        for (uint256 round; round < 3; ++round) {
            (, uint256 alarms) = _deliver(f);
            assertEq(alarms, 0);
        }
    }

    function test_onlySystemCanReact() public {
        Fixture memory f = _load("kyber_attack");
        vm.expectRevert();
        watcher.react(_log(f, 0));
    }
}
