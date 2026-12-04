// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { INonfungiblePositionManager, IUniswapV3Factory } from "./interfaces/IUniswapV3.sol";

/// @notice Funding views and deposits on the Reactive callback proxy of this chain.
interface IGuardProxyFunds {
    function depositTo(address contract_) external payable;
    function reserves(address contract_) external view returns (uint256);
    function debt(address contract_) external view returns (uint256);
}

/// @notice The ERC-721 parts of the Uniswap v3 position manager the guard reads.
interface IPositionOwnership {
    function ownerOf(uint256 tokenId) external view returns (address);
    function getApproved(uint256 tokenId) external view returns (address);
    function isApprovedForAll(address owner, address operator) external view returns (bool);
}

/// @title ElsewhereGuard
/// @notice Guards Uniswap v3 positions that stay in their holders' own wallets. A holder approves the guard on the
/// position manager once and registers the position. When the ElsewhereWatcher on Reactive Network sees the same
/// protocol family drained on any chain, it calls `exit` here through the Reactive callback proxy: the guard removes
/// all liquidity of every registered position in that family and sends the tokens, fees included, straight to the
/// holder's wallet. Nothing is deposited and the guard never holds a token or a position. The position NFT stays with
/// its holder, who adds liquidity again whenever they choose; it stays registered, so it is guarded again at once.
contract ElsewhereGuard is AbstractCallback, ReentrancyGuard {
    struct Position {
        address holder; // who registered it; a pull goes only to this wallet, and only while it still owns the NFT
        address pool;
        uint256 familyId;
        uint256 index; // place in its family's list
    }

    struct PoolListing {
        uint256 familyId;
        uint128 minLiquidity; // a position below this cannot take one of the family's places
    }

    INonfungiblePositionManager public immutable npm;
    IUniswapV3Factory public immutable factory;
    IGuardProxyFunds public immutable proxyFunds;

    address public owner;
    uint256 public minReserve;

    mapping(address pool => PoolListing) public listing;
    mapping(uint256 tokenId => Position) internal _positions;
    // slither-disable-next-line uninitialized-state (written with push through a storage pointer)
    mapping(uint256 familyId => uint256[]) internal _family;
    address[] public poolList;

    /// @dev Each pull is a decreaseLiquidity and a collect: 16 pulls measured 2.31M gas on a Base Sepolia fork, inside
    /// the watcher's 4M callback gas with room to spare.
    uint256 public constant MAX_POSITIONS_PER_FAMILY = 16;

    event PoolListed(address indexed pool, uint256 indexed familyId, uint128 minLiquidity);
    event Guarded(uint256 indexed tokenId, address indexed holder, address indexed pool, uint256 familyId);
    event Unguarded(uint256 indexed tokenId, address indexed holder, address by);
    /// @dev Signature must match ElsewhereWatcher.VAULT_EXITED: Exited(uint256,uint256,uint256,uint256,uint256).
    event Exited(
        uint256 indexed incident,
        uint256 indexed familyId,
        uint256 originChainId,
        uint256 originTxHash,
        uint256 poolsPulled
    );
    event Pulled(
        uint256 indexed tokenId, uint256 indexed incident, address indexed holder, uint128 liquidity, uint256 a0, uint256 a1
    );
    event PullFailed(uint256 indexed tokenId, uint256 indexed incident, bytes reason);
    event CallbacksFunded(uint256 amount);
    event MinReserveSet(uint256 minReserve);

    error Unauthorized();
    error UnknownPool();
    error NotHolder();
    error NotApproved();
    error AlreadyGuarded();
    error NotGuarded();
    error FamilyFull();
    error TooSmall();
    error InvalidParams();
    error OnlySelf();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @param callbackProxy The Reactive callback proxy on this chain.
    /// @param watcher The ElsewhereWatcher contract on Reactive Network, the only allowed callback sender.
    /// @param npm_ Uniswap v3 NonfungiblePositionManager on this chain.
    constructor(address callbackProxy, address watcher, address npm_, uint256 minReserve_)
        payable
        AbstractCallback(IPayable(payable(callbackProxy)), watcher)
    {
        owner = msg.sender;
        npm = INonfungiblePositionManager(npm_);
        factory = IUniswapV3Factory(INonfungiblePositionManager(npm_).factory());
        proxyFunds = IGuardProxyFunds(callbackProxy);
        minReserve = minReserve_;
        emit MinReserveSet(minReserve_);
    }

    // ------------------------------------------------------------------ owner

    /// @notice Put a pool in a family. Positions in it can then be guarded.
    function listPool(address pool, uint256 familyId, uint128 minLiquidity) external onlyOwner {
        if (familyId == 0 || pool == address(0) || listing[pool].familyId != 0) revert InvalidParams();
        listing[pool] = PoolListing(familyId, minLiquidity);
        poolList.push(pool);
        emit PoolListed(pool, familyId, minLiquidity);
    }

    function setMinReserve(uint256 minReserve_) external onlyOwner {
        minReserve = minReserve_;
        emit MinReserveSet(minReserve_);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert InvalidParams();
        owner = newOwner;
    }

    // ------------------------------------------------------------------ callback funding

    /// @notice Prepay Reactive callback fees on this chain. A guard in debt receives no callbacks.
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

    // ------------------------------------------------------------------ holders

    /// @notice Guard a position you hold. Approve this contract on the position manager first, for this position
    /// (`approve`) or for all of yours (`setApprovalForAll`). The position stays in your wallet.
    function guard(uint256 tokenId) external nonReentrant {
        if (_positions[tokenId].holder != address(0)) revert AlreadyGuarded();
        IPositionOwnership nft = IPositionOwnership(address(npm));
        if (nft.ownerOf(tokenId) != msg.sender) revert NotHolder();
        if (nft.getApproved(tokenId) != address(this) && !nft.isApprovedForAll(msg.sender, address(this))) {
            revert NotApproved();
        }
        (,, address token0, address token1, uint24 fee,,, uint128 liq,,,,) = npm.positions(tokenId);
        address pool = factory.getPool(token0, token1, fee);
        PoolListing memory l = listing[pool];
        if (l.familyId == 0) revert UnknownPool();
        if (liq < l.minLiquidity || liq == 0) revert TooSmall();
        uint256[] storage list = _family[l.familyId];
        if (list.length >= MAX_POSITIONS_PER_FAMILY) revert FamilyFull();
        _positions[tokenId] = Position(msg.sender, pool, l.familyId, list.length);
        list.push(tokenId);
        emit Guarded(tokenId, msg.sender, pool, l.familyId);
    }

    /// @notice Stop guarding a position. Its holder of record, its current owner, or the guard's owner (to free a
    /// place held by a position whose holder sold it or revoked the approval).
    function unguard(uint256 tokenId) external nonReentrant {
        Position memory p = _positions[tokenId];
        if (p.holder == address(0)) revert NotGuarded();
        if (msg.sender != p.holder && msg.sender != owner) {
            if (IPositionOwnership(address(npm)).ownerOf(tokenId) != msg.sender) revert Unauthorized();
        }
        uint256[] storage list = _family[p.familyId];
        uint256 last = list[list.length - 1];
        list[p.index] = last;
        _positions[last].index = p.index;
        list.pop();
        delete _positions[tokenId];
        emit Unguarded(tokenId, p.holder, msg.sender);
    }

    // ------------------------------------------------------------------ Reactive callback

    /// @notice Called by Reactive Network when the watcher sees this family drained on `originChainId`. Pulls every
    /// guarded position of the family to its holder. Never reverts once authenticated, so the watcher always gets its
    /// `Exited` confirmation; a position that cannot be pulled (sold, approval revoked) is reported with `PullFailed`.
    function exit(address rvm, uint256 incident, uint256 familyId, uint256 originChainId, uint256 originTxHash)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        uint256[] storage list = _family[familyId];
        uint256 pulled;
        for (uint256 i; i < list.length; ++i) {
            uint256 tokenId = list[i];
            try this.pullOne(tokenId, incident) returns (bool moved) {
                if (moved) ++pulled;
            } catch (bytes memory reason) {
                emit PullFailed(tokenId, incident, reason);
            }
        }
        emit Exited(incident, familyId, originChainId, originTxHash, pulled);
    }

    /// @notice Removes all liquidity of one guarded position and collects it to its holder. Only callable by the
    /// guard itself, so `exit` can isolate a failing position with try/catch. Returns false when it was already empty.
    function pullOne(uint256 tokenId, uint256 incident) external returns (bool moved) {
        if (msg.sender != address(this)) revert OnlySelf();
        address holder = _positions[tokenId].holder;
        if (IPositionOwnership(address(npm)).ownerOf(tokenId) != holder) revert NotHolder();
        (,,,,,,, uint128 liq,,, uint128 owed0, uint128 owed1) = npm.positions(tokenId);
        if (liq == 0 && owed0 == 0 && owed1 == 0) return false;
        if (liq > 0) {
            npm.decreaseLiquidity(
                INonfungiblePositionManager.DecreaseLiquidityParams({
                    tokenId: tokenId, liquidity: liq, amount0Min: 0, amount1Min: 0, deadline: block.timestamp
                })
            );
        }
        (uint256 a0, uint256 a1) = npm.collect(
            INonfungiblePositionManager.CollectParams({
                tokenId: tokenId, recipient: holder, amount0Max: type(uint128).max, amount1Max: type(uint128).max
            })
        );
        emit Pulled(tokenId, incident, holder, liq, a0, a1);
        return liq > 0;
    }

    // ------------------------------------------------------------------ views

    function position(uint256 tokenId) external view returns (Position memory) {
        return _positions[tokenId];
    }

    function familyPositions(uint256 familyId) external view returns (uint256[] memory) {
        return _family[familyId];
    }

    function poolCount() external view returns (uint256) {
        return poolList.length;
    }

    /// @notice Whether a guarded position would be pulled right now: still held by its holder of record, guard
    /// approved, liquidity in it.
    function ready(uint256 tokenId) external view returns (bool) {
        Position memory p = _positions[tokenId];
        if (p.holder == address(0)) return false;
        IPositionOwnership nft = IPositionOwnership(address(npm));
        if (nft.ownerOf(tokenId) != p.holder) return false;
        if (nft.getApproved(tokenId) != address(this) && !nft.isApprovedForAll(p.holder, address(this))) return false;
        (,,,,,,, uint128 liq,,,,) = npm.positions(tokenId);
        return liq > 0;
    }
}
