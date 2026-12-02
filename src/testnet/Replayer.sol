// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title ReplayEmitter
/// @notice Stands in for one mainnet contract (a Kyber pool, the Balancer Vault) during a replay: it re-emits that
/// contract's historical logs with byte-identical topics and data. One emitter per original address, so pool
/// identity survives the replay.
contract ReplayEmitter {
    address public immutable replayer;
    uint256 public immutable originChainId;
    address public immutable origin;

    error Unauthorized();

    constructor(uint256 originChainId_, address origin_) {
        replayer = msg.sender;
        originChainId = originChainId_;
        origin = origin_;
    }

    function emitRaw(bytes32[] calldata topics, bytes calldata data) external {
        if (msg.sender != replayer) revert Unauthorized();
        bytes memory d = data;
        uint256 n = topics.length;
        assembly {
            let p := add(d, 32)
            let len := mload(d)
            switch n
            case 0 { log0(p, len) }
            case 1 { log1(p, len, calldataload(topics.offset)) }
            case 2 { log2(p, len, calldataload(topics.offset), calldataload(add(topics.offset, 32))) }
            case 3 {
                log3(
                    p,
                    len,
                    calldataload(topics.offset),
                    calldataload(add(topics.offset, 32)),
                    calldataload(add(topics.offset, 64))
                )
            }
            default {
                log4(
                    p,
                    len,
                    calldataload(topics.offset),
                    calldataload(add(topics.offset, 32)),
                    calldataload(add(topics.offset, 64)),
                    calldataload(add(topics.offset, 96))
                )
            }
        }
    }
}

/// @title Replayer
/// @notice Test-network only. Plays a real historical attack transaction again, live, so Reactive Network processes
/// the real event sequence: every log of one mainnet transaction is re-emitted inside ONE test-network transaction,
/// in the original order, each from the emitter standing in for its original contract. A `ReplaySource` marker
/// names the mainnet transaction being replayed. A replay moves no funds.
contract Replayer {
    struct RawLog {
        address origin;
        bytes32[] topics;
        bytes data;
    }

    address public owner;
    mapping(bytes32 key => address) public emitterOf;
    address[] public emitters;

    event EmitterDeployed(uint256 indexed originChainId, address indexed origin, address emitter);
    event ReplaySource(
        uint256 indexed originChainId, bytes32 indexed originTxHash, uint256 originTimestamp, uint256 logs
    );

    error Unauthorized();
    error UnknownOrigin(address origin);

    constructor() {
        owner = msg.sender;
    }

    /// @notice Deploy the stand-in emitters ahead of a replay (CREATE2, so addresses follow from the originals).
    function prepare(uint256 originChainId, address[] calldata origins) external {
        if (msg.sender != owner) revert Unauthorized();
        for (uint256 i; i < origins.length; ++i) {
            bytes32 k = keccak256(abi.encode(originChainId, origins[i]));
            if (emitterOf[k] != address(0)) continue;
            address e = address(new ReplayEmitter{ salt: k }(originChainId, origins[i]));
            emitterOf[k] = e;
            emitters.push(e);
            emit EmitterDeployed(originChainId, origins[i], e);
        }
    }

    function play(uint256 originChainId, bytes32 originTxHash, uint256 originTimestamp, RawLog[] calldata logs)
        external
    {
        if (msg.sender != owner) revert Unauthorized();
        emit ReplaySource(originChainId, originTxHash, originTimestamp, logs.length);
        for (uint256 i; i < logs.length; ++i) {
            address e = emitterOf[keccak256(abi.encode(originChainId, logs[i].origin))];
            if (e == address(0)) revert UnknownOrigin(logs[i].origin);
            ReplayEmitter(e).emitRaw(logs[i].topics, logs[i].data);
        }
    }

    function emitterFor(uint256 originChainId, address origin) external view returns (address) {
        return emitterOf[keccak256(abi.encode(originChainId, origin))];
    }

    function emitterCount() external view returns (uint256) {
        return emitters.length;
    }
}
