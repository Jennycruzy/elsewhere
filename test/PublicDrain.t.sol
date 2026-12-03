// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ReactiveTest, FeeMode, CallbackResult } from "reactive-test-lib/ReactiveTest.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";
import { ElsewhereVault } from "../src/ElsewhereVault.sol";
import { TestToken } from "../src/testnet/TestToken.sol";
import { PublicDrain } from "../src/testnet/PublicDrain.sol";
import { PatternAttacker } from "../src/testnet/PatternAttacker.sol";
import { IUniswapV3Factory, IUniswapV3Pool } from "../src/interfaces/IUniswapV3.sol";

/// @notice Anyone can fire the public drain; it sets off the whole loop, and the shared cooldown holds.
contract PublicDrainTest is ReactiveTest {
    uint256 constant LASNA = 5318007;
    uint256 constant A = 84532;
    address constant FACTORY = 0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24;
    address constant NPM = 0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2;
    uint160 constant PRICE_ONE = 79228162514264337593543950336;

    ElsewhereWatcher watcher;
    ElsewhereVault vault;
    PublicDrain drill;
    TestToken ta;
    TestToken tb;
    address[] pools;
    address sibling;
    address alice = makeAddr("alice");
    address stranger = makeAddr("stranger");

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        _reactiveSetUp(LASNA);
        address proxyA = _registerChain(A);

        _switchToChain(A);
        // Public faucets as deployed: 1,000 tokens per address per hour.
        ta = new TestToken("Test A", "TA", 1000 ether, 3600);
        tb = new TestToken("Test B", "TB", 1000 ether, 3600);
        (address t0, address t1) = address(ta) < address(tb) ? (address(ta), address(tb)) : (address(tb), address(ta));
        uint24[4] memory fees = [uint24(100), 500, 3000, 10000];
        for (uint256 i; i < 3; ++i) {
            pools.push(_pool(t0, t1, fees[i]));
            _registerContract(A, pools[i]);
        }
        sibling = _pool(t0, t1, fees[3]);

        _switchToChain(LASNA);
        watcher = new ElsewhereWatcher();
        _registerContract(LASNA, address(watcher));
        _switchToChain(A);
        vault = new ElsewhereVault(proxyA, address(watcher), NPM, 60, 0);
        _registerContract(A, address(vault));
        _switchToChain(LASNA);
        uint256 fam = watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, 60, 4_000_000);
        for (uint256 i; i < 3; ++i) {
            watcher.watch(fam, A, pools[i]);
        }
        watcher.addVault(fam, A, address(vault));
        _switchToChain(A);
        vault.listPool(sibling, fam, -2000, 2000);

        ta.mint(alice, 1000 ether);
        tb.mint(alice, 1000 ether);
        vm.startPrank(alice);
        ta.approve(address(vault), type(uint256).max);
        tb.approve(address(vault), type(uint256).max);
        vault.deposit(sibling, 500 ether, 500 ether, 0, 0);
        vm.stopPrank();

        // Deployed with no tokens at all: it must fund itself from the public faucets.
        drill = new PublicDrain(NPM, pools, address(ta), address(tb), 120);
    }

    function _pool(address t0, address t1, uint24 fee) internal returns (address p) {
        p = IUniswapV3Factory(FACTORY).createPool(t0, t1, fee);
        IUniswapV3Pool(p).initialize(PRICE_ONE);
    }

    function test_anyoneFires_theWholeLoopRuns() public {
        assertGt(IUniswapV3Pool(sibling).liquidity(), 0);
        vm.prank(stranger);
        drill.drain();
        assertEq(drill.runs(), 1);
        assertGt(ta.balanceOf(address(drill)), 900 ether, "tokens came back from the pools");

        _switchToChain(LASNA);
        CallbackResult[] memory results = _reactUntilQuiescent(FeeMode.Subsidized, 4);
        assertEq(watcher.incidentCount(), 1, "the stranger's drain set off an alarm");
        assertEq(results.length, 1);
        assertTrue(results[0].success);
        assertEq(IUniswapV3Pool(sibling).liquidity(), 0, "the vault's liquidity left the pool");
        assertTrue(vault.pool(sibling).out);
    }

    function test_cooldownIsShared() public {
        vm.prank(stranger);
        drill.drain();
        uint256 next = block.timestamp + 120;
        assertEq(drill.nextAt(), next);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(PublicDrain.TooSoon.selector, next));
        drill.drain();

        vm.warp(next);
        assertEq(drill.nextAt(), 0);
        vm.prank(alice);
        drill.drain();
        assertEq(drill.runs(), 2);
    }

    function test_callerChoosesNothing_andCannotSweep() public {
        assertEq(drill.pools().length, 3);
        vm.prank(stranger);
        vm.expectRevert(PatternAttacker.Unauthorized.selector);
        drill.run(pools, 1, 1);
        vm.prank(stranger);
        vm.expectRevert(PatternAttacker.Unauthorized.selector);
        drill.sweep(address(ta));
    }

    function test_manyDrains_tokensHoldOut() public {
        for (uint256 i; i < 20; ++i) {
            vm.prank(stranger);
            drill.drain();
            vm.warp(block.timestamp + 120);
        }
        assertEq(drill.runs(), 20);
        assertGt(ta.balanceOf(address(drill)), 44 ether);
        assertGt(tb.balanceOf(address(drill)), 44 ether);
    }
}
