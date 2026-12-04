// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereVault } from "../src/ElsewhereVault.sol";
import { TestToken } from "../src/testnet/TestToken.sol";
import { IUniswapV3Factory, IUniswapV3Pool } from "../src/interfaces/IUniswapV3.sol";
import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";
import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";

/// @dev Pays for direct pool swaps in tests (generates real trading fees and Swap events).
contract Swapper {
    function swap(IUniswapV3Pool pool, bool zeroForOne, int256 amount) external {
        pool.swap(
            msg.sender,
            zeroForOne,
            amount,
            zeroForOne ? 4295128740 : 1461446703485210103287273052203988822378723970341,
            ""
        );
    }

    function uniswapV3SwapCallback(int256 a0, int256 a1, bytes calldata) external {
        IUniswapV3Pool pool = IUniswapV3Pool(msg.sender);
        if (a0 > 0) IERC20(pool.token0()).transferFrom(tx.origin, msg.sender, uint256(a0));
        if (a1 > 0) IERC20(pool.token1()).transferFrom(tx.origin, msg.sender, uint256(a1));
    }
}

/// @notice Runs against the real Uniswap v3 deployment and the real Reactive callback proxy on a Base Sepolia fork.
contract VaultForkTest is Test {
    address constant FACTORY = 0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24;
    address constant NPM = 0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2;
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant WATCHER = address(0x5EE);
    uint160 constant PRICE_ONE = 79228162514264337593543950336; // sqrt(1) * 2^96

    ElsewhereVault vault;
    TestToken ta;
    TestToken tb;
    address t0;
    address t1;
    address poolA; // family 1
    address poolB; // family 1
    address poolC; // family 2
    Swapper swapper;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address eve = makeAddr("eve");

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        ta = new TestToken("Test A", "TA", 1000 ether, 1 hours);
        tb = new TestToken("Test B", "TB", 1000 ether, 1 hours);
        (t0, t1) = address(ta) < address(tb) ? (address(ta), address(tb)) : (address(tb), address(ta));
        poolA = _pool(500);
        poolB = _pool(3000);
        poolC = _pool(10000);
        vault = new ElsewhereVault(PROXY, WATCHER, NPM, 60, 0.001 ether);
        vault.listPool(poolA, 1, -1000, 1000);
        vault.listPool(poolB, 1, -1200, 1200);
        vault.listPool(poolC, 2, -2000, 2000);
        swapper = new Swapper();
        address[3] memory users = [alice, bob, eve];
        for (uint256 i; i < 3; ++i) {
            ta.mint(users[i], 1_000_000 ether);
            tb.mint(users[i], 1_000_000 ether);
            vm.startPrank(users[i]);
            ta.approve(address(vault), type(uint256).max);
            tb.approve(address(vault), type(uint256).max);
            ta.approve(address(swapper), type(uint256).max);
            tb.approve(address(swapper), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _pool(uint24 fee) internal returns (address p) {
        p = IUniswapV3Factory(FACTORY).createPool(t0, t1, fee);
        IUniswapV3Pool(p).initialize(PRICE_ONE);
    }

    function _deposit(address who, address pool, uint256 amt) internal returns (uint256) {
        vm.prank(who);
        return vault.deposit(pool, amt, amt, 0, 0);
    }

    function _exit(uint256 incident, uint256 familyId) internal {
        vm.prank(PROXY);
        vault.exit(WATCHER, incident, familyId, 1301, 0xabc);
    }

    function _bal(address who) internal view returns (uint256) {
        return IERC20(t0).balanceOf(who) + IERC20(t1).balanceOf(who);
    }

    // ------------------------------------------------------------------ deposit / withdraw in the pool

    function test_deposit_addsRealLiquidityAndShares() public {
        uint256 s = _deposit(alice, poolA, 100 ether);
        assertGt(s, 0);
        assertEq(vault.shares(poolA, alice), s);
        assertEq(vault.positionLiquidity(poolA), s, "first deposit: shares = liquidity");
        assertEq(IUniswapV3Pool(poolA).liquidity(), s, "liquidity is live in the real pool");
    }

    function test_secondDepositor_getsProportionalShares() public {
        uint256 sa = _deposit(alice, poolA, 100 ether);
        uint256 sb = _deposit(bob, poolA, 50 ether);
        assertApproxEqRel(sb * 2, sa, 1e15);
    }

    function test_withdrawInPool_returnsWhatWasPutIn() public {
        uint256 before = _bal(alice);
        uint256 s = _deposit(alice, poolA, 100 ether);
        vm.prank(alice);
        vault.withdraw(poolA, s);
        assertApproxEqAbs(_bal(alice), before, 10, "only rounding dust");
        assertEq(vault.positionLiquidity(poolA), 0);
    }

    function test_withdraw_aShareWorthLessThanOneUnit_stillWorks() public {
        _deposit(alice, poolC, 1e9);
        uint256 s = _deposit(bob, poolC, 1e9);
        vm.prank(bob);
        (uint256 a0, uint256 a1) = vault.withdraw(poolC, 2); // two units of liquidity: no whole token
        assertEq(a0 + a1, 0);
        assertEq(vault.shares(poolC, bob), s - 2);
        vm.prank(bob);
        vault.withdraw(poolC, s - 2);
        assertEq(vault.shares(poolC, bob), 0);
    }

    // ------------------------------------------------------------------ the exit

    function test_exit_pullsEveryPoolOfTheFamily_andOnlyThatFamily() public {
        _deposit(alice, poolA, 100 ether);
        _deposit(bob, poolB, 200 ether);
        _deposit(alice, poolC, 300 ether);
        uint256 liqC = vault.positionLiquidity(poolC);

        vm.expectEmit(true, true, false, true, address(vault));
        emit ElsewhereVault.Exited(1, 1, 1301, 0xabc, 2);
        _exit(1, 1);

        assertEq(vault.positionLiquidity(poolA), 0);
        assertEq(vault.positionLiquidity(poolB), 0);
        assertEq(IUniswapV3Pool(poolA).liquidity(), 0, "nothing left in the real pool for an attacker");
        assertEq(IUniswapV3Pool(poolB).liquidity(), 0);
        assertTrue(vault.pool(poolA).out);
        assertTrue(vault.pool(poolB).out);
        assertEq(vault.positionLiquidity(poolC), liqC, "another family is untouched");
        assertFalse(vault.pool(poolC).out);
        // the tokens are in the vault now
        ElsewhereVault.Pool memory a = vault.pool(poolA);
        assertApproxEqAbs(a.idle0 + a.idle1, 200 ether, 10);
    }

    function test_exit_collectsTradingFeesToo() public {
        _deposit(alice, poolB, 1000 ether);
        vm.startPrank(eve, eve);
        swapper.swap(IUniswapV3Pool(poolB), true, 10 ether);
        swapper.swap(IUniswapV3Pool(poolB), false, 10 ether);
        vm.stopPrank();
        _exit(1, 1);
        ElsewhereVault.Pool memory b = vault.pool(poolB);
        assertGt(b.idle0 + b.idle1, 2000 ether, "principal plus the 0.3% fees");
    }

    function test_exit_onlyFromTheProxy_andOnlyForTheWatcher() public {
        _deposit(alice, poolA, 100 ether);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, address(this), PROXY));
        vault.exit(WATCHER, 1, 1, 1301, 0xabc);
        vm.prank(PROXY);
        vm.expectRevert(abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, eve, WATCHER));
        vault.exit(eve, 1, 1, 1301, 0xabc);
        vm.expectRevert(ElsewhereVault.OnlySelf.selector);
        vault.pullAll(poolA, 1);
    }

    function test_exit_repeated_isHarmlessAndStillConfirms() public {
        _deposit(alice, poolA, 100 ether);
        _exit(1, 1);
        vm.expectEmit(true, true, false, true, address(vault));
        emit ElsewhereVault.Exited(1, 1, 1301, 0xabc, 0);
        _exit(1, 1);
    }

    // ------------------------------------------------------------------ after the exit

    function test_afterExit_everyoneWithdrawsTheirShare() public {
        uint256 a0 = _bal(alice);
        uint256 b0 = _bal(bob);
        uint256 sa = _deposit(alice, poolA, 100 ether);
        uint256 sb = _deposit(bob, poolA, 300 ether);
        _exit(1, 1);
        vm.prank(alice);
        vault.withdraw(poolA, sa);
        vm.prank(bob);
        vault.withdraw(poolA, sb);
        assertApproxEqAbs(_bal(alice), a0, 10);
        assertApproxEqAbs(_bal(bob), b0, 10);
        ElsewhereVault.Pool memory a = vault.pool(poolA);
        assertEq(a.totalShares, 0);
    }

    function test_afterExit_noNewDepositsUntilReentry() public {
        _deposit(alice, poolA, 100 ether);
        _exit(1, 1);
        vm.prank(bob);
        vm.expectRevert(ElsewhereVault.PoolIsOut.selector);
        vault.deposit(poolA, 1 ether, 1 ether, 0, 0);
    }

    function test_reenter_waitsForTheDelay_andOnlyShareholdersOrOwner() public {
        _deposit(alice, poolA, 100 ether);
        _exit(1, 1);
        vm.prank(alice);
        vm.expectRevert(ElsewhereVault.TooEarly.selector);
        vault.reenter(poolA, 0, 0);
        vm.warp(block.timestamp + 60);
        vm.prank(eve);
        vm.expectRevert(ElsewhereVault.Unauthorized.selector);
        vault.reenter(poolA, 0, 0);
        vm.prank(alice);
        vault.reenter(poolA, 0, 0);
        assertFalse(vault.pool(poolA).out);
        assertGt(IUniswapV3Pool(poolA).liquidity(), 0, "liquidity is back in the real pool");
        // and Alice still redeems all of it
        uint256 s = vault.shares(poolA, alice);
        uint256 before = _bal(alice);
        vm.prank(alice);
        vault.withdraw(poolA, s);
        assertApproxEqAbs(_bal(alice), before + 200 ether, 20);
    }

    function test_reenter_onlyWhenOut() public {
        _deposit(alice, poolA, 100 ether);
        vm.prank(alice);
        vm.expectRevert(ElsewhereVault.PoolIsIn.selector);
        vault.reenter(poolA, 0, 0);
    }

    // ------------------------------------------------------------------ callback funding on the real proxy

    function test_fundCallbacks_makesTheVaultArmed() public {
        assertFalse(vault.armed());
        vm.deal(address(this), 1 ether);
        vault.fundCallbacks{ value: 0.002 ether }();
        assertTrue(vault.armed());
    }

    function test_owner_cannotTakeDepositorFunds_andSetupIsOwnerOnly() public {
        vm.startPrank(eve);
        vm.expectRevert(ElsewhereVault.Unauthorized.selector);
        vault.listPool(poolA, 3, -60, 60);
        vm.expectRevert(ElsewhereVault.Unauthorized.selector);
        vault.setParams(0, 0);
        vm.stopPrank();
        _deposit(alice, poolA, 100 ether);
        vm.expectRevert(ElsewhereVault.InvalidParams.selector);
        vault.withdraw(poolA, 1); // the owner holds no shares
    }

    // ------------------------------------------------------------------ callback gas sizing

    /// @notice Exit gas for an 8-pool family (twice the size of the live families), which must fit the 4,000,000 gas
    /// the watcher requests per exit callback with at least 30% to spare.
    function test_gas_exitWithAnEightPoolFamily_fitsWithHeadroom() public {
        address[8] memory pools;
        uint24[4] memory fees = [uint24(100), 500, 3000, 10000];
        int24[4] memory spacing = [int24(1), 10, 60, 200];
        uint256 n;
        for (uint256 pair; pair < 2; ++pair) {
            TestToken x = new TestToken("X", "X", 0, 0);
            x.mint(alice, 1_000_000 ether);
            vm.prank(alice);
            x.approve(address(vault), type(uint256).max);
            (address a, address b) = address(x) < address(ta) ? (address(x), address(ta)) : (address(ta), address(x));
            for (uint256 f; f < 4; ++f) {
                address p = IUniswapV3Factory(FACTORY).createPool(a, b, fees[f]);
                IUniswapV3Pool(p).initialize(PRICE_ONE);
                vault.listPool(p, 9, -spacing[f] * 20, spacing[f] * 20);
                pools[n++] = p;
            }
        }
        for (uint256 i; i < 8; ++i) {
            _deposit(alice, pools[i], 10 ether);
        }
        vm.prank(PROXY);
        uint256 g = gasleft();
        vault.exit(WATCHER, 1, 9, 1301, 0xabc);
        g -= gasleft();
        emit log_named_uint("exit gas, 8 pools", g);
        for (uint256 i; i < 8; ++i) {
            assertEq(IUniswapV3Pool(pools[i]).liquidity(), 0);
        }
        assertLt(g * 13 / 10, 4_000_000, "exit gas plus 30% must fit the 4,000,000 the watcher requests");
    }
}
