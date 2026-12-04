// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

/// @title ElsewhereWatcher
/// @notice Runs on Reactive Network. Watches the pools of a protocol "family" on several chains, recognises the
/// event shape of a real drain inside a single transaction, and asks every ELSEWHERE vault of that family, on every
/// chain, to pull its liquidity out.
///
/// Two drain shapes are built in, each taken from a real multi-chain exploit and checked against real mainnet days:
///  - Concentrated liquidity (KyberSwap Elastic, 22 Nov 2023): inside one transaction, at least `minPools` pools each
///    emit Mint, Burn and at least `minSwaps` Swaps. Normal traffic matched this on one pool per transaction at most.
///  - Balancer V2 Vault (3 Nov 2025): inside one transaction, one poolId gets at least `minVaultSwaps` Swap events.
///    The attack used 85 to 121; normal days peaked at 5.
///
/// The network delivers each log of a transaction as its own `react()` call, at least once and without removing
/// duplicates, so all counting is keyed by (chain, tx hash) and every log is counted once.
contract ElsewhereWatcher is AbstractReactive {
    // ------------------------------------------------------------------ event signatures (topic0)

    /// @dev Uniswap v3 / Kyber Elastic `Swap(address,address,int256,int256,uint160,uint128,int24)`.
    uint256 public constant CL_SWAP = 0xc42079f94a6350d7e6235f29174924f928cc2ac818eb64fed8004e115fbcca67;
    /// @dev Uniswap v3 `Mint(address,address,int24,int24,uint128,uint256,uint256)`.
    uint256 public constant CL_MINT = 0x7a53080ba414158be7ec69b987b5fb7d07dee101fe85488f0853ae16239d0bde;
    /// @dev Uniswap v3 `Burn(address,int24,int24,uint128,uint256,uint256)`.
    uint256 public constant CL_BURN = 0x0c396cd989a39f4459b5fa1aed6a9a8dcdbc45908acfd67e028cd568da98982c;
    /// @dev Balancer V2 Vault `Swap(bytes32,address,address,uint256,uint256)`; topic1 is the poolId.
    uint256 public constant VAULT_SWAP = 0x2170c741c41531aec20e7c107c24eecfdd15e69c9bb0a8dd37b1840b9e0b207b;
    /// @dev ElsewhereVault `Exited(uint256,uint256,uint256,uint256,uint256)`.
    uint256 public constant VAULT_EXITED = uint256(keccak256("Exited(uint256,uint256,uint256,uint256,uint256)"));

    uint8 public constant KIND_CL = 1;
    uint8 public constant KIND_VAULT = 2;
    /// @dev Tripwire: one event signature that a healthy protocol never (or almost never) emits, e.g. an
    /// unauthenticated bridge entry point; fires at `minVaultSwaps` such events from one emitter in one tx.
    uint8 public constant KIND_TRIPWIRE = 3;

    uint256 public constant MAX_VAULTS_PER_FAMILY = 16;
    uint64 public constant MIN_CALLBACK_GAS = 100_000;
    uint64 public constant MAX_CALLBACK_GAS = 16_777_216;

    // ------------------------------------------------------------------ types

    struct Family {
        bool active;
        uint8 kind;
        uint16 minPools; // CL: pools in one tx that must each show the drain pattern
        uint16 minSwaps; // CL: swaps per pool in that tx
        uint16 minVaultSwaps; // Vault: swaps on one poolId in one tx; Tripwire: events from one emitter in one tx
        uint32 cooldown; // seconds; alarms inside it join the open incident
        uint64 callbackGas;
        uint64 openedAt; // timestamp the open incident started
        uint256 incident; // id of the open (or last) incident, 0 = none yet
    }

    struct VaultRef {
        uint256 chainId;
        address vault;
    }

    // ------------------------------------------------------------------ storage

    address public owner;
    bool public paused;
    uint256 public familyCount;
    uint256 public incidentCount;

    mapping(uint256 familyId => Family) internal _families;
    mapping(uint256 familyId => VaultRef[]) internal _vaults;

    /// @dev keccak(chainId, emitter) => familyId. Emitter is a pool (CL) or a Balancer Vault.
    mapping(bytes32 => uint256) public familyOfEmitter;
    /// @dev chainId => Vault family that watches every contract on that chain emitting the Balancer V2 Vault `Swap`
    /// log: Balancer itself and every copy of its code, listed or not (see `watchCode`).
    mapping(uint256 chainId => uint256 familyId) public codeFamilyOn;
    /// @dev keccak(familyId, chainId, vault) => registered. One vault can hold pools of several families.
    mapping(bytes32 => bool) internal _inFamily;
    /// @dev keccak(chainId, vault) => already subscribed to its Exited events.
    mapping(bytes32 => bool) internal _vaultSubscribed;

    /// @dev Duplicate guard: keccak(chainId, txHash, logIndex).
    mapping(bytes32 => bool) internal _seen;
    /// @dev CL counters per keccak(chainId, txHash, pool): packed mint | burn << 32 | swaps << 64 | done << 96.
    mapping(bytes32 => uint256) internal _poolTx;
    /// @dev CL pools that met the pattern per keccak(chainId, txHash, familyId).
    mapping(bytes32 => uint256) internal _poolsHit;
    /// @dev Vault swaps per keccak(chainId, txHash, poolId).
    mapping(bytes32 => uint256) internal _vaultSwaps;
    /// @dev Tripwire family -> the event signature it watches.
    mapping(uint256 familyId => uint256) public tripTopic;
    /// @dev (chainId, txHash, emitter) -> tripwire events seen.
    mapping(bytes32 => uint256) internal _tripEvents;
    /// @dev One alarm per keccak(chainId, txHash, familyId).
    mapping(bytes32 => bool) internal _alarmed;
    /// @dev Exit confirmations per keccak(incident, chainId, vault).
    mapping(bytes32 => bool) public confirmed;
    mapping(uint256 incident => uint256) public confirmations;
    mapping(uint256 incident => uint256) public familyOfIncident;

    // ------------------------------------------------------------------ events

    event FamilyAdded(uint256 indexed familyId, uint8 kind);
    event FamilyParams(
        uint256 indexed familyId, uint16 minPools, uint16 minSwaps, uint16 minVaultSwaps, uint32 cooldown, uint64 gas
    );
    event EmitterWatched(uint256 indexed familyId, uint256 indexed chainId, address indexed emitter);
    event CodeWatched(uint256 indexed familyId, uint256 indexed chainId, uint256 topic0);
    event VaultAdded(uint256 indexed familyId, uint256 indexed chainId, address indexed vault);
    event Alarm(
        uint256 indexed incident,
        uint256 indexed familyId,
        uint256 indexed originChainId,
        uint256 originTxHash,
        address emitter,
        uint256 count
    );
    event ExitRequested(uint256 indexed incident, uint256 indexed chainId, address indexed vault);
    event ExitConfirmed(uint256 indexed incident, uint256 indexed chainId, address indexed vault);
    event Contained(uint256 indexed incident, uint256 indexed familyId);
    event PausedSet(bool paused);

    error Unauthorized();
    error InvalidParams();
    error UnknownFamily();
    error AlreadyWatched();
    error TooManyVaults();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    constructor() payable {
        owner = msg.sender;
    }

    // ------------------------------------------------------------------ setup (owner)

    function addFamily(
        uint8 kind,
        uint16 minPools,
        uint16 minSwaps,
        uint16 minVaultSwaps,
        uint32 cooldown,
        uint64 callbackGas
    ) external onlyOwner returns (uint256 familyId) {
        if (kind != KIND_CL && kind != KIND_VAULT) revert InvalidParams();
        familyId = _newFamily(kind, minPools, minSwaps, minVaultSwaps, cooldown, callbackGas);
    }

    /// @notice A tripwire family: alarms when `topic0` is emitted `minEvents` times by one watched emitter in one tx.
    function addTripwireFamily(uint256 topic0, uint16 minEvents, uint32 cooldown, uint64 callbackGas)
        external
        onlyOwner
        returns (uint256 familyId)
    {
        if (topic0 == 0 || topic0 == VAULT_EXITED) revert InvalidParams();
        familyId = _newFamily(KIND_TRIPWIRE, 0, 0, minEvents, cooldown, callbackGas);
        tripTopic[familyId] = topic0;
    }

    function _newFamily(
        uint8 kind,
        uint16 minPools,
        uint16 minSwaps,
        uint16 minVaultSwaps,
        uint32 cooldown,
        uint64 callbackGas
    ) internal returns (uint256 familyId) {
        familyId = ++familyCount;
        Family storage f = _families[familyId];
        f.active = true;
        f.kind = kind;
        emit FamilyAdded(familyId, kind);
        _setParams(f, familyId, minPools, minSwaps, minVaultSwaps, cooldown, callbackGas);
    }

    function setParams(
        uint256 familyId,
        uint16 minPools,
        uint16 minSwaps,
        uint16 minVaultSwaps,
        uint32 cooldown,
        uint64 callbackGas
    ) external onlyOwner {
        Family storage f = _family(familyId);
        _setParams(f, familyId, minPools, minSwaps, minVaultSwaps, cooldown, callbackGas);
    }

    /// @notice Watch one emitter: a pool for CL families, the Balancer Vault for Vault families.
    function watch(uint256 familyId, uint256 chainId, address emitter) external onlyOwner {
        Family storage f = _family(familyId);
        bytes32 k = _key(chainId, emitter);
        if (familyOfEmitter[k] != 0) revert AlreadyWatched();
        familyOfEmitter[k] = familyId;
        if (f.kind == KIND_CL) {
            SYSTEM.subscribe(chainId, emitter, CL_SWAP, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
            SYSTEM.subscribe(chainId, emitter, CL_MINT, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
            SYSTEM.subscribe(chainId, emitter, CL_BURN, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        } else if (f.kind == KIND_VAULT) {
            SYSTEM.subscribe(chainId, emitter, VAULT_SWAP, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        } else {
            SYSTEM.subscribe(chainId, emitter, tripTopic[familyId], REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
        emit EmitterWatched(familyId, chainId, emitter);
    }

    /// @notice Watch the code, not one address: subscribe to the Balancer V2 Vault `Swap` log from every contract on
    /// `chainId`. Copies of the Vault run by other teams emit the same log, and on 3 Nov 2025 copies on Sonic and
    /// Berachain were drained by other wallets 66 s to two hours after Ethereum. Each emitter, poolId and transaction
    /// is still counted on its own, so one busy copy cannot add up with another.
    function watchCode(uint256 familyId, uint256 chainId) external onlyOwner {
        Family storage f = _family(familyId);
        if (f.kind != KIND_VAULT || chainId == 0) revert InvalidParams();
        if (codeFamilyOn[chainId] != 0) revert AlreadyWatched();
        codeFamilyOn[chainId] = familyId;
        SYSTEM.subscribe(chainId, address(0), VAULT_SWAP, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit CodeWatched(familyId, chainId, VAULT_SWAP);
    }

    /// @notice Register an ELSEWHERE vault that holds this family's liquidity on `chainId`.
    function addVault(uint256 familyId, uint256 chainId, address vault) external onlyOwner {
        _family(familyId);
        VaultRef[] storage list = _vaults[familyId];
        if (list.length >= MAX_VAULTS_PER_FAMILY) revert TooManyVaults();
        bytes32 m = keccak256(abi.encode(familyId, chainId, vault));
        if (_inFamily[m]) revert AlreadyWatched();
        _inFamily[m] = true;
        list.push(VaultRef(chainId, vault));
        bytes32 k = _key(chainId, vault);
        if (!_vaultSubscribed[k]) {
            _vaultSubscribed[k] = true;
            SYSTEM.subscribe(chainId, vault, VAULT_EXITED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
        emit VaultAdded(familyId, chainId, vault);
    }

    function setPaused(bool paused_) external onlyOwner {
        paused = paused_;
        emit PausedSet(paused_);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert InvalidParams();
        owner = newOwner;
    }

    /// @notice Settle any fee debt from this contract's balance.
    function coverDebt() external {
        _coverDebt();
    }

    // ------------------------------------------------------------------ views

    function family(uint256 familyId) external view returns (Family memory) {
        return _families[familyId];
    }

    function vaults(uint256 familyId) external view returns (VaultRef[] memory) {
        return _vaults[familyId];
    }

    function isVault(uint256 familyId, uint256 chainId, address vault) external view returns (bool) {
        return _inFamily[keccak256(abi.encode(familyId, chainId, vault))];
    }

    function poolTxCounts(uint256 chainId, uint256 txHash, address pool)
        external
        view
        returns (uint256 mints, uint256 burns, uint256 swaps, bool hit)
    {
        uint256 c = _poolTx[keccak256(abi.encode(chainId, txHash, pool))];
        return (uint32(c), uint32(c >> 32), uint32(c >> 64), (c >> 96) != 0);
    }

    function poolsHit(uint256 chainId, uint256 txHash, uint256 familyId) external view returns (uint256) {
        return _poolsHit[keccak256(abi.encode(chainId, txHash, familyId))];
    }

    // ------------------------------------------------------------------ react

    function react(LogRecord calldata log) external onlySystem {
        // Each log counts once, however many times the network delivers it. Real logs always carry a tx hash;
        // synthetic logs from local test harnesses carry none and are counted as delivered.
        if (log.txHash != 0) {
            bytes32 seenKey = keccak256(abi.encode(log.chainId, log.txHash, log.logIndex));
            if (_seen[seenKey]) return;
            _seen[seenKey] = true;
        }

        uint256 t0 = log.topic0;
        if (t0 == VAULT_EXITED) {
            _onExited(log);
            return;
        }
        uint256 familyId = familyOfEmitter[_key(log.chainId, log.contractAddress)];
        if (familyId == 0 && t0 == VAULT_SWAP) familyId = codeFamilyOn[log.chainId];
        if (familyId == 0) return;
        Family storage f = _families[familyId];
        if (!f.active) return;

        if (f.kind == KIND_CL) {
            if (t0 == CL_MINT || t0 == CL_BURN || t0 == CL_SWAP) _onPoolLog(f, familyId, log);
        } else if (f.kind == KIND_VAULT) {
            if (t0 == VAULT_SWAP) _onVaultSwap(f, familyId, log);
        } else if (t0 == tripTopic[familyId]) {
            _onTripwire(f, familyId, log);
        }
    }

    function _onPoolLog(Family storage f, uint256 familyId, LogRecord calldata log) internal {
        bytes32 pk = keccak256(abi.encode(log.chainId, log.txHash, log.contractAddress));
        uint256 c = _poolTx[pk];
        if ((c >> 96) != 0) return; // this pool already counted as hit in this tx
        uint256 mints = uint32(c);
        uint256 burns = uint32(c >> 32);
        uint256 swaps = uint32(c >> 64);
        if (log.topic0 == CL_MINT) mints++;
        else if (log.topic0 == CL_BURN) burns++;
        else swaps++;
        bool hit = mints > 0 && burns > 0 && swaps >= f.minSwaps;
        _poolTx[pk] = mints | (burns << 32) | (swaps << 64) | ((hit ? uint256(1) : 0) << 96);
        if (!hit) return;
        bytes32 hk = keccak256(abi.encode(log.chainId, log.txHash, familyId));
        uint256 n = ++_poolsHit[hk];
        if (n >= f.minPools) _alarm(f, familyId, log, n);
    }

    function _onVaultSwap(Family storage f, uint256 familyId, LogRecord calldata log) internal {
        bytes32 k = keccak256(abi.encode(log.chainId, log.txHash, log.contractAddress, log.topic1));
        uint256 n = ++_vaultSwaps[k];
        if (n >= f.minVaultSwaps) _alarm(f, familyId, log, n);
    }

    function _onTripwire(Family storage f, uint256 familyId, LogRecord calldata log) internal {
        uint256 n = ++_tripEvents[keccak256(abi.encode(log.chainId, log.txHash, log.contractAddress))];
        if (n >= f.minVaultSwaps) _alarm(f, familyId, log, n);
    }

    function _alarm(Family storage f, uint256 familyId, LogRecord calldata log, uint256 count) internal {
        bytes32 ak = keccak256(abi.encode(log.chainId, log.txHash, familyId));
        if (_alarmed[ak]) return;
        _alarmed[ak] = true;

        uint256 incident = f.incident;
        if (incident == 0 || block.timestamp >= uint256(f.openedAt) + f.cooldown) {
            incident = ++incidentCount;
            f.incident = incident;
            f.openedAt = uint64(block.timestamp);
            familyOfIncident[incident] = familyId;
        }
        emit Alarm(incident, familyId, log.chainId, log.txHash, log.contractAddress, count);
        if (paused) return;

        // Every vault of the family, on every chain, including the origin chain: sibling pools there are next.
        VaultRef[] storage list = _vaults[familyId];
        for (uint256 i; i < list.length; ++i) {
            VaultRef storage v = list[i];
            if (confirmed[keccak256(abi.encode(incident, v.chainId, v.vault))]) continue;
            bytes memory payload = abi.encodeWithSignature(
                "exit(address,uint256,uint256,uint256,uint256)", address(0), incident, familyId, log.chainId, log.txHash
            );
            SYSTEM.requestCallbackV_1_0(
                ISystemContract.CallbackConfiguration_V_1_0(v.chainId, v.vault, f.callbackGas, payload)
            );
            emit ExitRequested(incident, v.chainId, v.vault);
        }
    }

    function _onExited(LogRecord calldata log) internal {
        uint256 incident = log.topic1;
        uint256 familyId = familyOfIncident[incident];
        if (familyId == 0 || !_inFamily[keccak256(abi.encode(familyId, log.chainId, log.contractAddress))]) return;
        bytes32 ck = keccak256(abi.encode(incident, log.chainId, log.contractAddress));
        if (confirmed[ck]) return;
        confirmed[ck] = true;
        emit ExitConfirmed(incident, log.chainId, log.contractAddress);
        if (++confirmations[incident] == _vaults[familyId].length) emit Contained(incident, familyId);
    }

    // ------------------------------------------------------------------ internal

    function _setParams(
        Family storage f,
        uint256 familyId,
        uint16 minPools,
        uint16 minSwaps,
        uint16 minVaultSwaps,
        uint32 cooldown,
        uint64 callbackGas
    ) internal {
        if (callbackGas < MIN_CALLBACK_GAS || callbackGas > MAX_CALLBACK_GAS) {
            revert InvalidParams();
        }
        if (f.kind == KIND_CL && (minPools == 0 || minSwaps == 0)) revert InvalidParams();
        if (f.kind != KIND_CL && minVaultSwaps == 0) revert InvalidParams();
        f.minPools = minPools;
        f.minSwaps = minSwaps;
        f.minVaultSwaps = minVaultSwaps;
        f.cooldown = cooldown;
        f.callbackGas = callbackGas;
        emit FamilyParams(familyId, minPools, minSwaps, minVaultSwaps, cooldown, callbackGas);
    }

    function _family(uint256 familyId) internal view returns (Family storage f) {
        f = _families[familyId];
        if (!f.active) revert UnknownFamily();
    }

    function _key(uint256 chainId, address a) internal pure returns (bytes32) {
        return keccak256(abi.encode(chainId, a));
    }
}
