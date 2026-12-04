// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice The parts of the Balancer V2 Vault (0xBA12222222228d8Ba445958a75a0704d566BF2C8 on every chain) ELSEWHERE uses.
interface IBalancerVault {
    struct ExitPoolRequest {
        address[] assets;
        uint256[] minAmountsOut;
        bytes userData;
        bool toInternalBalance;
    }

    struct JoinPoolRequest {
        address[] assets;
        uint256[] maxAmountsIn;
        bytes userData;
        bool fromInternalBalance;
    }

    function getPool(bytes32 poolId) external view returns (address pool, uint8 specialization);

    function getPoolTokens(bytes32 poolId)
        external
        view
        returns (address[] memory tokens, uint256[] memory balances, uint256 lastChangeBlock);

    function exitPool(bytes32 poolId, address sender, address payable recipient, ExitPoolRequest memory request)
        external;

    function joinPool(bytes32 poolId, address sender, address recipient, JoinPoolRequest memory request)
        external
        payable;
}

/// @notice Recovery mode, present on Balancer V2 pools deployed since late 2022.
interface IBalancerRecoveryMode {
    function inRecoveryMode() external view returns (bool);
}
