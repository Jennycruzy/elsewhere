// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Script, console} from "forge-std/Script.sol";

interface IBalancerBatch {
    struct BatchSwapStep {
        bytes32 poolId;
        uint256 assetInIndex;
        uint256 assetOutIndex;
        uint256 amount;
        bytes userData;
    }

    struct FundManagement {
        address sender;
        bool fromInternalBalance;
        address payable recipient;
        bool toInternalBalance;
    }

    function batchSwap(
        uint8 kind,
        BatchSwapStep[] memory swaps,
        address[] memory assets,
        FundManagement memory funds,
        int256[] memory limits,
        uint256 deadline
    ) external payable returns (int256[] memory);
}

/// @notice A labelled test of the live mainnet loop. It sends one transaction on Base that makes `STEPS` tiny swaps
/// back and forth on one Balancer pool, the shape the watcher's rule looks for (20+ swaps on one pool in one
/// transaction). Nothing is drained: the swaps total 0.00001 ETH and come back to the sender, minus pool fees.
contract MainnetTestAlarm is Script {
    IBalancerBatch constant BALANCER = IBalancerBatch(0xBA12222222228d8Ba445958a75a0704d566BF2C8);
    bytes32 constant POOL = 0x2da6e67c45af2aaa539294d9fa27ea50ce4e2c5f0002000000000000000001a3; // WETH/OLAS 50/50
    address constant OLAS = 0x54330d28ca3357F294334BDC454a032e7f353416;

    function run() external {
        require(block.chainid == 8453, "Base mainnet only");
        uint256 steps = vm.envOr("STEPS", uint256(22));
        uint256 amount = vm.envOr("AMOUNT_WEI", uint256(1e13));
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk);

        address[] memory assets = new address[](2);
        assets[0] = address(0); // ETH, wrapped by the Balancer Vault
        assets[1] = OLAS;

        IBalancerBatch.BatchSwapStep[] memory s = new IBalancerBatch.BatchSwapStep[](steps);
        for (uint256 i; i < steps; ++i) {
            bool fwd = i % 2 == 0;
            s[i] = IBalancerBatch.BatchSwapStep({
                poolId: POOL,
                assetInIndex: fwd ? 0 : 1,
                assetOutIndex: fwd ? 1 : 0,
                amount: i == 0 ? amount : 0, // 0 = use the previous step's output
                userData: ""
            });
        }
        int256[] memory limits = new int256[](2);
        limits[0] = int256(amount);
        limits[1] = type(int256).max;

        vm.startBroadcast(pk);
        int256[] memory deltas = BALANCER.batchSwap{value: amount}(
            0, s, assets, IBalancerBatch.FundManagement(me, false, payable(me), false), limits, block.timestamp + 600
        );
        vm.stopBroadcast();
        console.log("ETH in (wei):", uint256(deltas[0]));
        console.logInt(deltas[1]);
    }
}
