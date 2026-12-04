// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ElsewhereBalancerVault } from "../src/ElsewhereBalancerVault.sol";
import { IBalancerVault } from "../src/interfaces/IBalancerV2.sol";

/// @notice The Balancer vault against real Balancer V2 pools on Base and Arbitrum mainnet forks: real liquidity
/// providers' BPT in, a real proportional exit out, through the real Reactive callback proxy address of each chain.
abstract contract BalancerVaultForkBase is Test {
    IBalancerVault constant BAL = IBalancerVault(0xBA12222222228d8Ba445958a75a0704d566BF2C8);
    address constant WATCHER = address(0x5EE);

    ElsewhereBalancerVault vault;
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address eve = makeAddr("eve");

    function _fork() internal virtual;
    function _proxy() internal pure virtual returns (address);
    function _poolId() internal pure virtual returns (bytes32);
    function _weth() internal pure virtual returns (address);

    function setUp() public {
        _fork();
        vault = new ElsewhereBalancerVault(_proxy(), WATCHER, address(BAL), 0);
        vault.listPool(_poolId(), 1, 1);
    }

    /// @dev A liquidity provider joins the real pool with WETH only and gets real BPT.
    function _lp(address who, uint256 wethIn) internal returns (uint256 bpt) {
        (address[] memory tokens,,) = BAL.getPoolTokens(_poolId());
        uint256[] memory amounts = new uint256[](tokens.length);
        for (uint256 i; i < tokens.length; ++i) {
            if (tokens[i] == _weth()) amounts[i] = wethIn;
        }
        deal(_weth(), who, wethIn);
        (address pool,) = BAL.getPool(_poolId());
        uint256 before = IERC20(pool).balanceOf(who);
        vm.startPrank(who);
        IERC20(_weth()).approve(address(BAL), wethIn);
        BAL.joinPool(
            _poolId(),
            who,
            who,
            IBalancerVault.JoinPoolRequest({
                assets: tokens,
                maxAmountsIn: amounts,
                userData: abi.encode(uint256(1), amounts, uint256(0)), // EXACT_TOKENS_IN_FOR_BPT_OUT
                fromInternalBalance: false
            })
        );
        bpt = IERC20(pool).balanceOf(who) - before;
        IERC20(pool).approve(address(vault), type(uint256).max);
        vm.stopPrank();
    }

    function _deposit(address who, uint256 wethIn) internal returns (uint256 bpt) {
        bpt = _lp(who, wethIn);
        vm.prank(who);
        vault.deposit(_poolId(), bpt);
    }

    function _exit(uint256 incident) internal {
        vm.prank(_proxy());
        vault.exit(WATCHER, incident, 1, 1, 0xabc);
    }

    function test_deposit_takesRealBpt_andGivesShares() public {
        uint256 bpt = _deposit(alice, 0.01 ether);
        assertGt(bpt, 0);
        assertEq(vault.shares(_poolId(), alice), bpt);
        assertEq(vault.pool(_poolId()).bptHeld, bpt);
    }

    function test_withdrawBeforeExit_returnsTheBpt() public {
        uint256 bpt = _deposit(alice, 0.01 ether);
        (address pool,) = BAL.getPool(_poolId());
        vm.prank(alice);
        vault.withdraw(_poolId(), bpt);
        assertEq(IERC20(pool).balanceOf(alice), bpt);
        assertEq(vault.pool(_poolId()).bptHeld, 0);
    }

    function test_exit_pullsTheWholePosition_andConfirms() public {
        uint256 bpt = _deposit(alice, 0.01 ether);
        vm.recordLogs();
        _exit(7);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool confirmed;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == ElsewhereBalancerVault.Exited.selector) {
                (, , uint256 pulled) = abi.decode(logs[i].data, (uint256, uint256, uint256));
                assertEq(pulled, 1);
                confirmed = true;
            }
        }
        assertTrue(confirmed);
        ElsewhereBalancerVault.BPool memory p = vault.pool(_poolId());
        assertTrue(p.out);
        assertEq(p.bptHeld, 0);
        assertEq(p.exitIncident, 7);
        // every token of the pool came out, and the vault holds exactly what it booked
        uint256 nonZero;
        for (uint256 i; i < p.tokens.length; ++i) {
            uint256 a = vault.idle(_poolId(), p.tokens[i]);
            if (a > 0) ++nonZero;
            assertGe(IERC20(p.tokens[i]).balanceOf(address(vault)), a);
        }
        assertEq(nonZero, p.tokens.length);
        assertGt(bpt, 0);
    }

    function test_afterExit_everyoneWithdrawsTheirShareOfEveryToken() public {
        _deposit(alice, 0.03 ether);
        _deposit(bob, 0.01 ether);
        _exit(1);
        ElsewhereBalancerVault.BPool memory p = vault.pool(_poolId());
        uint256[] memory held = new uint256[](p.tokens.length);
        for (uint256 i; i < p.tokens.length; ++i) {
            held[i] = vault.idle(_poolId(), p.tokens[i]);
        }
        uint256 aShares = vault.shares(_poolId(), alice);
        uint256 bShares = vault.shares(_poolId(), bob);
        vm.prank(alice);
        vault.withdraw(_poolId(), aShares);
        vm.prank(bob);
        vault.withdraw(_poolId(), bShares);
        for (uint256 i; i < p.tokens.length; ++i) {
            uint256 a = IERC20(p.tokens[i]).balanceOf(alice);
            uint256 b = IERC20(p.tokens[i]).balanceOf(bob);
            // three to one, to rounding of one unit
            assertApproxEqAbs(a, (held[i] * aShares) / (aShares + bShares), 1);
            assertLe(a + b, held[i]);
            assertLe(held[i] - a - b, 2);
        }
    }

    function test_exit_onlyFromTheProxy_andOnlyForTheWatcher() public {
        _deposit(alice, 0.01 ether);
        vm.expectRevert();
        vault.exit(WATCHER, 1, 1, 1, 0xabc);
        vm.prank(_proxy());
        vm.expectRevert();
        vault.exit(eve, 1, 1, 1, 0xabc);
        assertFalse(vault.pool(_poolId()).out);
    }

    function test_exit_repeated_isHarmlessAndStillConfirms() public {
        _deposit(alice, 0.01 ether);
        _exit(1);
        vm.recordLogs();
        _exit(2);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1); // only the Exited confirmation, with nothing pulled
        (, , uint256 pulled) = abi.decode(logs[0].data, (uint256, uint256, uint256));
        assertEq(pulled, 0);
        assertEq(vault.pool(_poolId()).exitIncident, 1);
    }

    function test_afterExit_noNewDeposits() public {
        _deposit(alice, 0.01 ether);
        _exit(1);
        uint256 bpt = _lp(bob, 0.01 ether);
        vm.prank(bob);
        vm.expectRevert(ElsewhereBalancerVault.PoolIsOut.selector);
        vault.deposit(_poolId(), bpt);
    }

    function test_otherFamily_isNotTouched() public {
        _deposit(alice, 0.01 ether);
        vm.prank(_proxy());
        vault.exit(WATCHER, 1, 2, 1, 0xabc);
        assertFalse(vault.pool(_poolId()).out);
    }

    function test_onlyOwnerLists() public {
        vm.prank(eve);
        vm.expectRevert(ElsewhereBalancerVault.Unauthorized.selector);
        vault.listPool(bytes32(uint256(1)), 1, 1);
    }

    function test_exitGas_fitsTheCallbackBudget() public {
        _deposit(alice, 0.01 ether);
        vm.prank(_proxy());
        uint256 g = gasleft();
        vault.exit(WATCHER, 1, 1, 1, 0xabc);
        g -= gasleft();
        emit log_named_uint("exit gas, one Balancer pool", g);
        assertLt(g, 1_000_000);
    }
}

/// @dev WETH/OLAS 50/50 weighted pool, the busiest Balancer V2 pool on Base when this was written.
contract BalancerVaultBaseForkTest is BalancerVaultForkBase {
    function _fork() internal override {
        vm.createSelectFork("base", 65_759_000);
    }

    function _proxy() internal pure override returns (address) {
        return 0xCc780DdE33f56f55dE778D42c930959374a4a068;
    }

    function _poolId() internal pure override returns (bytes32) {
        return 0x2da6e67c45af2aaa539294d9fa27ea50ce4e2c5f0002000000000000000001a3;
    }

    function _weth() internal pure override returns (address) {
        return 0x4200000000000000000000000000000000000006;
    }
}

/// @dev WBTC/WETH/USDC weighted pool, the busiest Balancer V2 pool on Arbitrum when this was written.
contract BalancerVaultArbitrumForkTest is BalancerVaultForkBase {
    function _fork() internal override {
        vm.createSelectFork("arbitrum", 529_930_000);
    }

    function _proxy() internal pure override returns (address) {
        return 0xaee8d2deBaB5bE353bfec167C58a549923892e11;
    }

    function _poolId() internal pure override returns (bytes32) {
        return 0x64541216bafffeec8ea535bb71fbc927831d0595000100000000000000000002;
    }

    function _weth() internal pure override returns (address) {
        return 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1;
    }
}
