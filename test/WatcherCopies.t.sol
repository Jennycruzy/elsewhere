// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";
import { MockSystem } from "./helpers/MockSystem.sol";

/// @notice Watching the code, not one address: `watchCode` covers Balancer V2 and every copy of its Vault on a chain.
/// The real-data tests replay every Vault `Swap` log that the copies on Sonic (Beets) and Berachain (BEX) emitted
/// from 07:40 to 12:40 UTC on 3 Nov 2025 (test/fixtures/copies_window.json, from evidence/copies.py).
contract WatcherCopiesTest is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 constant A = 84532;
    uint256 constant B = 1301;
    uint256 constant SONIC = 146;
    uint256 constant BERA = 80094;
    address constant BALANCER = 0xBA12222222228d8Ba445958a75a0704d566BF2C8;
    address constant COPY_1 = address(0xC0B1);
    address constant COPY_2 = address(0xC0B2);
    address constant VAULT_A = address(0xAAA1);
    address constant VAULT_B = address(0xBBB1);
    uint256 constant POOL = uint256(keccak256("pool"));

    ElsewhereWatcher watcher;
    MockSystem sys;
    uint256 fam;
    uint256 logSeq;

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
        fam = watcher.addFamily(watcher.KIND_VAULT(), 0, 0, 20, 60, 2_000_000);
        watcher.addVault(fam, A, VAULT_A);
        watcher.addVault(fam, B, VAULT_B);
    }

    function _swap(uint256 chainId, address emitter, uint256 poolId, uint256 txHash, uint256 logIndex)
        internal
        returns (uint256 alarms)
    {
        IReactive.LogRecord memory r;
        r.chainId = chainId;
        r.contractAddress = emitter;
        r.topic0 = watcher.VAULT_SWAP();
        r.topic1 = poolId;
        r.txHash = txHash;
        r.logIndex = logIndex;
        vm.recordLogs();
        vm.prank(SYSTEM);
        watcher.react(r);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 j; j < logs.length; ++j) {
            if (logs[j].topics[0] == ElsewhereWatcher.Alarm.selector) alarms++;
        }
    }

    function _swaps(uint256 chainId, address emitter, uint256 poolId, uint256 txHash, uint256 n)
        internal
        returns (uint256 alarms)
    {
        for (uint256 i; i < n; ++i) {
            alarms += _swap(chainId, emitter, poolId, txHash, ++logSeq);
        }
    }

    // ------------------------------------------------------------------ setup

    function test_watchCode_subscribesToEveryContractOnTheChain() public {
        uint256 before = sys.subCount();
        watcher.watchCode(fam, A);
        assertEq(sys.subCount(), before + 1);
        (uint256 chainId, address emitter, uint256 topic0) = sys.subs(before);
        assertEq(chainId, A);
        assertEq(emitter, address(0), "address 0 = every contract on the chain");
        assertEq(topic0, watcher.VAULT_SWAP());
        assertEq(watcher.codeFamilyOn(A), fam);
    }

    function test_watchCode_rejectsBadSetup() public {
        uint256 cl = watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, 60, 2_000_000);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.watchCode(cl, A);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.watchCode(fam, 0);
        vm.expectRevert(ElsewhereWatcher.UnknownFamily.selector);
        watcher.watchCode(99, A);
        watcher.watchCode(fam, A);
        vm.expectRevert(ElsewhereWatcher.AlreadyWatched.selector);
        watcher.watchCode(fam, A);
        vm.prank(address(0xBAD));
        vm.expectRevert(ElsewhereWatcher.Unauthorized.selector);
        watcher.watchCode(fam, B);
    }

    // ------------------------------------------------------------------ behaviour

    function test_unlistedCopy_drained_exitsEveryVault() public {
        watcher.watchCode(fam, A);
        uint256 cb = sys.callbackCount();
        assertEq(_swaps(A, COPY_1, POOL, 777, 19), 0);
        vm.expectEmit(true, true, true, true, address(watcher));
        emit ElsewhereWatcher.Alarm(1, fam, A, 777, COPY_1, 20);
        assertEq(_swaps(A, COPY_1, POOL, 777, 1), 1);
        assertEq(sys.callbackCount(), cb + 2, "both vaults, both chains");
    }

    function test_withoutWatchCode_anUnlistedCopyIsIgnored() public {
        watcher.watch(fam, A, BALANCER);
        assertEq(_swaps(A, COPY_1, POOL, 777, 40), 0);
    }

    function test_twoCopies_areCountedApart() public {
        watcher.watchCode(fam, A);
        assertEq(_swaps(A, COPY_1, POOL, 888, 10), 0);
        assertEq(_swaps(A, COPY_2, POOL, 888, 10), 0, "10 + 10 on the same poolId in two copies is not a drain");
    }

    function test_listedAndCode_logDeliveredTwice_countsOnce() public {
        watcher.watch(fam, A, BALANCER);
        watcher.watchCode(fam, A);
        uint256 alarms;
        for (uint256 i; i < 19; ++i) {
            ++logSeq;
            alarms += _swap(A, BALANCER, POOL, 999, logSeq); // via the address subscription
            alarms += _swap(A, BALANCER, POOL, 999, logSeq); // and again via the code subscription
        }
        assertEq(alarms, 0, "19 logs, each delivered twice");
        assertEq(_swaps(A, BALANCER, POOL, 999, 1), 1);
    }

    function test_codeWatchedOnOneChain_otherChainIgnored() public {
        watcher.watchCode(fam, A);
        assertEq(_swaps(B, COPY_1, POOL, 111, 40), 0);
    }

    // ------------------------------------------------------------------ real logs, 3 Nov 2025

    function _load() internal view returns (Fixture memory f) {
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/copies_window.json"));
        f.chainId = vm.parseJsonUintArray(json, ".chainId");
        f.emitter = vm.parseJsonAddressArray(json, ".emitter");
        f.topic0 = vm.parseJsonBytes32Array(json, ".topic0");
        f.topic1 = vm.parseJsonBytes32Array(json, ".topic1");
        f.txHash = vm.parseJsonBytes32Array(json, ".txHash");
        f.logIndex = vm.parseJsonUintArray(json, ".logIndex");
        f.txCount = vm.parseJsonUint(json, ".txCount");
    }

    /// @dev Delivers every log. An alarm is seen as new exit callbacks (one per vault), which keeps memory flat
    /// over thousands of `react()` calls where recording each call's logs would not.
    function _replay(Fixture memory f) internal returns (bytes32[] memory alarmed, uint256 n) {
        alarmed = new bytes32[](128);
        IReactive.LogRecord memory r;
        r.topic0 = watcher.VAULT_SWAP();
        uint256 callbacks = sys.callbackCount();
        for (uint256 i; i < f.topic0.length; ++i) {
            r.chainId = f.chainId[i];
            r.contractAddress = f.emitter[i];
            r.topic1 = uint256(f.topic1[i]);
            r.txHash = uint256(f.txHash[i]);
            r.logIndex = f.logIndex[i];
            vm.prank(SYSTEM);
            watcher.react(r);
            uint256 now_ = sys.callbackCount();
            if (now_ != callbacks) {
                callbacks = now_;
                if (n < alarmed.length) alarmed[n] = f.txHash[i];
                n++;
            }
        }
    }

    function _firingTxs() internal view returns (bytes32[] memory) {
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/copies_window.json"));
        return vm.parseJsonBytes32Array(json, ".fires");
    }

    /// @notice 3,489 real transactions on the two copies: the watcher fires on exactly the 25 drains, sent by five
    /// wallets (four of them not the Ethereum attacker), and on nothing else.
    function test_realCopies_fireOnEveryDrain_andNothingElse() public {
        Fixture memory f = _load();
        assertEq(f.txCount, 3489);
        watcher.watchCode(fam, SONIC);
        watcher.watchCode(fam, BERA);
        (bytes32[] memory alarmed, uint256 n) = _replay(f);
        bytes32[] memory expected = _firingTxs();
        assertEq(n, 25);
        assertEq(expected.length, 25);
        for (uint256 i; i < n; ++i) {
            bool found;
            for (uint256 j; j < expected.length; ++j) {
                if (alarmed[i] == expected[j]) found = true;
            }
            assertTrue(found, "alarm on a tx that is not a drain");
        }
    }

    /// @notice Control: at 9 swaps the same rule fires on ordinary Sonic trading (its busiest ordinary tx had 11),
    /// so the quiet result above comes from the threshold, not from a replay that never counts.
    function test_control_realCopies_fireOnOrdinaryTradingAtNine() public {
        Fixture memory f = _load();
        watcher.setParams(fam, 0, 0, 9, 60, 2_000_000);
        watcher.watchCode(fam, SONIC);
        watcher.watchCode(fam, BERA);
        (, uint256 n) = _replay(f);
        assertGt(n, 25);
    }
}
