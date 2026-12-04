// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereGuard } from "../../src/ElsewhereGuard.sol";
import { TestToken } from "../../src/testnet/TestToken.sol";
import { IUniswapV3Factory, IUniswapV3Pool, INonfungiblePositionManager } from "../../src/interfaces/IUniswapV3.sol";
import { Swapper } from "../VaultFork.t.sol";

interface INft {
    function approve(address to, uint256 tokenId) external;
    function setApprovalForAll(address operator, bool approved) external;
    function transferFrom(address from, address to, uint256 tokenId) external;
    function ownerOf(uint256 tokenId) external view returns (address);
    function balanceOf(address owner) external view returns (uint256);
}

/// @dev Three holders mint positions in their own wallets on the real Uniswap v3 deployment of a Base Sepolia fork,
/// guard them, sell them to each other or to a stranger, revoke approvals, unguard, trade, and exits arrive through
/// the real Reactive callback proxy at any point.
contract GuardHandler is Test {
    address constant NPM = 0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2;
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    ElsewhereGuard public immutable guard;
    Swapper public immutable swapper;
    address public immutable t0;
    address public immutable t1;
    address[3] public pools; // families 1, 1, 2
    address[3] public users = [address(0xA11CE), address(0xB0B), address(0xCA7)];
    address public constant STRANGER = address(0x5757);
    uint256[] public minted;
    uint256 public exits;
    uint256 public pulls;
    uint256 incident;

    constructor(ElsewhereGuard g, Swapper s, address a, address b, address[3] memory ps) {
        (guard, swapper, t0, t1, pools) = (g, s, a, b, ps);
    }

    function mintAndGuard(uint256 u, uint256 p, uint256 amt, bool all) external {
        address who = users[u % 3];
        address pool = pools[p % 3];
        int24 s = IUniswapV3Pool(pool).tickSpacing();
        uint24 fee = IUniswapV3Pool(pool).fee();
        amt = bound(amt, 1e10, 100 ether);
        vm.startPrank(who);
        (uint256 id,,,) = INonfungiblePositionManager(NPM)
            .mint(
                INonfungiblePositionManager.MintParams({
                    token0: t0,
                    token1: t1,
                    fee: fee,
                    tickLower: -50 * s,
                    tickUpper: 50 * s,
                    amount0Desired: amt,
                    amount1Desired: amt,
                    amount0Min: 0,
                    amount1Min: 0,
                    recipient: who,
                    deadline: block.timestamp
                })
            );
        if (all) INft(NPM).setApprovalForAll(address(guard), true);
        else INft(NPM).approve(address(guard), id);
        minted.push(id);
        try guard.guard(id) { }
        catch (bytes memory err) {
            assertEq(bytes4(err), ElsewhereGuard.FamilyFull.selector, "only a full family may refuse");
        }
        vm.stopPrank();
    }

    /// The holder sells or gives the position to another holder or to a stranger.
    function transfer(uint256 i, uint256 to) external {
        if (minted.length == 0) return;
        uint256 id = minted[i % minted.length];
        address from = INft(NPM).ownerOf(id);
        address[4] memory dests = [users[0], users[1], users[2], STRANGER];
        address dest = dests[to % 4];
        if (dest == from) return;
        vm.prank(from);
        INft(NPM).transferFrom(from, dest, id);
    }

    function revokeAll(uint256 u) external {
        vm.prank(users[u % 3]);
        INft(NPM).setApprovalForAll(address(guard), false);
    }

    function unguard(uint256 i, uint256 by) external {
        if (minted.length == 0) return;
        uint256 id = minted[i % minted.length];
        ElsewhereGuard.Position memory p = guard.position(id);
        if (p.holder == address(0)) return;
        address[3] memory callers = [p.holder, INft(NPM).ownerOf(id), address(this)];
        address caller = callers[by % 3];
        vm.prank(caller);
        try guard.unguard(id) {
            assertTrue(caller != address(this), "a stranger unguarded someone's position");
        } catch (bytes memory err) {
            assertEq(caller, address(this), "the holder or owner was refused");
            assertEq(bytes4(err), ElsewhereGuard.Unauthorized.selector);
        }
    }

    function trade(uint256 p, bool zeroForOne, uint256 amt) external {
        IUniswapV3Pool pool = IUniswapV3Pool(pools[p % 3]);
        if (pool.liquidity() == 0) return;
        vm.startPrank(STRANGER, STRANGER);
        try swapper.swap(pool, zeroForOne, int256(bound(amt, 1e9, 1 ether))) { } catch { }
        vm.stopPrank();
    }

    /// The watcher's callback. Never reverts. Every position that was ready is emptied into its holder's wallet;
    /// every other position keeps its liquidity; nobody but a holder of a ready position gains a token.
    function exit(uint256 fam) external {
        uint256 f = 1 + fam % 2;
        uint256[] memory ids = guard.familyPositions(f);
        bool[] memory wasReady = new bool[](ids.length);
        uint128[] memory liqBefore = new uint128[](minted.length);
        for (uint256 i; i < ids.length; ++i) {
            wasReady[i] = guard.ready(ids[i]);
        }
        for (uint256 i; i < minted.length; ++i) {
            liqBefore[i] = _liq(minted[i]);
        }
        uint256[4] memory before;
        address[4] memory people = [users[0], users[1], users[2], STRANGER];
        for (uint256 i; i < 4; ++i) {
            before[i] = IERC20(t0).balanceOf(people[i]) + IERC20(t1).balanceOf(people[i]);
        }

        vm.prank(PROXY);
        guard.exit(address(0x5EE), ++incident, f, 1301, 0xabc);
        exits++;

        bool[4] memory mayGain;
        for (uint256 i; i < ids.length; ++i) {
            if (!wasReady[i]) continue;
            pulls++;
            assertEq(_liq(ids[i]), 0, "a ready position kept liquidity");
            address holder = guard.position(ids[i]).holder;
            for (uint256 k; k < 3; ++k) {
                if (people[k] == holder) mayGain[k] = true;
            }
        }
        for (uint256 i; i < minted.length; ++i) {
            bool pulled;
            for (uint256 j; j < ids.length; ++j) {
                pulled = pulled || (ids[j] == minted[i] && wasReady[j]);
            }
            if (!pulled) assertEq(_liq(minted[i]), liqBefore[i], "a position that was not ready was touched");
        }
        for (uint256 i; i < 4; ++i) {
            uint256 now_ = IERC20(t0).balanceOf(people[i]) + IERC20(t1).balanceOf(people[i]);
            if (!mayGain[i]) assertEq(now_, before[i], "tokens went to someone who is not a ready holder");
        }
    }

    function _liq(uint256 id) internal view returns (uint128 liq) {
        (,,,,,,, liq,,,,) = INonfungiblePositionManager(NPM).positions(id);
    }

    function mintedCount() external view returns (uint256) {
        return minted.length;
    }
}

/// forge-config: default.invariant.runs = 20
/// forge-config: default.invariant.depth = 40
/// forge-config: default.invariant.fail-on-revert = true
contract GuardInvariantTest is Test {
    address constant FACTORY = 0x4752ba5DBc23f44D87826276BF6Fd6b1C372aD24;
    address constant NPM = 0x27F971cb582BF9E50F397e4d29a5C7A34f11faA2;
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    uint160 constant PRICE_ONE = 79228162514264337593543950336;

    ElsewhereGuard guard;
    GuardHandler h;
    address t0;
    address t1;

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        TestToken ta = new TestToken("Test A", "TA", 1000 ether, 1 hours);
        TestToken tb = new TestToken("Test B", "TB", 1000 ether, 1 hours);
        (t0, t1) = address(ta) < address(tb) ? (address(ta), address(tb)) : (address(tb), address(ta));
        address[3] memory pools;
        uint24[3] memory fees = [uint24(500), 3000, 10000];
        for (uint256 i; i < 3; ++i) {
            pools[i] = IUniswapV3Factory(FACTORY).createPool(t0, t1, fees[i]);
            IUniswapV3Pool(pools[i]).initialize(PRICE_ONE);
        }
        guard = new ElsewhereGuard(PROXY, address(0x5EE), NPM, 0.001 ether);
        guard.listPool(pools[0], 1, 0);
        guard.listPool(pools[1], 1, 0);
        guard.listPool(pools[2], 2, 0);
        Swapper s = new Swapper();
        h = new GuardHandler(guard, s, t0, t1, pools);
        address[4] memory people = [h.users(0), h.users(1), h.users(2), h.STRANGER()];
        for (uint256 i; i < 4; ++i) {
            ta.mint(people[i], 1_000_000 ether);
            tb.mint(people[i], 1_000_000 ether);
            vm.startPrank(people[i]);
            ta.approve(NPM, type(uint256).max);
            tb.approve(NPM, type(uint256).max);
            ta.approve(address(s), type(uint256).max);
            tb.approve(address(s), type(uint256).max);
            vm.stopPrank();
        }
        targetContract(address(h));
    }

    /// The guard never holds a token or a position: nothing deposited, nothing to steal from it.
    function invariant_guardHoldsNothing() public view {
        assertEq(IERC20(t0).balanceOf(address(guard)), 0);
        assertEq(IERC20(t1).balanceOf(address(guard)), 0);
        assertEq(INft(NPM).balanceOf(address(guard)), 0);
    }

    /// Each family's list and each position's record agree, and no family is over its limit.
    function invariant_listsConsistent() public view {
        for (uint256 f = 1; f <= 2; ++f) {
            uint256[] memory ids = guard.familyPositions(f);
            assertLe(ids.length, guard.MAX_POSITIONS_PER_FAMILY());
            for (uint256 i; i < ids.length; ++i) {
                ElsewhereGuard.Position memory p = guard.position(ids[i]);
                assertEq(p.familyId, f);
                assertEq(p.index, i);
                assertTrue(p.holder != address(0));
            }
        }
    }
}
