// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { IBalancerVault, IBalancerRecoveryMode } from "./interfaces/IBalancerV2.sol";
import { ICallbackProxyFunds } from "./ElsewhereVault.sol";

/// @title ElsewhereBalancerVault
/// @notice Holds depositors' Balancer V2 pool tokens (BPT) on one chain. A Balancer liquidity provider deposits the
/// BPT they already hold and receives shares. When the ElsewhereWatcher on Reactive Network sees Balancer being
/// drained on any chain, it calls `exit` here through the Reactive callback proxy: the vault exits every listed pool
/// of that family proportionally and keeps the underlying tokens for its shareholders.
///
/// Same callback and same `Exited` confirmation as ElsewhereVault, so the watcher treats both alike. Before an exit a
/// withdrawal returns BPT; after one it returns each shareholder's part of the tokens the exit collected.
contract ElsewhereBalancerVault is AbstractCallback, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @dev Balancer V2 exit kinds: weighted pools' EXACT_BPT_IN_FOR_TOKENS_OUT is 1, composable stable pools' 2;
    /// any pool in recovery mode takes 255.
    uint256 public constant RECOVERY_EXIT = 255;
    uint256 public constant MAX_POOLS_PER_FAMILY = 8;

    struct BPool {
        bool listed;
        bool out;
        uint8 exitKind;
        uint256 familyId;
        address bpt;
        uint256 bptHeld;
        uint256 totalShares;
        uint64 exitedAt;
        uint256 exitIncident;
        address[] tokens; // the pool's tokens, as the Balancer Vault lists them at the exit
    }

    IBalancerVault public immutable balancer;
    ICallbackProxyFunds public immutable proxyFunds;

    address public owner;
    uint256 public minReserve;

    mapping(bytes32 poolId => BPool) internal _pools;
    mapping(bytes32 poolId => mapping(address holder => uint256)) public shares;
    mapping(bytes32 poolId => mapping(address token => uint256)) public idle;
    mapping(uint256 familyId => bytes32[]) internal _familyPools;
    bytes32[] public poolList;

    event PoolListed(bytes32 indexed poolId, uint256 indexed familyId, address bpt, uint8 exitKind);
    event Deposited(bytes32 indexed poolId, address indexed holder, uint256 shares, uint256 bpt);
    event Withdrawn(bytes32 indexed poolId, address indexed holder, uint256 shares, uint256 bpt);
    event WithdrawnTokens(bytes32 indexed poolId, address indexed holder, uint256 shares, address[] tokens, uint256[] amounts);
    /// @dev Signature must match ElsewhereWatcher.VAULT_EXITED: Exited(uint256,uint256,uint256,uint256,uint256).
    event Exited(
        uint256 indexed incident,
        uint256 indexed familyId,
        uint256 originChainId,
        uint256 originTxHash,
        uint256 poolsPulled
    );
    event Pulled(bytes32 indexed poolId, uint256 indexed incident, uint256 bpt, address[] tokens, uint256[] amounts);
    event PullFailed(bytes32 indexed poolId, uint256 indexed incident, bytes reason);
    event CallbacksFunded(uint256 amount);

    error Unauthorized();
    error UnknownPool();
    error PoolIsOut();
    error NothingToDo();
    error InvalidParams();
    error OnlySelf();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @param callbackProxy The Reactive callback proxy on this chain.
    /// @param watcher The ElsewhereWatcher contract on Reactive Network, the only allowed callback sender.
    /// @param balancer_ The Balancer V2 Vault on this chain.
    constructor(address callbackProxy, address watcher, address balancer_, uint256 minReserve_)
        payable
        AbstractCallback(IPayable(payable(callbackProxy)), watcher)
    {
        owner = msg.sender;
        balancer = IBalancerVault(balancer_);
        proxyFunds = ICallbackProxyFunds(callbackProxy);
        minReserve = minReserve_;
    }

    // ------------------------------------------------------------------ owner

    /// @param exitKind The pool type's proportional exit (1 for weighted pools, 2 for composable stable pools).
    function listPool(bytes32 poolId, uint256 familyId, uint8 exitKind) external onlyOwner {
        BPool storage p = _pools[poolId];
        if (p.listed || familyId == 0 || exitKind == 0) revert InvalidParams();
        if (_familyPools[familyId].length >= MAX_POOLS_PER_FAMILY) revert InvalidParams();
        (address bpt,) = balancer.getPool(poolId);
        if (bpt == address(0)) revert InvalidParams();
        p.listed = true;
        p.familyId = familyId;
        p.bpt = bpt;
        p.exitKind = exitKind;
        _familyPools[familyId].push(poolId);
        poolList.push(poolId);
        emit PoolListed(poolId, familyId, bpt, exitKind);
    }

    function setMinReserve(uint256 minReserve_) external onlyOwner {
        minReserve = minReserve_;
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

    /// @notice Deposit Balancer pool tokens you already hold and receive shares of the vault's position.
    function deposit(bytes32 poolId, uint256 bptAmount) external nonReentrant returns (uint256 minted) {
        BPool storage p = _listed(poolId);
        if (p.out) revert PoolIsOut();
        if (bptAmount == 0) revert NothingToDo();
        minted = p.totalShares == 0 ? bptAmount : (bptAmount * p.totalShares) / p.bptHeld;
        if (minted == 0) revert NothingToDo();
        IERC20(p.bpt).safeTransferFrom(msg.sender, address(this), bptAmount);
        p.bptHeld += bptAmount;
        p.totalShares += minted;
        shares[poolId][msg.sender] += minted;
        emit Deposited(poolId, msg.sender, minted, bptAmount);
    }

    /// @notice Burn shares. Before an exit you get your BPT back; after one, your part of every collected token.
    function withdraw(bytes32 poolId, uint256 amount) external nonReentrant {
        BPool storage p = _listed(poolId);
        if (amount == 0 || amount > shares[poolId][msg.sender]) revert NothingToDo();
        uint256 total = p.totalShares;
        shares[poolId][msg.sender] -= amount;
        p.totalShares = total - amount;
        if (!p.out) {
            uint256 bpt = (p.bptHeld * amount) / total;
            p.bptHeld -= bpt;
            IERC20(p.bpt).safeTransfer(msg.sender, bpt);
            emit Withdrawn(poolId, msg.sender, amount, bpt);
            return;
        }
        uint256[] memory amounts = new uint256[](p.tokens.length);
        for (uint256 i; i < p.tokens.length; ++i) {
            address t = p.tokens[i];
            uint256 a = (idle[poolId][t] * amount) / total;
            idle[poolId][t] -= a;
            amounts[i] = a;
            if (a > 0) IERC20(t).safeTransfer(msg.sender, a);
        }
        emit WithdrawnTokens(poolId, msg.sender, amount, p.tokens, amounts);
    }

    // ------------------------------------------------------------------ Reactive callback

    /// @notice Called by Reactive Network when the watcher sees this family drained on `originChainId`.
    /// Exits every in-pool position of the family. Never reverts once authenticated, so the watcher always gets its
    /// `Exited` confirmation; a pool that cannot be exited is reported with `PullFailed` and stays in.
    function exit(address rvm, uint256 incident, uint256 familyId, uint256 originChainId, uint256 originTxHash)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        bytes32[] storage list = _familyPools[familyId];
        uint256 pulled;
        for (uint256 i; i < list.length; ++i) {
            BPool storage p = _pools[list[i]];
            if (p.out) continue;
            if (p.bptHeld == 0) continue;
            try this.pullAll(list[i], incident) {
                p.out = true;
                p.exitedAt = uint64(block.timestamp);
                p.exitIncident = incident;
                ++pulled;
            } catch (bytes memory reason) {
                emit PullFailed(list[i], incident, reason);
            }
        }
        emit Exited(incident, familyId, originChainId, originTxHash, pulled);
    }

    /// @notice Exits the whole BPT position of a pool into the vault, proportionally. Only callable by the vault
    /// itself, so `exit` can isolate a failing pool with try/catch.
    function pullAll(bytes32 poolId, uint256 incident) external {
        if (msg.sender != address(this)) revert OnlySelf();
        BPool storage p = _pools[poolId];
        (address[] memory tokens,,) = balancer.getPoolTokens(poolId);
        uint256 n = tokens.length;
        uint256[] memory before = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            before[i] = IERC20(tokens[i]).balanceOf(address(this));
        }
        uint256 kind = p.exitKind;
        try IBalancerRecoveryMode(p.bpt).inRecoveryMode() returns (bool rec) {
            if (rec) kind = RECOVERY_EXIT;
        } catch { }
        uint256 bpt = p.bptHeld;
        balancer.exitPool(
            poolId,
            address(this),
            payable(address(this)),
            IBalancerVault.ExitPoolRequest({
                assets: tokens,
                minAmountsOut: new uint256[](n),
                userData: abi.encode(kind, bpt),
                toInternalBalance: false
            })
        );
        uint256[] memory amounts = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            if (tokens[i] == p.bpt) continue; // composable pools list their own BPT
            amounts[i] = IERC20(tokens[i]).balanceOf(address(this)) - before[i];
            idle[poolId][tokens[i]] += amounts[i];
        }
        p.bptHeld = 0;
        p.tokens = tokens;
        emit Pulled(poolId, incident, bpt, tokens, amounts);
    }

    // ------------------------------------------------------------------ views

    function pool(bytes32 poolId) external view returns (BPool memory) {
        return _pools[poolId];
    }

    function familyPools(uint256 familyId) external view returns (bytes32[] memory) {
        return _familyPools[familyId];
    }

    function poolCount() external view returns (uint256) {
        return poolList.length;
    }

    function _listed(bytes32 poolId) internal view returns (BPool storage p) {
        p = _pools[poolId];
        if (!p.listed) revert UnknownPool();
    }
}
