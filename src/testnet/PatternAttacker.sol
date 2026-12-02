// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { INonfungiblePositionManager, IUniswapV3Factory, IUniswapV3Pool } from "../interfaces/IUniswapV3.sol";

/// @title PatternAttacker
/// @notice Test-network only. Reproduces, on real Uniswap v3 pools, the event shape the KyberSwap Elastic attacker
/// left in each attack transaction: in ONE transaction, on each pool, add liquidity, swap twice, remove it.
/// It exploits nothing and takes nothing from anyone; it only makes the same pattern of Mint, Swap, Swap, Burn
/// so ELSEWHERE can be run end to end, live, through Reactive Network.
contract PatternAttacker {
    using SafeERC20 for IERC20;

    INonfungiblePositionManager public immutable npm;
    IUniswapV3Factory public immutable factory;
    address public owner;
    uint256 public runs;

    event PatternRun(uint256 indexed run, uint256 pools, uint256 timestamp);

    error Unauthorized();
    error NotAPool();

    constructor(address npm_) {
        owner = msg.sender;
        npm = INonfungiblePositionManager(npm_);
        factory = IUniswapV3Factory(INonfungiblePositionManager(npm_).factory());
    }

    /// @param pools Pools to hit in this one transaction.
    /// @param amount Liquidity budget per pool, per token (the contract must hold the tokens).
    /// @param swapAmount Size of each of the two swaps.
    function run(address[] calldata pools, uint256 amount, uint256 swapAmount) external {
        if (msg.sender != owner) revert Unauthorized();
        for (uint256 i; i < pools.length; ++i) {
            _hit(IUniswapV3Pool(pools[i]), amount, swapAmount);
        }
        emit PatternRun(++runs, pools.length, block.timestamp);
    }

    function _hit(IUniswapV3Pool pool, uint256 amount, uint256 swapAmount) internal {
        address t0 = pool.token0();
        address t1 = pool.token1();
        IERC20(t0).forceApprove(address(npm), amount);
        IERC20(t1).forceApprove(address(npm), amount);
        int24 spacing = pool.tickSpacing();
        (, int24 tick,,,,,) = pool.slot0();
        int24 base = (tick / spacing) * spacing;
        (uint256 tokenId, uint128 liq,,) = npm.mint(
            INonfungiblePositionManager.MintParams({
                token0: t0,
                token1: t1,
                fee: pool.fee(),
                tickLower: base - spacing * 10,
                tickUpper: base + spacing * 10,
                amount0Desired: amount,
                amount1Desired: amount,
                amount0Min: 0,
                amount1Min: 0,
                recipient: address(this),
                deadline: block.timestamp
            })
        );
        // forge-lint: disable-next-line(unsafe-typecast)
        pool.swap(address(this), true, int256(swapAmount), 4295128740, "");
        // forge-lint: disable-next-line(unsafe-typecast)
        pool.swap(address(this), false, int256(swapAmount), 1461446703485210103287273052203988822378723970341, "");
        npm.decreaseLiquidity(
            INonfungiblePositionManager.DecreaseLiquidityParams({
                tokenId: tokenId,
                liquidity: liq,
                amount0Min: 0,
                amount1Min: 0,
                deadline: block.timestamp
            })
        );
        npm.collect(
            INonfungiblePositionManager.CollectParams({
                tokenId: tokenId,
                recipient: address(this),
                amount0Max: type(uint128).max,
                amount1Max: type(uint128).max
            })
        );
    }

    function uniswapV3SwapCallback(int256 amount0, int256 amount1, bytes calldata) external {
        IUniswapV3Pool pool = IUniswapV3Pool(msg.sender);
        if (factory.getPool(pool.token0(), pool.token1(), pool.fee()) != msg.sender) revert NotAPool();
        // forge-lint: disable-next-line(unsafe-typecast)
        if (amount0 > 0) IERC20(pool.token0()).safeTransfer(msg.sender, uint256(amount0));
        // forge-lint: disable-next-line(unsafe-typecast)
        if (amount1 > 0) IERC20(pool.token1()).safeTransfer(msg.sender, uint256(amount1));
    }

    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return this.onERC721Received.selector;
    }

    /// @notice Return leftover test tokens to the owner.
    function sweep(address token) external {
        if (msg.sender != owner) revert Unauthorized();
        IERC20(token).safeTransfer(owner, IERC20(token).balanceOf(address(this)));
    }
}
