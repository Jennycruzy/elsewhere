// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ReactiveTest, FeeMode, CallbackResult } from "reactive-test-lib/ReactiveTest.sol";
import { ElsewhereWatcher } from "../src/ElsewhereWatcher.sol";
import { ElsewhereVault } from "../src/ElsewhereVault.sol";
import { TestToken } from "../src/testnet/TestToken.sol";
import { PatternAttacker } from "../src/testnet/PatternAttacker.sol";
import { IUniswapV3Factory, IUniswapV3Pool } from "../src/interfaces/IUniswapV3.sol";

/// @notice The whole loop in one Foundry run, with Reactive's real Omni system contract and callback proxies (test
/// kit) and the real Uniswap v3 on a Base Sepolia fork: the drain pattern hits three real pools on chain A, the
/// watcher alarms, Reactive delivers `exit` to the vault on chain B, and the vault's liquidity leaves the pools.
contract FullLoopForkTest is ReactiveTest {
    uint256 constant LASNA = 5318007;
    uint256 constant A = 84532;
    uint256 constant B = 1301;
    address constant FACTORY = 0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24;
    address constant NPM = 0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2;
    uint160 constant PRICE_ONE = 79228162514264337593543950336;

    ElsewhereWatcher watcher;
    ElsewhereVault vaultB;
    ElsewhereVault vaultA;
    PatternAttacker attacker;
    TestToken ta;
    TestToken tb;
    address[3] poolsA;
    address[2] poolsB;
    address siblingA;
    uint256 fam;
    address alice = makeAddr("alice");

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        _reactiveSetUp(LASNA);
        address proxyA = _registerChain(A);
        address proxyB = _registerChain(B);

        _switchToChain(A);
        ta = new TestToken("Test A", "TA", 0, 0);
        tb = new TestToken("Test B", "TB", 0, 0);
        (address t0, address t1) = address(ta) < address(tb) ? (address(ta), address(tb)) : (address(tb), address(ta));
        uint24[4] memory fees = [uint24(100), 500, 3000, 10000];
        for (uint256 i; i < 3; ++i) {
            poolsA[i] = _pool(t0, t1, fees[i]);
            _registerContract(A, poolsA[i]);
        }
        siblingA = _pool(t0, t1, fees[3]);
        _registerContract(A, siblingA);

        // "Chain B" pools: a second pair of tokens, so they are distinct pools in this single test EVM.
        TestToken tc = new TestToken("Test C", "TC", 0, 0);
        (address u0, address u1) = address(tc) < address(ta) ? (address(tc), address(ta)) : (address(ta), address(tc));
        poolsB[0] = _pool(u0, u1, 500);
        poolsB[1] = _pool(u0, u1, 3000);

        _switchToChain(LASNA);
        watcher = new ElsewhereWatcher();
        _registerContract(LASNA, address(watcher));

        _switchToChain(B);
        vaultB = new ElsewhereVault(proxyB, address(watcher), NPM, 60, 0);
        _registerContract(B, address(vaultB));
        _switchToChain(A);
        vaultA = new ElsewhereVault(proxyA, address(watcher), NPM, 60, 0);
        _registerContract(A, address(vaultA));

        _switchToChain(LASNA);
        fam = watcher.addFamily(watcher.KIND_CL(), 3, 2, 0, 60, 4_000_000);
        for (uint256 i; i < 3; ++i) {
            watcher.watch(fam, A, poolsA[i]);
        }
        watcher.addVault(fam, A, address(vaultA));
        watcher.addVault(fam, B, address(vaultB));

        _switchToChain(B);
        vaultB.listPool(poolsB[0], fam, -1000, 1000);
        vaultB.listPool(poolsB[1], fam, -1200, 1200);
        _switchToChain(A);
        vaultA.listPool(siblingA, fam, -2000, 2000);

        ta.mint(alice, 1_000_000 ether);
        tb.mint(alice, 1_000_000 ether);
        tc.mint(alice, 1_000_000 ether);
        vm.startPrank(alice);
        ta.approve(address(vaultA), type(uint256).max);
        tb.approve(address(vaultA), type(uint256).max);
        ta.approve(address(vaultB), type(uint256).max);
        tc.approve(address(vaultB), type(uint256).max);
        vm.stopPrank();

        attacker = new PatternAttacker(NPM);
        ta.mint(address(attacker), 1_000_000 ether);
        tb.mint(address(attacker), 1_000_000 ether);
    }

    function _pool(address t0, address t1, uint24 fee) internal returns (address p) {
        p = IUniswapV3Factory(FACTORY).createPool(t0, t1, fee);
        IUniswapV3Pool(p).initialize(PRICE_ONE);
    }

    function test_fullLoop_drainPatternOnA_pullsLiquidityOnBAndTheSiblingOnA() public {
        // Alice provides liquidity through ELSEWHERE on both chains.
        _switchToChain(B);
        vm.startPrank(alice);
        vaultB.deposit(poolsB[0], 500 ether, 500 ether, 0, 0);
        vaultB.deposit(poolsB[1], 500 ether, 500 ether, 0, 0);
        vm.stopPrank();
        _switchToChain(A);
        vm.prank(alice);
        vaultA.deposit(siblingA, 500 ether, 500 ether, 0, 0);
        assertGt(IUniswapV3Pool(poolsB[0]).liquidity(), 0);
        assertGt(IUniswapV3Pool(siblingA).liquidity(), 0);

        // The drain pattern hits three pools on chain A in one transaction.
        address[] memory targets = new address[](3);
        for (uint256 i; i < 3; ++i) {
            targets[i] = poolsA[i];
        }
        attacker.run(targets, 10 ether, 1 ether);

        // Reactive: the watcher sees the logs, alarms, and the exits are delivered through the callback proxies.
        _switchToChain(LASNA);
        CallbackResult[] memory results = _reactUntilQuiescent(FeeMode.Subsidized, 4);

        assertEq(watcher.incidentCount(), 1);
        assertEq(results.length, 2, "one exit per vault");
        for (uint256 i; i < results.length; ++i) {
            assertTrue(results[i].success, "exit delivered");
            assertEq(results[i].sender, address(watcher), "callback carries the watcher as sender");
        }
        assertEq(IUniswapV3Pool(poolsB[0]).liquidity(), 0, "chain B pools emptied of ELSEWHERE liquidity");
        assertEq(IUniswapV3Pool(poolsB[1]).liquidity(), 0);
        assertEq(IUniswapV3Pool(siblingA).liquidity(), 0, "the untouched sibling pool on chain A too");
        assertTrue(vaultB.pool(poolsB[0]).out);

        // The vaults' Exited events come back to the watcher: the incident is contained.
        assertEq(watcher.confirmations(1), 2);
    }

    function test_fullLoop_normalTrading_doesNothing() public {
        _switchToChain(B);
        vm.prank(alice);
        vaultB.deposit(poolsB[0], 500 ether, 500 ether, 0, 0);
        // The pattern on only two pools: below the threshold.
        address[] memory targets = new address[](2);
        targets[0] = poolsA[0];
        targets[1] = poolsA[1];
        _switchToChain(A);
        attacker.run(targets, 10 ether, 1 ether);
        _switchToChain(LASNA);
        CallbackResult[] memory results = _reactUntilQuiescent(FeeMode.Subsidized, 4);
        assertEq(results.length, 0);
        assertEq(watcher.incidentCount(), 0);
        assertGt(IUniswapV3Pool(poolsB[0]).liquidity(), 0);
    }
}
