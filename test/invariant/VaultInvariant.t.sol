// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereVault } from "../../src/ElsewhereVault.sol";
import { TestToken } from "../../src/testnet/TestToken.sol";
import { IUniswapV3Factory, IUniswapV3Pool } from "../../src/interfaces/IUniswapV3.sol";
import { Swapper } from "../VaultFork.t.sol";

/// @dev Three depositors and a trader use the vault in any order against the real Uniswap v3 deployment on a Base
/// Sepolia fork, while exits arrive through the real Reactive callback proxy and re-entries follow.
contract VaultHandler is Test {
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant WATCHER = address(0x5EE);
    ElsewhereVault public immutable vault;
    Swapper public immutable swapper;
    address public immutable t0;
    address public immutable t1;
    address[3] public pools;
    address[3] public users = [address(0xA11CE), address(0xB0B), address(0xCA7)];
    address public constant TRADER = address(0xE7E);
    uint256 public exits;
    uint256 public deposits;
    uint256 public withdrawals;
    uint256 public reentries;
    uint256 incident;

    constructor(ElsewhereVault v, Swapper s, address a, address b, address[3] memory ps) {
        (vault, swapper, t0, t1, pools) = (v, s, a, b, ps);
    }

    function deposit(uint256 u, uint256 p, uint256 amt) external {
        address pool = pools[p % 3];
        if (vault.pool(pool).out) return;
        amt = bound(amt, 1e9, 500 ether);
        vm.prank(users[u % 3]);
        try vault.deposit(pool, amt, amt, 0, 0) {
            deposits++;
        } catch (bytes memory err) {
            // the only refusals allowed: a pool whose shares have no liquidity behind them, or a deposit too small
            bytes4 e = bytes4(err);
            assertTrue(e == ElsewhereVault.PoolIsOut.selector || e == ElsewhereVault.NothingToDo.selector, "deposit");
        }
    }

    function withdraw(uint256 u, uint256 p, uint256 frac) external {
        address who = users[u % 3];
        address pool = pools[p % 3];
        uint256 held = vault.shares(pool, who);
        if (held == 0) return;
        uint256 amount = bound(frac, 1, held);
        ElsewhereVault.Pool memory before = vault.pool(pool);
        uint256 b0 = IERC20(t0).balanceOf(who);
        uint256 b1 = IERC20(t1).balanceOf(who);
        vm.prank(who);
        (uint256 a0, uint256 a1) = vault.withdraw(pool, amount);
        withdrawals++;
        assertEq(IERC20(t0).balanceOf(who) - b0, a0, "paid what it reports");
        assertEq(IERC20(t1).balanceOf(who) - b1, a1);
        // out of the pool, a withdrawal is exactly that share of the tokens the exit collected
        if (before.out) {
            assertEq(a0, before.idle0 * amount / before.totalShares);
            assertEq(a1, before.idle1 * amount / before.totalShares);
        }
    }

    function trade(uint256 p, bool zeroForOne, uint256 amt) external {
        IUniswapV3Pool pool = IUniswapV3Pool(pools[p % 3]);
        if (pool.liquidity() == 0) return;
        amt = bound(amt, 1e12, 5 ether);
        vm.startPrank(TRADER, TRADER);
        try swapper.swap(pool, zeroForOne, int256(amt)) { } catch { }
        vm.stopPrank();
    }

    /// The watcher's callback: never reverts, and leaves no liquidity of that family in the real pools.
    function exit(uint256 fam) external {
        uint256 f = 1 + fam % 2;
        vm.prank(PROXY);
        vault.exit(WATCHER, ++incident, f, 1301, 0xabc);
        exits++;
        for (uint256 i; i < 3; ++i) {
            if (vault.pool(pools[i]).familyId != f) continue;
            assertTrue(vault.pool(pools[i]).out, "a pool of the family stayed in");
            assertEq(vault.positionLiquidity(pools[i]), 0, "liquidity left behind for the attacker");
        }
    }

    function reenter(uint256 u, uint256 p, uint32 wait) external {
        address pool = pools[p % 3];
        if (!vault.pool(pool).out) return;
        vm.warp(block.timestamp + wait % 200);
        address who = users[u % 3];
        if (vault.shares(pool, who) == 0) return;
        if (block.timestamp < vault.pool(pool).exitedAt + vault.reentryDelay()) return;
        vm.prank(who);
        try vault.reenter(pool, 0, 0) {
            reentries++;
        } catch { }
    }
}

/// forge-config: default.invariant.runs = 24
/// forge-config: default.invariant.depth = 40
/// forge-config: default.invariant.fail-on-revert = true
contract VaultInvariantTest is Test {
    address constant FACTORY = 0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24;
    address constant NPM = 0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2;
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    uint160 constant PRICE_ONE = 79228162514264337593543950336;

    ElsewhereVault vault;
    VaultHandler h;
    address t0;
    address t1;
    address[3] pools;

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        TestToken ta = new TestToken("Test A", "TA", 1000 ether, 1 hours);
        TestToken tb = new TestToken("Test B", "TB", 1000 ether, 1 hours);
        (t0, t1) = address(ta) < address(tb) ? (address(ta), address(tb)) : (address(tb), address(ta));
        uint24[3] memory fees = [uint24(500), 3000, 10000];
        for (uint256 i; i < 3; ++i) {
            pools[i] = IUniswapV3Factory(FACTORY).createPool(t0, t1, fees[i]);
            IUniswapV3Pool(pools[i]).initialize(PRICE_ONE);
        }
        vault = new ElsewhereVault(PROXY, address(0x5EE), NPM, 60, 0.001 ether);
        vault.listPool(pools[0], 1, -1000, 1000);
        vault.listPool(pools[1], 1, -1200, 1200);
        vault.listPool(pools[2], 2, -2000, 2000);
        Swapper s = new Swapper();
        h = new VaultHandler(vault, s, t0, t1, pools);
        address[4] memory people = [h.users(0), h.users(1), h.users(2), h.TRADER()];
        for (uint256 i; i < 4; ++i) {
            ta.mint(people[i], 1_000_000 ether);
            tb.mint(people[i], 1_000_000 ether);
            vm.startPrank(people[i]);
            ta.approve(address(vault), type(uint256).max);
            tb.approve(address(vault), type(uint256).max);
            ta.approve(address(s), type(uint256).max);
            tb.approve(address(s), type(uint256).max);
            vm.stopPrank();
        }
        targetContract(address(h));
    }

    /// Shares add up: every pool's total is exactly the sum of its holders' shares.
    function invariant_sharesAddUp() public view {
        for (uint256 i; i < 3; ++i) {
            uint256 sum;
            for (uint256 u; u < 3; ++u) {
                sum += vault.shares(pools[i], h.users(u));
            }
            assertEq(sum, vault.pool(pools[i]).totalShares);
        }
    }

    /// The vault's token balance is exactly what it owes out of the pools: every token it holds belongs to some pool's
    /// shareholders, and every token it owes is there.
    function invariant_heldEqualsOwed() public view {
        uint256 i0;
        uint256 i1;
        for (uint256 i; i < 3; ++i) {
            i0 += vault.pool(pools[i]).idle0;
            i1 += vault.pool(pools[i]).idle1;
        }
        assertEq(IERC20(t0).balanceOf(address(vault)), i0);
        assertEq(IERC20(t1).balanceOf(address(vault)), i1);
    }

    /// A pool that is out holds no liquidity in the real pool; shares outstanding always have something behind them.
    function invariant_outMeansEmpty() public view {
        for (uint256 i; i < 3; ++i) {
            ElsewhereVault.Pool memory p = vault.pool(pools[i]);
            if (p.out) assertEq(vault.positionLiquidity(pools[i]), 0);
            if (p.totalShares > 0) {
                assertTrue(vault.positionLiquidity(pools[i]) > 0 || p.idle0 > 0 || p.idle1 > 0, "shares on nothing");
            }
        }
    }

    /// At the end, everyone can leave: each holder redeems all shares, and nothing is left in the vault.
    function afterInvariant() public {
        for (uint256 i; i < 3; ++i) {
            for (uint256 u; u < 3; ++u) {
                address who = h.users(u);
                uint256 s = vault.shares(pools[i], who);
                if (s == 0) continue;
                vm.prank(who);
                vault.withdraw(pools[i], s);
            }
            assertEq(vault.pool(pools[i]).totalShares, 0);
            assertEq(vault.positionLiquidity(pools[i]), 0, "liquidity no holder can reach");
        }
        assertEq(IERC20(t0).balanceOf(address(vault)), 0, "tokens stuck in the vault");
        assertEq(IERC20(t1).balanceOf(address(vault)), 0, "tokens stuck in the vault");
    }
}
