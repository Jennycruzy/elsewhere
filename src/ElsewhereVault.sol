// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { INonfungiblePositionManager, IUniswapV3Pool } from "./interfaces/IUniswapV3.sol";

/// @notice Funding views and deposits on the Reactive callback proxy of this chain.
interface ICallbackProxyFunds {
    function depositTo(address contract_) external payable;
    function reserves(address contract_) external view returns (uint256);
    function debt(address contract_) external view returns (uint256);
}

/// @title ElsewhereVault
/// @notice Holds depositors' Uniswap v3 liquidity on one chain. The vault owns one position per listed pool and
/// depositors own shares of it. When the ElsewhereWatcher on Reactive Network sees the same protocol family being
/// drained on any chain, it calls `exit` here through the Reactive callback proxy: the vault removes all liquidity
/// of that family's pools and keeps the tokens, so the attacker finds nothing when they arrive.
///
/// Only the depositor's own funds move. Nobody else's pool is paused or touched. Shares stay claimable at all times:
/// in the pool they are a share of the position, after an exit a share of the tokens the exit collected. Liquidity
/// goes back into the pool only when a shareholder or the owner asks, after `reentryDelay`; never from a callback.
contract ElsewhereVault is AbstractCallback, ReentrancyGuard {
    using SafeERC20 for IERC20;

    struct Pool {
        bool listed;
        bool out;
        uint256 familyId;
        address token0;
        address token1;
        uint24 fee;
        int24 tickLower;
        int24 tickUpper;
        uint256 tokenId;
        uint256 totalShares;
        uint256 idle0; // tokens held by the vault for this pool's shareholders
        uint256 idle1;
        uint64 exitedAt;
        uint256 exitIncident;
    }

    INonfungiblePositionManager public immutable npm;
    ICallbackProxyFunds public immutable proxyFunds;

    address public owner;
    uint32 public reentryDelay;
    uint256 public minReserve;

    mapping(address pool => Pool) internal _pools;
    mapping(address pool => mapping(address holder => uint256)) public shares;
    mapping(uint256 familyId => address[]) internal _familyPools;
    address[] public poolList;

    uint256 public constant MAX_POOLS_PER_FAMILY = 16;

    event PoolListed(address indexed pool, uint256 indexed familyId, int24 tickLower, int24 tickUpper);
    event Deposited(
        address indexed pool, address indexed holder, uint256 shares, uint128 liquidity, uint256 a0, uint256 a1
    );
    event Withdrawn(address indexed pool, address indexed holder, uint256 shares, uint256 a0, uint256 a1);
    /// @dev Signature must match ElsewhereWatcher.VAULT_EXITED: Exited(uint256,uint256,uint256,uint256,uint256).
    event Exited(
        uint256 indexed incident,
        uint256 indexed familyId,
        uint256 originChainId,
        uint256 originTxHash,
        uint256 poolsPulled
    );
    event Pulled(address indexed pool, uint256 indexed incident, uint128 liquidity, uint256 a0, uint256 a1);
    event PullFailed(address indexed pool, uint256 indexed incident, bytes reason);
    event Reentered(address indexed pool, address indexed by, uint128 liquidity, uint256 a0, uint256 a1);
    event CallbacksFunded(uint256 amount);
    event ParamsSet(uint32 reentryDelay, uint256 minReserve);

    error Unauthorized();
    error UnknownPool();
    error PoolIsOut();
    error PoolIsIn();
    error TooEarly();
    error NothingToDo();
    error InvalidParams();
    error OnlySelf();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @param callbackProxy The Reactive callback proxy on this chain.
    /// @param watcher The ElsewhereWatcher contract on Reactive Network, the only allowed callback sender.
    /// @param npm_ Uniswap v3 NonfungiblePositionManager on this chain.
    constructor(address callbackProxy, address watcher, address npm_, uint32 reentryDelay_, uint256 minReserve_)
        payable
        AbstractCallback(IPayable(payable(callbackProxy)), watcher)
    {
        owner = msg.sender;
        npm = INonfungiblePositionManager(npm_);
        proxyFunds = ICallbackProxyFunds(callbackProxy);
        reentryDelay = reentryDelay_;
        minReserve = minReserve_;
        emit ParamsSet(reentryDelay_, minReserve_);
    }

    // ------------------------------------------------------------------ owner

    function listPool(address pool, uint256 familyId, int24 tickLower, int24 tickUpper) external onlyOwner {
        Pool storage p = _pools[pool];
        if (p.listed || familyId == 0 || tickLower >= tickUpper) revert InvalidParams();
        if (_familyPools[familyId].length >= MAX_POOLS_PER_FAMILY) revert InvalidParams();
        IUniswapV3Pool up = IUniswapV3Pool(pool);
        int24 spacing = up.tickSpacing();
        if (tickLower % spacing != 0 || tickUpper % spacing != 0) revert InvalidParams();
        p.listed = true;
        p.familyId = familyId;
        p.token0 = up.token0();
        p.token1 = up.token1();
        p.fee = up.fee();
        p.tickLower = tickLower;
        p.tickUpper = tickUpper;
        _familyPools[familyId].push(pool);
        poolList.push(pool);
        IERC20(p.token0).forceApprove(address(npm), type(uint256).max);
        IERC20(p.token1).forceApprove(address(npm), type(uint256).max);
        emit PoolListed(pool, familyId, tickLower, tickUpper);
    }

    function setParams(uint32 reentryDelay_, uint256 minReserve_) external onlyOwner {
        reentryDelay = reentryDelay_;
        minReserve = minReserve_;
        emit ParamsSet(reentryDelay_, minReserve_);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert InvalidParams();
        owner = newOwner;
    }

    // ------------------------------------------------------------------ callback funding

    /// @notice Prepay Reactive callback fees on this chain. A vault in debt receives no callbacks.
    function fundCallbacks() external payable {
        proxyFunds.depositTo{ value: msg.value }(address(this));
        emit CallbacksFunded(msg.value);
    }

    function coverDebt() external {
        _coverDebt();
    }

    /// @notice True when an exit callback would be delivered and paid for right now.
    function armed() external view returns (bool) {
        return proxyFunds.debt(address(this)) == 0 && proxyFunds.reserves(address(this)) >= minReserve;
    }

    // ------------------------------------------------------------------ depositors

    /// @notice Add liquidity to the vault's position in `pool` and receive shares. Unused tokens are returned.
    function deposit(
        address pool,
        uint256 amount0Desired,
        uint256 amount1Desired,
        uint256 amount0Min,
        uint256 amount1Min
    ) external nonReentrant returns (uint256 minted) {
        Pool storage p = _listed(pool);
        if (p.out) revert PoolIsOut();
        IERC20(p.token0).safeTransferFrom(msg.sender, address(this), amount0Desired);
        IERC20(p.token1).safeTransferFrom(msg.sender, address(this), amount1Desired);

        uint128 before = _liquidity(p.tokenId);
        // Shares outstanding with no liquidity behind them are claims on held tokens; adding liquidity on top
        // would dilute them, so a pool in that state takes deposits only after re-entry.
        if (p.totalShares > 0 && before == 0) revert PoolIsOut();
        uint128 added;
        uint256 used0;
        uint256 used1;
        if (p.tokenId == 0) {
            (p.tokenId, added, used0, used1) = npm.mint(
                INonfungiblePositionManager.MintParams({
                    token0: p.token0,
                    token1: p.token1,
                    fee: p.fee,
                    tickLower: p.tickLower,
                    tickUpper: p.tickUpper,
                    amount0Desired: amount0Desired,
                    amount1Desired: amount1Desired,
                    amount0Min: amount0Min,
                    amount1Min: amount1Min,
                    recipient: address(this),
                    deadline: block.timestamp
                })
            );
        } else {
            (added, used0, used1) = npm.increaseLiquidity(
                INonfungiblePositionManager.IncreaseLiquidityParams({
                    tokenId: p.tokenId,
                    amount0Desired: amount0Desired,
                    amount1Desired: amount1Desired,
                    amount0Min: amount0Min,
                    amount1Min: amount1Min,
                    deadline: block.timestamp
                })
            );
        }
        if (added == 0) revert NothingToDo();
        minted = p.totalShares == 0 ? added : uint256(added) * p.totalShares / before;
        if (minted == 0) revert NothingToDo();
        p.totalShares += minted;
        shares[pool][msg.sender] += minted;

        if (amount0Desired > used0) IERC20(p.token0).safeTransfer(msg.sender, amount0Desired - used0);
        if (amount1Desired > used1) IERC20(p.token1).safeTransfer(msg.sender, amount1Desired - used1);
        emit Deposited(pool, msg.sender, minted, added, used0, used1);
    }

    /// @notice Redeem shares, in or out of the pool. In: that share of the position's liquidity, removed now.
    /// Either way: that share of the tokens the vault holds for this pool.
    function withdraw(address pool, uint256 amount) external nonReentrant returns (uint256 a0, uint256 a1) {
        Pool storage p = _listed(pool);
        uint256 held = shares[pool][msg.sender];
        if (amount == 0 || amount > held) revert InvalidParams();
        uint256 total = p.totalShares;

        if (!p.out && p.tokenId != 0) {
            uint128 liq = _liquidity(p.tokenId);
            uint128 part = uint128(uint256(liq) * amount / total);
            if (part > 0) {
                (uint256 d0, uint256 d1) = npm.decreaseLiquidity(
                    INonfungiblePositionManager.DecreaseLiquidityParams({
                        tokenId: p.tokenId, liquidity: part, amount0Min: 0, amount1Min: 0, deadline: block.timestamp
                    })
                );
                // A share too small to be worth one unit of either token frees nothing, and the position manager
                // refuses a collect of nothing.
                if (d0 > 0 || d1 > 0) {
                    (a0, a1) = npm.collect(
                        INonfungiblePositionManager.CollectParams({
                            tokenId: p.tokenId,
                            recipient: address(this),
                            amount0Max: uint128(d0),
                            amount1Max: uint128(d1)
                        })
                    );
                }
            }
        }
        uint256 i0 = p.idle0 * amount / total;
        uint256 i1 = p.idle1 * amount / total;
        p.idle0 -= i0;
        p.idle1 -= i1;
        a0 += i0;
        a1 += i1;

        shares[pool][msg.sender] = held - amount;
        p.totalShares = total - amount;
        if (a0 > 0) IERC20(p.token0).safeTransfer(msg.sender, a0);
        if (a1 > 0) IERC20(p.token1).safeTransfer(msg.sender, a1);
        emit Withdrawn(pool, msg.sender, amount, a0, a1);
    }

    /// @notice Put a pool's collected tokens back into the pool after an exit. Shareholders of that pool or the
    /// owner, once `reentryDelay` seconds have passed since the exit.
    function reenter(address pool, uint256 amount0Min, uint256 amount1Min) external nonReentrant {
        Pool storage p = _listed(pool);
        if (!p.out) revert PoolIsIn();
        if (msg.sender != owner && shares[pool][msg.sender] == 0) revert Unauthorized();
        if (block.timestamp < uint256(p.exitedAt) + reentryDelay) revert TooEarly();
        p.out = false;
        if (p.totalShares == 0 || p.tokenId == 0 || (p.idle0 == 0 && p.idle1 == 0)) {
            emit Reentered(pool, msg.sender, 0, 0, 0);
            return;
        }
        (uint128 added, uint256 used0, uint256 used1) = npm.increaseLiquidity(
            INonfungiblePositionManager.IncreaseLiquidityParams({
                tokenId: p.tokenId,
                amount0Desired: p.idle0,
                amount1Desired: p.idle1,
                amount0Min: amount0Min,
                amount1Min: amount1Min,
                deadline: block.timestamp
            })
        );
        p.idle0 -= used0;
        p.idle1 -= used1;
        emit Reentered(pool, msg.sender, added, used0, used1);
    }

    // ------------------------------------------------------------------ Reactive callback

    /// @notice Called by Reactive Network when the watcher sees this family drained on `originChainId`.
    /// Pulls every in-pool position of the family. Never reverts once authenticated, so the watcher always gets
    /// its `Exited` confirmation; a pool that cannot be pulled is reported with `PullFailed`.
    function exit(address rvm, uint256 incident, uint256 familyId, uint256 originChainId, uint256 originTxHash)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        address[] storage list = _familyPools[familyId];
        uint256 pulled;
        for (uint256 i; i < list.length; ++i) {
            Pool storage p = _pools[list[i]];
            if (p.out) continue;
            p.out = true;
            p.exitedAt = uint64(block.timestamp);
            p.exitIncident = incident;
            if (p.tokenId == 0) continue;
            try this.pullAll(list[i], incident) {
                ++pulled;
            } catch (bytes memory reason) {
                p.out = false;
                emit PullFailed(list[i], incident, reason);
            }
        }
        emit Exited(incident, familyId, originChainId, originTxHash, pulled);
    }

    /// @notice Removes all liquidity of a pool's position into the vault. Only callable by the vault itself, so
    /// `exit` can isolate a failing pool with try/catch.
    function pullAll(address pool, uint256 incident) external {
        if (msg.sender != address(this)) revert OnlySelf();
        Pool storage p = _pools[pool];
        uint128 liq = _liquidity(p.tokenId);
        if (liq > 0) {
            npm.decreaseLiquidity(
                INonfungiblePositionManager.DecreaseLiquidityParams({
                    tokenId: p.tokenId, liquidity: liq, amount0Min: 0, amount1Min: 0, deadline: block.timestamp
                })
            );
        }
        (uint256 a0, uint256 a1) = npm.collect(
            INonfungiblePositionManager.CollectParams({
                tokenId: p.tokenId,
                recipient: address(this),
                amount0Max: type(uint128).max,
                amount1Max: type(uint128).max
            })
        );
        p.idle0 += a0;
        p.idle1 += a1;
        emit Pulled(pool, incident, liq, a0, a1);
    }

    // ------------------------------------------------------------------ views

    function pool(address pool_) external view returns (Pool memory) {
        return _pools[pool_];
    }

    function familyPools(uint256 familyId) external view returns (address[] memory) {
        return _familyPools[familyId];
    }

    function poolCount() external view returns (uint256) {
        return poolList.length;
    }

    function positionLiquidity(address pool_) external view returns (uint128) {
        return _liquidity(_pools[pool_].tokenId);
    }

    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return this.onERC721Received.selector;
    }

    // ------------------------------------------------------------------ internal

    function _listed(address pool_) internal view returns (Pool storage p) {
        p = _pools[pool_];
        if (!p.listed) revert UnknownPool();
    }

    function _liquidity(uint256 tokenId) internal view returns (uint128 liq) {
        if (tokenId == 0) return 0;
        (,,,,,,, liq,,,,) = npm.positions(tokenId);
    }
}
