// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereBalancerVault } from "../../src/ElsewhereBalancerVault.sol";
import { IBalancerVault } from "../../src/interfaces/IBalancerV2.sol";

/// @dev Three liquidity providers join the real Balancer V2 WETH/OLAS pool on Base, deposit and withdraw in any
/// order, and an exit arrives through Base's real Reactive callback proxy at any point.
contract BalancerHandler is Test {
    IBalancerVault constant BAL = IBalancerVault(0xBA12222222228d8Ba445958a75a0704d566BF2C8);
    address constant PROXY = 0xCc780DdE33f56f55dE778D42c930959374a4a068;
    address constant WETH = 0x4200000000000000000000000000000000000006;
    bytes32 public constant POOL_ID = 0x2da6e67c45af2aaa539294d9fa27ea50ce4e2c5f0002000000000000000001a3;
    ElsewhereBalancerVault public immutable vault;
    address public immutable bpt;
    address[3] public users = [address(0xA11CE), address(0xB0B), address(0xCA7)];
    uint256 public exits;
    uint256 incident;

    constructor(ElsewhereBalancerVault v) {
        vault = v;
        (bpt,) = BAL.getPool(POOL_ID);
    }

    function deposit(uint256 u, uint256 wethIn) external {
        if (vault.pool(POOL_ID).out) return;
        address who = users[u % 3];
        wethIn = bound(wethIn, 1e12, 0.05 ether);
        (address[] memory tokens,,) = BAL.getPoolTokens(POOL_ID);
        uint256[] memory amounts = new uint256[](tokens.length);
        for (uint256 i; i < tokens.length; ++i) {
            if (tokens[i] == WETH) amounts[i] = wethIn;
        }
        deal(WETH, who, wethIn);
        uint256 before = IERC20(bpt).balanceOf(who);
        vm.startPrank(who);
        IERC20(WETH).approve(address(BAL), wethIn);
        BAL.joinPool(
            POOL_ID,
            who,
            who,
            IBalancerVault.JoinPoolRequest({
                assets: tokens,
                maxAmountsIn: amounts,
                userData: abi.encode(uint256(1), amounts, uint256(0)),
                fromInternalBalance: false
            })
        );
        uint256 got = IERC20(bpt).balanceOf(who) - before;
        IERC20(bpt).approve(address(vault), got);
        vault.deposit(POOL_ID, got);
        vm.stopPrank();
    }

    function withdraw(uint256 u, uint256 frac) external {
        address who = users[u % 3];
        uint256 held = vault.shares(POOL_ID, who);
        if (held == 0) return;
        uint256 amount = bound(frac, 1, held);
        ElsewhereBalancerVault.BPool memory p = vault.pool(POOL_ID);
        uint256 b = IERC20(bpt).balanceOf(who);
        vm.prank(who);
        vault.withdraw(POOL_ID, amount);
        // before an exit: exactly that share of the pool tokens held
        if (!p.out) assertEq(IERC20(bpt).balanceOf(who) - b, p.bptHeld * amount / p.totalShares);
    }

    /// The watcher's callback: never reverts, and leaves the vault holding no pool tokens at all.
    function exit() external {
        vm.prank(PROXY);
        vault.exit(address(0x5EE), ++incident, 1, 1, 0xabc);
        exits++;
        if (vault.pool(POOL_ID).totalShares > 0) assertTrue(vault.pool(POOL_ID).out, "a held position stayed in");
        assertEq(IERC20(bpt).balanceOf(address(vault)), 0, "pool tokens left for the attacker");
    }
}

/// forge-config: default.invariant.runs = 16
/// forge-config: default.invariant.depth = 25
/// forge-config: default.invariant.fail-on-revert = true
contract BalancerVaultInvariantTest is Test {
    ElsewhereBalancerVault vault;
    BalancerHandler h;
    bytes32 constant POOL_ID = 0x2da6e67c45af2aaa539294d9fa27ea50ce4e2c5f0002000000000000000001a3;

    function setUp() public {
        vm.createSelectFork("base", 66164000); // pinned, so every run replays the same pool state
        vault = new ElsewhereBalancerVault(
            0xCc780DdE33f56f55dE778D42c930959374a4a068, address(0x5EE), 0xBA12222222228d8Ba445958a75a0704d566BF2C8, 0
        );
        vault.listPool(POOL_ID, 1, 1);
        h = new BalancerHandler(vault);
        targetContract(address(h));
    }

    function invariant_sharesAddUp() public view {
        uint256 sum;
        for (uint256 u; u < 3; ++u) {
            sum += vault.shares(POOL_ID, h.users(u));
        }
        assertEq(sum, vault.pool(POOL_ID).totalShares);
    }

    /// The vault holds exactly the pool tokens it has booked, and at least every collected token it owes.
    function invariant_heldCoversOwed() public view {
        ElsewhereBalancerVault.BPool memory p = vault.pool(POOL_ID);
        assertEq(IERC20(h.bpt()).balanceOf(address(vault)), p.bptHeld);
        for (uint256 i; i < p.tokens.length; ++i) {
            assertGe(IERC20(p.tokens[i]).balanceOf(address(vault)), vault.idle(POOL_ID, p.tokens[i]));
        }
    }

    /// At the end, everyone can leave, and what remains is at most rounding dust.
    function afterInvariant() public {
        for (uint256 u; u < 3; ++u) {
            uint256 s = vault.shares(POOL_ID, h.users(u));
            if (s == 0) continue;
            vm.prank(h.users(u));
            vault.withdraw(POOL_ID, s);
        }
        ElsewhereBalancerVault.BPool memory p = vault.pool(POOL_ID);
        assertEq(p.totalShares, 0);
        assertEq(p.bptHeld, 0, "pool tokens no holder can reach");
        for (uint256 i; i < p.tokens.length; ++i) {
            assertEq(vault.idle(POOL_ID, p.tokens[i]), 0, "collected tokens no holder can reach");
        }
    }
}
