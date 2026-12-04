// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereGuard } from "../src/ElsewhereGuard.sol";
import { TestToken } from "../src/testnet/TestToken.sol";
import { IUniswapV3Factory, IUniswapV3Pool, INonfungiblePositionManager } from "../src/interfaces/IUniswapV3.sol";
import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";
import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";
import { Swapper } from "./VaultFork.t.sol";

interface INft {
    function approve(address to, uint256 tokenId) external;
    function setApprovalForAll(address operator, bool approved) external;
    function transferFrom(address from, address to, uint256 tokenId) external;
    function ownerOf(uint256 tokenId) external view returns (address);
}

/// @notice The guard against the real Uniswap v3 deployment and the real Reactive callback proxy on a Base Sepolia
/// fork. Positions are minted by their holders on the real position manager and never leave their wallets.
contract GuardForkTest is Test {
    address constant FACTORY = 0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24;
    address constant NPM = 0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2;
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant WATCHER = address(0x5EE);
    uint160 constant PRICE_ONE = 79228162514264337593543950336;

    ElsewhereGuard guard;
    TestToken ta;
    TestToken tb;
    address t0;
    address t1;
    address poolA; // family 1
    address poolB; // family 1
    address poolC; // family 2
    address poolU; // not listed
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
        poolU = _pool(100);
        guard = new ElsewhereGuard(PROXY, WATCHER, NPM, 0.001 ether);
        guard.listPool(poolA, 1, 1e18);
        guard.listPool(poolB, 1, 0);
        guard.listPool(poolC, 2, 0);
        swapper = new Swapper();
        address[3] memory users = [alice, bob, eve];
        for (uint256 i; i < 3; ++i) {
            ta.mint(users[i], 1_000_000 ether);
            tb.mint(users[i], 1_000_000 ether);
            vm.startPrank(users[i]);
            ta.approve(NPM, type(uint256).max);
            tb.approve(NPM, type(uint256).max);
            ta.approve(address(swapper), type(uint256).max);
            tb.approve(address(swapper), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _pool(uint24 fee) internal returns (address p) {
        p = IUniswapV3Factory(FACTORY).createPool(t0, t1, fee);
        IUniswapV3Pool(p).initialize(PRICE_ONE);
    }

    /// @dev The holder mints their own position on the real position manager, to their own wallet.
    function _mint(address who, address pool, uint256 amt) internal returns (uint256 id) {
        int24 s = IUniswapV3Pool(pool).tickSpacing();
        uint24 fee = IUniswapV3Pool(pool).fee();
        vm.prank(who);
        (id,,,) = INonfungiblePositionManager(NPM).mint(
            INonfungiblePositionManager.MintParams({
                token0: t0,
                token1: t1,
                fee: fee,
                tickLower: -100 * s,
                tickUpper: 100 * s,
                amount0Desired: amt,
                amount1Desired: amt,
                amount0Min: 0,
                amount1Min: 0,
                recipient: who,
                deadline: block.timestamp
            })
        );
    }

    function _mintGuarded(address who, address pool, uint256 amt) internal returns (uint256 id) {
        id = _mint(who, pool, amt);
        vm.startPrank(who);
        INft(NPM).approve(address(guard), id);
        guard.guard(id);
        vm.stopPrank();
    }

    function _liq(uint256 id) internal view returns (uint128 l) {
        (,,,,,,, l,,,,) = INonfungiblePositionManager(NPM).positions(id);
    }

    function _bal(address who) internal view returns (uint256) {
        return IERC20(t0).balanceOf(who) + IERC20(t1).balanceOf(who);
    }

    function _exit(uint256 incident, uint256 familyId) internal {
        vm.prank(PROXY);
        guard.exit(WATCHER, incident, familyId, 1301, 0xabc);
    }

    // ------------------------------------------------------------------ guarding

    function test_guard_positionStaysInTheHoldersWallet() public {
        uint256 id = _mintGuarded(alice, poolA, 100 ether);
        assertEq(INft(NPM).ownerOf(id), alice);
        ElsewhereGuard.Position memory p = guard.position(id);
        assertEq(p.holder, alice);
        assertEq(p.pool, poolA);
        assertEq(p.familyId, 1);
        assertTrue(guard.ready(id));
        assertEq(_bal(address(guard)), 0, "the guard holds nothing");
    }

    function test_guard_setApprovalForAllWorksToo() public {
        uint256 id = _mint(bob, poolB, 10 ether);
        vm.startPrank(bob);
        INft(NPM).setApprovalForAll(address(guard), true);
        guard.guard(id);
        vm.stopPrank();
        assertTrue(guard.ready(id));
    }

    function test_guard_refusesWithoutApproval() public {
        uint256 id = _mint(alice, poolA, 100 ether);
        vm.prank(alice);
        vm.expectRevert(ElsewhereGuard.NotApproved.selector);
        guard.guard(id);
    }

    function test_guard_onlyTheHolder() public {
        uint256 id = _mint(alice, poolA, 100 ether);
        vm.prank(alice);
        INft(NPM).approve(address(guard), id);
        vm.prank(eve);
        vm.expectRevert(ElsewhereGuard.NotHolder.selector);
        guard.guard(id);
    }

    function test_guard_refusesUnlistedPool_smallPosition_twice() public {
        uint256 u = _mint(alice, poolU, 100 ether);
        vm.startPrank(alice);
        INft(NPM).approve(address(guard), u);
        vm.expectRevert(ElsewhereGuard.UnknownPool.selector);
        guard.guard(u);
        vm.stopPrank();

        uint256 small = _mint(alice, poolA, 0.0001 ether); // below poolA's minLiquidity of 1e18
        vm.startPrank(alice);
        INft(NPM).approve(address(guard), small);
        vm.expectRevert(ElsewhereGuard.TooSmall.selector);
        guard.guard(small);
        vm.stopPrank();

        uint256 id = _mintGuarded(alice, poolA, 100 ether);
        vm.prank(alice);
        vm.expectRevert(ElsewhereGuard.AlreadyGuarded.selector);
        guard.guard(id);
    }

    function test_guard_familyIsCapped() public {
        uint256 cap = guard.MAX_POSITIONS_PER_FAMILY();
        for (uint256 i; i < cap; ++i) {
            _mintGuarded(alice, poolB, 1 ether);
        }
        uint256 extra = _mint(alice, poolB, 1 ether);
        vm.startPrank(alice);
        INft(NPM).approve(address(guard), extra);
        vm.expectRevert(ElsewhereGuard.FamilyFull.selector);
        guard.guard(extra);
        vm.stopPrank();
    }

    // ------------------------------------------------------------------ the exit

    function test_exit_sendsLiquidityStraightToEachHolder_onlyThatFamily() public {
        uint256 a = _mintGuarded(alice, poolA, 100 ether);
        uint256 b = _mintGuarded(bob, poolB, 200 ether);
        uint256 c = _mintGuarded(alice, poolC, 300 ether);
        uint128 liqC = _liq(c);
        uint256 aliceBefore = _bal(alice);
        uint256 bobBefore = _bal(bob);

        vm.expectEmit(true, true, false, true, address(guard));
        emit ElsewhereGuard.Exited(1, 1, 1301, 0xabc, 2);
        _exit(1, 1);

        assertEq(_liq(a), 0);
        assertEq(_liq(b), 0);
        assertEq(IUniswapV3Pool(poolA).liquidity(), 0, "nothing left in the real pool for an attacker");
        assertEq(IUniswapV3Pool(poolB).liquidity(), 0);
        assertApproxEqAbs(_bal(alice) - aliceBefore, 200 ether, 10, "alice's 100+100 back in her wallet");
        assertApproxEqAbs(_bal(bob) - bobBefore, 400 ether, 10, "bob's 200+200 back in his wallet");
        assertEq(_liq(c), liqC, "family 2 untouched");
        assertEq(INft(NPM).ownerOf(a), alice, "the position NFT never moves");
        assertEq(_bal(address(guard)), 0, "the guard holds nothing, before or after");
    }

    function test_exit_collectsTradingFeesToo() public {
        uint256 a = _mintGuarded(alice, poolA, 100 ether);
        vm.startPrank(eve, eve);
        swapper.swap(IUniswapV3Pool(poolA), true, 10 ether);
        swapper.swap(IUniswapV3Pool(poolA), false, 10 ether);
        vm.stopPrank();
        uint256 before = _bal(alice);
        _exit(1, 1);
        assertGt(_bal(alice) - before, 200 ether, "principal plus the fees earned");
        assertEq(_liq(a), 0);
    }

    function test_exit_onlyFromTheProxy_andOnlyForTheWatcher() public {
        uint256 a = _mintGuarded(alice, poolA, 100 ether);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, address(this), PROXY));
        guard.exit(WATCHER, 1, 1, 1301, 0xabc);
        vm.prank(PROXY);
        vm.expectRevert(abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, eve, WATCHER));
        guard.exit(eve, 1, 1, 1301, 0xabc);
        vm.expectRevert(ElsewhereGuard.OnlySelf.selector);
        guard.pullOne(a, 1);
    }

    function test_exit_soldPosition_isSkipped_rest_stillPulled() public {
        uint256 a = _mintGuarded(alice, poolA, 100 ether);
        uint256 b = _mintGuarded(bob, poolB, 100 ether);
        vm.prank(alice);
        INft(NPM).transferFrom(alice, eve, a); // sold: eve never asked to be guarded
        uint256 eveBefore = _bal(eve);
        vm.expectEmit(true, true, false, false, address(guard));
        emit ElsewhereGuard.PullFailed(a, 1, "");
        _exit(1, 1);
        assertGt(_liq(a), 0, "eve's position left alone");
        assertEq(_bal(eve), eveBefore);
        assertEq(_liq(b), 0, "bob still pulled");
    }

    function test_exit_revokedApproval_isSkipped_andConfirmed() public {
        uint256 a = _mintGuarded(alice, poolA, 100 ether);
        vm.prank(alice);
        INft(NPM).approve(address(0), a);
        assertFalse(guard.ready(a));
        vm.expectEmit(true, true, false, true, address(guard));
        emit ElsewhereGuard.Exited(1, 1, 1301, 0xabc, 0);
        _exit(1, 1);
        assertGt(_liq(a), 0);
    }

    function test_exit_repeated_isHarmless_andStillConfirms() public {
        _mintGuarded(alice, poolA, 100 ether);
        _exit(1, 1);
        vm.expectEmit(true, true, false, true, address(guard));
        emit ElsewhereGuard.Exited(2, 1, 1301, 0xabc, 0);
        _exit(2, 1);
    }

    function test_afterExit_holderAddsBack_andIsGuardedAgain() public {
        uint256 a = _mintGuarded(alice, poolA, 100 ether);
        _exit(1, 1);
        vm.prank(alice);
        INonfungiblePositionManager(NPM).increaseLiquidity(
            INonfungiblePositionManager.IncreaseLiquidityParams({
                tokenId: a, amount0Desired: 50 ether, amount1Desired: 50 ether, amount0Min: 0, amount1Min: 0,
                deadline: block.timestamp
            })
        );
        assertTrue(guard.ready(a), "still registered: guarded again with no new step");
        uint256 before = _bal(alice);
        _exit(2, 1);
        assertEq(_liq(a), 0);
        assertApproxEqAbs(_bal(alice) - before, 100 ether, 10);
    }

    function test_unguard_byHolder_byNewOwner_byGuardOwner_notByOthers() public {
        uint256 a = _mintGuarded(alice, poolA, 100 ether);
        uint256 b = _mintGuarded(bob, poolB, 100 ether);
        uint256 c = _mintGuarded(alice, poolB, 100 ether);
        vm.prank(eve);
        vm.expectRevert(ElsewhereGuard.Unauthorized.selector);
        guard.unguard(a);

        vm.prank(alice);
        guard.unguard(a);
        assertEq(guard.position(a).holder, address(0));
        uint256[] memory left = guard.familyPositions(1);
        assertEq(left.length, 2);
        assertEq(guard.position(left[0]).index, 0, "moved entry keeps a correct index");

        vm.prank(bob);
        INft(NPM).transferFrom(bob, eve, b);
        vm.prank(eve);
        guard.unguard(b);

        guard.unguard(c); // guard owner frees a place
        assertEq(guard.familyPositions(1).length, 0);
    }

    function test_exit_fullFamily_fitsTheWatchersCallbackGas() public {
        uint256 cap = guard.MAX_POSITIONS_PER_FAMILY();
        for (uint256 i; i < cap; ++i) {
            _mintGuarded(i % 2 == 0 ? alice : bob, i % 2 == 0 ? poolA : poolB, 10 ether);
        }
        vm.prank(eve, eve);
        swapper.swap(IUniswapV3Pool(poolA), true, 1 ether);
        vm.prank(PROXY);
        uint256 g = gasleft();
        guard.exit(WATCHER, 1, 1, 1301, 0xabc);
        uint256 used = g - gasleft();
        emit log_named_uint("gas, 16 positions", used);
        assertLt(used * 13 / 10, 4_000_000, "16 pulls with 30% headroom under the watcher's 4M");
        assertEq(IUniswapV3Pool(poolA).liquidity(), 0);
        assertEq(IUniswapV3Pool(poolB).liquidity(), 0);
    }
}
