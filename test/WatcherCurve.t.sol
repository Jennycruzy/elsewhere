// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";
import { MockSystem } from "./helpers/MockSystem.sol";

/// @notice The Curve family: a pool's value per share (invariant / LP supply, read from its own `AddLiquidity` log)
/// falling between two deposits in one transaction. The real-data tests replay every `AddLiquidity` log of 2-, 3- and
/// 4-coin pools on Ethereum on 30 Jul 2023, when four Curve pools run by four teams were drained, and every
/// transaction with two or more deposits into one pool over four ordinary months of 2026
/// (test/fixtures/curve_window.json, from evidence/curve.py).
contract WatcherCurveTest is Test {
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 constant ETH = 1;
    uint256 constant A = 84532;
    uint256 constant B = 1301;
    address constant POOL = address(0xC0B5);
    address constant POOL_2 = address(0xC0B6);
    address constant VAULT_A = address(0xAAA1);
    address constant VAULT_B = address(0xBBB1);
    uint256 constant MIN_SUPPLY = 100e18;

    ElsewhereWatcher watcher;
    MockSystem sys;
    uint256 fam;
    uint256 logSeq;

    struct Fixture {
        address[] emitter;
        bytes32[] topic0;
        bytes32[] txHash;
        uint256[] logIndex;
        bytes[] data;
    }

    function setUp() public {
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM, address(impl).code);
        sys = MockSystem(payable(SYSTEM));
        watcher = new ElsewhereWatcher();
        fam = watcher.addCurveFamily(1000, MIN_SUPPLY, 60, 2_000_000);
        watcher.addVault(fam, A, VAULT_A);
        watcher.addVault(fam, B, VAULT_B);
    }

    /// @dev A 2-coin AddLiquidity log's data: amounts[2], fees[2], invariant, supply.
    function _data(uint256 invariant, uint256 supply) internal pure returns (bytes memory) {
        return abi.encode(uint256(1e18), uint256(1e18), uint256(0), uint256(0), invariant, supply);
    }

    function _add(address pool, uint256 txHash, uint256 logIndex, uint256 invariant, uint256 supply)
        internal
        returns (uint256 alarms)
    {
        IReactive.LogRecord memory r;
        r.chainId = ETH;
        r.contractAddress = pool;
        r.topic0 = watcher.CURVE_ADD_2();
        r.txHash = txHash;
        r.logIndex = logIndex;
        r.data = _data(invariant, supply);
        vm.recordLogs();
        vm.prank(SYSTEM);
        watcher.react(r);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 j; j < logs.length; ++j) {
            if (logs[j].topics[0] == ElsewhereWatcher.Alarm.selector) alarms++;
        }
    }

    // ------------------------------------------------------------------ setup

    function test_watchCurveCode_subscribesToEveryContract_forTwoThreeAndFourCoinPools() public {
        uint256 before = sys.subCount();
        watcher.watchCurveCode(fam, ETH);
        assertEq(sys.subCount(), before + 3);
        uint256[3] memory topics = [watcher.CURVE_ADD_2(), watcher.CURVE_ADD_3(), watcher.CURVE_ADD_4()];
        for (uint256 i; i < 3; ++i) {
            (uint256 chainId, address emitter, uint256 topic0) = sys.subs(before + i);
            assertEq(chainId, ETH);
            assertEq(emitter, address(0), "address 0 = every contract on the chain");
            assertEq(topic0, topics[i]);
        }
        assertEq(watcher.curveFamilyOn(ETH), fam);
    }

    function test_curveFamily_rejectsBadSetup() public {
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addCurveFamily(0, MIN_SUPPLY, 60, 2_000_000);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addCurveFamily(10_000, MIN_SUPPLY, 60, 2_000_000);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.addCurveFamily(1000, 0, 60, 2_000_000);
        uint256 vaultFam = watcher.addFamily(watcher.KIND_VAULT(), 0, 0, 20, 60, 2_000_000);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.watchCurveCode(vaultFam, ETH);
        vm.expectRevert(ElsewhereWatcher.InvalidParams.selector);
        watcher.watchCurveCode(fam, 0);
        watcher.watchCurveCode(fam, ETH);
        vm.expectRevert(ElsewhereWatcher.AlreadyWatched.selector);
        watcher.watchCurveCode(fam, ETH);
        vm.prank(address(0xBAD));
        vm.expectRevert(ElsewhereWatcher.Unauthorized.selector);
        watcher.watchCurveCode(fam, A);
    }

    function test_valuePerShare_readsInvariantOverSupply() public view {
        (uint256 vp, uint256 supply) = watcher.curveValuePerShare(_data(150e18, 100e18), 2);
        assertEq(vp, 1.5e18);
        assertEq(supply, 100e18);
        (vp,) = watcher.curveValuePerShare(hex"00", 2);
        assertEq(vp, 0, "short data is ignored");
    }

    // ------------------------------------------------------------------ behaviour

    function test_dropBetweenTwoDeposits_exitsEveryVault() public {
        watcher.watchCurveCode(fam, ETH);
        uint256 cb = sys.callbackCount();
        assertEq(_add(POOL, 7, 1, 1000e18, 1000e18), 0);
        vm.expectEmit(true, true, true, true, address(watcher));
        emit ElsewhereWatcher.Alarm(1, fam, ETH, 7, POOL, 4000); // 1.0 -> 0.6: a 40% drop
        assertEq(_add(POOL, 7, 3, 1200e18, 2000e18), 1);
        assertEq(sys.callbackCount(), cb + 2, "both vaults, both chains");
    }

    function test_dropAtTheLine_isOrdinary() public {
        watcher.watchCurveCode(fam, ETH);
        assertEq(_add(POOL, 8, 1, 1000e18, 1000e18), 0);
        assertEq(_add(POOL, 8, 2, 900e18, 1000e18), 0, "exactly 10% is not more than 10%");
    }

    function test_ordinaryDeposits_valuePerShareRises_noAlarm() public {
        watcher.watchCurveCode(fam, ETH);
        assertEq(_add(POOL, 9, 1, 1000e18, 990e18), 0);
        assertEq(_add(POOL, 9, 2, 2001e18, 1980e18), 0);
        assertEq(_add(POOL, 9, 3, 3003e18, 2970e18), 0);
    }

    function test_logsArriveOutOfOrder_dropStillJudgedByLogIndex() public {
        watcher.watchCurveCode(fam, ETH);
        assertEq(_add(POOL, 10, 5, 1200e18, 2000e18), 0, "the later, cheaper deposit arrives first");
        assertEq(_add(POOL, 10, 2, 1000e18, 1000e18), 1);
    }

    function test_riseThenFallOrder_isNotADrop() public {
        watcher.watchCurveCode(fam, ETH);
        // an earlier deposit worth less per share than a later one is a rise, whatever the arrival order
        assertEq(_add(POOL, 11, 9, 1000e18, 1000e18), 0);
        assertEq(_add(POOL, 11, 2, 1200e18, 2000e18), 0);
    }

    function test_nearEmptyPool_isIgnored() public {
        watcher.watchCurveCode(fam, ETH);
        // the cbETH/ETH pool of Nov 2026: 0.37 LP, its ratio swings on rounding dust
        assertEq(_add(POOL, 12, 1, 0.4235e18, 0.3741e18), 0);
        assertEq(_add(POOL, 12, 2, 0.003667e18, 0.3751e18), 0);
    }

    function test_twoPools_areJudgedApart() public {
        watcher.watchCurveCode(fam, ETH);
        assertEq(_add(POOL, 13, 1, 1000e18, 1000e18), 0);
        assertEq(_add(POOL_2, 13, 2, 500e18, 1000e18), 0, "a cheaper pool is not a drop in another pool");
    }

    function test_doubleDelivery_countsOnce() public {
        watcher.watchCurveCode(fam, ETH);
        assertEq(_add(POOL, 14, 1, 1000e18, 1000e18), 0);
        assertEq(_add(POOL, 14, 1, 1000e18, 1000e18), 0);
        assertEq(_add(POOL, 14, 2, 500e18, 1000e18), 1);
        assertEq(_add(POOL, 14, 2, 500e18, 1000e18), 0, "same log again");
    }

    function test_listedPool_withoutCodeWatch() public {
        watcher.watch(fam, ETH, POOL);
        assertEq(_add(POOL, 15, 1, 1000e18, 1000e18), 0);
        assertEq(_add(POOL, 15, 2, 500e18, 1000e18), 1);
        assertEq(_add(POOL_2, 16, 1, 1000e18, 1000e18), 0);
        assertEq(_add(POOL_2, 16, 2, 500e18, 1000e18), 0, "an unlisted pool on a chain whose code is not watched");
    }

    // ------------------------------------------------------------------ real logs

    function _load() internal view returns (Fixture memory f) {
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/curve_window.json"));
        f.emitter = vm.parseJsonAddressArray(json, ".emitter");
        f.topic0 = vm.parseJsonBytes32Array(json, ".topic0");
        f.txHash = vm.parseJsonBytes32Array(json, ".txHash");
        f.logIndex = vm.parseJsonUintArray(json, ".logIndex");
        f.data = vm.parseJsonBytesArray(json, ".data");
    }

    /// @dev Delivers every log; an alarm shows as new exit callbacks, which keeps memory flat over thousands of calls.
    function _replay(Fixture memory f) internal returns (bytes32[] memory alarmed, uint256 n) {
        alarmed = new bytes32[](64);
        IReactive.LogRecord memory r;
        r.chainId = ETH;
        uint256 callbacks = sys.callbackCount();
        for (uint256 i; i < f.topic0.length; ++i) {
            r.contractAddress = f.emitter[i];
            r.topic0 = uint256(f.topic0[i]);
            r.txHash = uint256(f.txHash[i]);
            r.logIndex = f.logIndex[i];
            r.data = f.data[i];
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

    /// @notice Every deposit on the attack day and every multi-deposit transaction of four ordinary months: the
    /// watcher fires on the pETH, msETH and alETH drains, and on nothing else.
    function test_realCurve_firesOnTheDrains_andNothingElse() public {
        Fixture memory f = _load();
        watcher.watchCurveCode(fam, ETH);
        (bytes32[] memory alarmed, uint256 n) = _replay(f);
        bytes32[] memory expected = vm.parseJsonBytes32Array(
            vm.readFile(string.concat(vm.projectRoot(), "/test/fixtures/curve_window.json")), ".fires"
        );
        assertEq(expected.length, 3);
        assertEq(n, 3);
        for (uint256 i; i < n; ++i) {
            bool found;
            for (uint256 j; j < expected.length; ++j) {
                if (alarmed[i] == expected[j]) found = true;
            }
            assertTrue(found, "alarm on a tx that is not a drain");
        }
    }

    /// @notice Control: with the line at a 0.05% fall instead of 10%, the same logs still fire only on the three
    /// drains: in four months no ordinary deposit lost more than 0.01% of value per share, so the 10% line is a wide
    /// margin, not a fit.
    function test_control_lineAtFiveBasisPoints_stillOnlyTheDrains() public {
        Fixture memory f = _load();
        watcher.setParams(fam, 0, 0, 5, 60, 2_000_000);
        watcher.watchCurveCode(fam, ETH);
        (, uint256 n) = _replay(f);
        assertEq(n, 3);
    }

    /// @notice Control: without the near-empty floor, the same logs fire on more than the drains.
    function test_control_withoutTheFloor_dustPoolsFire() public {
        Fixture memory f = _load();
        ElsewhereWatcher w2 = new ElsewhereWatcher();
        uint256 fam2 = w2.addCurveFamily(1000, 1, 60, 2_000_000);
        w2.addVault(fam2, A, VAULT_A);
        w2.watchCurveCode(fam2, ETH);
        watcher = w2;
        (, uint256 n) = _replay(f);
        assertGt(n, 3);
    }
}
